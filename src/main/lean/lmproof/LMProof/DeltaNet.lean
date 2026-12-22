import LMProof.Mamba

/-!
# Gated DeltaNet (Roadmap 6, A9)

Linear attention keeps, per head, a `dk × dv` state `S` instead of a growing
cache. The gated delta rule (Yang, Kautz and Hatamizadeh, 2024; Qwen3-Next and
Qwen3.5's linear layers) updates it, for each token with key `k`, value `v`,
query `q`, gate `g < 0` and rate `β ∈ (0, 1)`:

  `S_t = (I − β k kᵀ) · e^g S_{t−1} + β k vᵀ`,  output `o_t = S_tᵀ q`:

the state forgets by `e^g`, then moves its prediction for `k`, `kᵀ S`, a
fraction `β` of the way to `v` (the delta rule). The step is affine in the
state, `S ↦ A S + B` with `A = e^g (I − β k kᵀ)` and `B = β k vᵀ`, but `A`
is a matrix: steps no longer commute, unlike Mamba's scalars (A8).

**The chunked form equals the recurrent form, proved.** Over any `R` acting
on `M` with the laws of a module (`Lawful`: associative products, an action
that respects them and distributes over `+`), steps compose,
`comb s t = (t.A · s.A, t.A · s.B + t.B)` ("`s`, then `t`"), associatively
(`comb_assoc`). `chunked` cuts the sequence into chunks of `k + 1` steps;
every chunk's prefix maps and total map need only that chunk's steps (in
parallel, on hardware), and only the totals are carried from chunk to chunk.
`chunked_eq` proves its states are exactly the step-by-step recurrence's
(`seqScan`). Core Lean, no Mathlib. On `Float` the regrouping changes the
rounding, so there it is tested: on integer matrices exactly, and on the model
against the recurrence.
-/

namespace LMProof.DeltaNet

/-- `R` acts on states `M`: matrices on matrices, here. -/
class Act (R M : Type) where
  act : R → M → M

/-- The laws `chunked_eq` needs: `R`'s product is associative, the action
respects it, and distributes over `+`, which is associative. Square matrices
acting on `dk × dv` matrices over any semiring satisfy them. -/
class Lawful (R M : Type) [Mul R] [Add M] [Act R M] : Prop where
  mul_assoc : ∀ a b c : R, a * b * c = a * (b * c)
  act_mul : ∀ (a b : R) (h : M), Act.act (a * b) h = Act.act a (Act.act b h)
  act_add : ∀ (a : R) (h k : M), Act.act a (h + k) = Act.act a h + Act.act a k
  add_assoc : ∀ h k l : M, h + k + l = h + (k + l)

section Defs

variable {R M : Type} [Mul R] [Add M] [Act R M]

/-- A step `h ↦ A h + B`. -/
def apply (s : R × M) (h : M) : M := Act.act s.1 h + s.2

/-- `s`, then `t`. -/
def comb (s t : R × M) : R × M := (t.1 * s.1, Act.act t.1 s.2 + t.2)

/-- The states of the recurrence from `h`, one per step. -/
def seqScan (h : M) : List (R × M) → List M
  | [] => []
  | s :: l => apply s h :: seqScan (apply s h) l

/-- Each step composed onto the ones before it, from `s`: the map from the
chunk's starting state to each state in it. -/
def prefixesFrom (s : R × M) : List (R × M) → List (R × M)
  | [] => []
  | t :: l => comb s t :: prefixesFrom (comb s t) l

def prefixes : List (R × M) → List (R × M)
  | [] => []
  | s :: l => s :: prefixesFrom s l

/-- A nonempty chunk's total: all its steps composed. -/
def total (s : R × M) (l : List (R × M)) : R × M := l.foldl comb s

/-- **The chunked form.** Chunks of `k + 1` steps: inside each, the prefix maps
applied to the state the chunk starts from; the next chunk starts from the
chunk's total applied to that state. -/
def chunked (k : Nat) (h : M) : List (R × M) → List M
  | [] => []
  | s :: l =>
    let c := (s :: l).take (k + 1)
    let rest := l.drop k
    (prefixes c).map (apply · h) ++
      chunked k (apply (total (c.headD s) c.tail) h) rest
termination_by l => l.length
decreasing_by simp only [List.length_drop, List.length_cons]; omega

end Defs

section Proofs

variable {R M : Type} [Mul R] [Add M] [Act R M] [Lawful R M]

theorem apply_comb (s t : R × M) (h : M) : apply (comb s t) h = apply t (apply s h) := by
  simp only [apply, comb, Lawful.act_mul, Lawful.act_add]
  exact (Lawful.add_assoc (R := R) _ _ _).symm

theorem comb_assoc (s t u : R × M) : comb (comb s t) u = comb s (comb t u) := by
  simp only [comb, Lawful.act_mul, Lawful.act_add]
  exact Prod.ext (Lawful.mul_assoc (M := M) _ _ _).symm (Lawful.add_assoc (R := R) _ _ _)

theorem prefixesFrom_states (s : R × M) (h : M) :
    ∀ l : List (R × M), (prefixesFrom s l).map (apply · h) = seqScan (apply s h) l
  | [] => rfl
  | t :: l => by
    simp only [prefixesFrom, seqScan, List.map_cons, apply_comb]
    rw [prefixesFrom_states (comb s t) h l, apply_comb]

theorem prefixes_states (h : M) (l : List (R × M)) : (prefixes l).map (apply · h) = seqScan h l := by
  cases l with
  | nil => rfl
  | cons s l => simp only [prefixes, seqScan, List.map_cons, prefixesFrom_states]

/-- The state after the last step of `seqScan`, or `h` for none. -/
theorem apply_total (s : R × M) (h : M) :
    ∀ l : List (R × M), apply (total s l) h = (seqScan h (s :: l)).getLastD h
  | [] => by simp [total, seqScan]
  | t :: l => by
    have ih := apply_total (comb s t) h l
    simp only [total, List.foldl_cons] at ih ⊢
    rw [ih]
    simp only [seqScan, apply_comb]
    cases l <;> simp [seqScan, List.getLastD]

omit [Mul R] [Lawful R M] in
theorem seqScan_append (h : M) :
    ∀ a b : List (R × M), seqScan h (a ++ b) = seqScan h a ++ seqScan ((seqScan h a).getLastD h) b
  | [], b => rfl
  | s :: a, b => by
    simp only [List.cons_append, seqScan]
    rw [seqScan_append (apply s h) a b]
    cases a <;> simp [seqScan, List.getLastD]

/-- **The chunked form equals the recurrent form.** -/
theorem chunked_eq (k : Nat) (h : M) : ∀ l : List (R × M), chunked k h l = seqScan h l
  | [] => by simp [chunked, seqScan]
  | s :: l => by
    rw [chunked]
    simp only [List.take_succ_cons, List.headD_cons, List.tail_cons]
    rw [prefixes_states, chunked_eq k _ (l.drop k), apply_total]
    have hs : s :: l = (s :: l.take k) ++ l.drop k := by simp
    conv => rhs; rw [hs]
    rw [seqScan_append]
termination_by l => l.length
decreasing_by simp only [List.length_drop, List.length_cons]; omega

end Proofs

/-- info: 'LMProof.DeltaNet.chunked_eq' depends on axioms: [propext, Quot.sound] -/
#guard_msgs in #print axioms chunked_eq

/-! ## Matrices, for running `chunked`

`Sq α`, a `d × d` matrix, acts on `Rect α`, a `d × e` matrix, by the
product. Over `Int` they are lawful (and `lmproof-deltanet` checks `chunked`
against `seqScan` exactly); over `Float` they run the model's chunked form. -/

structure Sq (α : Type) where
  d : Nat
  a : Array α
  deriving Inhabited

structure Rect (α : Type) where
  d : Nat
  e : Nat
  a : Array α
  deriving Inhabited

variable {α : Type} [Add α] [Mul α] [OfNat α 0] [Inhabited α]

instance : Mul (Sq α) where
  mul x y := { d := x.d, a := Id.run do
    let d := x.d
    let mut out := Array.emptyWithCapacity (d * d)
    for i in [0:d] do
      for j in [0:d] do
        let mut acc : α := 0
        for l in [0:d] do acc := acc + x.a[i * d + l]! * y.a[l * d + j]!
        out := out.push acc
    return out }

instance : Add (Rect α) where
  add x y := { x with a := (x.a.zip y.a).map fun (u, v) => u + v }

instance : Act (Sq α) (Rect α) where
  act x h := { h with a := Id.run do
    let mut out := Array.emptyWithCapacity (h.d * h.e)
    for i in [0:h.d] do
      for j in [0:h.e] do
        let mut acc : α := 0
        for l in [0:h.d] do acc := acc + x.a[i * h.d + l]! * h.a[l * h.e + j]!
        out := out.push acc
    return out }

/-! ## The gated delta rule on `Float` -/

/-- How to run the rule: the recurrence token by token (rank-one updates of the
state), or `chunked` with chunks of `k + 1` tokens (dense step matrices). -/
inductive Rule where
  | seq | chunked (k : Nat)
  deriving BEq

/-- Entries `a … b − 1`. -/
def seg (x : FloatArray) (a b : Nat) : FloatArray := ⟨x.data.extract a b⟩

/-- One token of the rule on a `dk × dv` state: decay by `e^g`, move the
prediction for `k` a fraction `β` towards `v`, read out with `q`. -/
def deltaStep (dk dv : Nat) (S q k v : FloatArray) (g beta : Float) : FloatArray × FloatArray := Id.run do
  let decay := Float.exp g
  let mut S := S
  for i in [0:dk * dv] do S := S.set! i (S[i]! * decay)
  for j in [0:dv] do
    let mut mem := 0.0
    for i in [0:dk] do mem := mem + S[i * dv + j]! * k[i]!
    let delta := (v[j]! - mem) * beta
    for i in [0:dk] do S := S.set! (i * dv + j) (S[i * dv + j]! + k[i]! * delta)
  let mut out := FloatArray.emptyWithCapacity dv
  for j in [0:dv] do
    let mut o := 0.0
    for i in [0:dk] do o := o + S[i * dv + j]! * q[i]!
    out := out.push o
  return (S, out)

/-- One head over `n` tokens: queries and keys `n × dk`, values `n × dv`,
gates `g` and rates `β` (`n`). Returns the outputs `S_tᵀ q_t`, `n × dv`. -/
def headOut (rule : Rule) (n dk dv : Nat) (q k v g beta : FloatArray) : FloatArray := Id.run do
  match rule with
  | .seq =>
    let mut S : FloatArray := ⟨Array.replicate (dk * dv) 0⟩
    let mut out := FloatArray.emptyWithCapacity (n * dv)
    for t in [0:n] do
      let (S', o) := deltaStep dk dv S (seg q (t * dk) ((t + 1) * dk)) (seg k (t * dk) ((t + 1) * dk))
        (seg v (t * dv) ((t + 1) * dv)) g[t]! beta[t]!
      S := S'
      out := ⟨out.data ++ o.data⟩
    return out
  | .chunked c =>
    let steps : List (Sq Float × Rect Float) := (List.range n).map fun t =>
      let e := Float.exp g[t]!
      let A : Sq Float := { d := dk, a := Id.run do
        let mut a := Array.emptyWithCapacity (dk * dk)
        for i in [0:dk] do
          for l in [0:dk] do
            a := a.push (e * ((if i == l then 1.0 else 0.0) - beta[t]! * k[t * dk + i]! * k[t * dk + l]!))
        return a }
      let B : Rect Float := { d := dk, e := dv, a := Id.run do
        let mut b := Array.emptyWithCapacity (dk * dv)
        for i in [0:dk] do
          for j in [0:dv] do b := b.push (beta[t]! * k[t * dk + i]! * v[t * dv + j]!)
        return b }
      (A, B)
    let S0 : Rect Float := { d := dk, e := dv, a := Array.replicate (dk * dv) 0 }
    let states := (chunked c S0 steps).toArray
    let mut out := FloatArray.emptyWithCapacity (n * dv)
    for t in [0:n] do
      let S := states[t]!.a
      for j in [0:dv] do
        let mut o := 0.0
        for i in [0:dk] do o := o + S[i * dv + j]! * q[t * dk + i]!
        out := out.push o
    return out


end LMProof.DeltaNet
