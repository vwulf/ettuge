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
(`seqScan`), and `net_chunked` the same for a whole network. The proofs are in
`LMProof.Compose`, shared with Mamba. Core Lean, no Mathlib. On `Float` the regrouping changes the
rounding, so there it is tested: on integer matrices exactly, and on the model
against the recurrence.
-/

namespace LMProof.DeltaNet

open LMProof.Compose

section Proofs

variable {R M : Type} [Mul R] [Add M] [Act R M] [Lawful R M]

/-- **The chunked form equals the recurrent form**: `Compose.chunked_eq`. -/
theorem chunked_eq (k : Nat) (h : M) (l : List (R × M)) : chunked k h l = seqScan h l :=
  Compose.chunked_eq k h l

/-- **A whole network, of any depth, is the same function with the chunked rule.** What a
layer does around the rule is any function, so the softmax-attention layers between
(which run no rule) are covered. -/
theorem net_chunked {X I : Type} (k : Nat) (layers : List (ScanBlock X I R M)) (x : X) :
    stack (ScanBlock.run (chunked k)) layers x = stack (ScanBlock.run seqScan) layers x :=
  scanNet_eq _ (chunked_eq k) layers x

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
