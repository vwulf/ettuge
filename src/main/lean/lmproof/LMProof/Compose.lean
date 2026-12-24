/-!
# What the architectures' proofs share: composition

A network is a stack of blocks, and most of what is proved about one says that a
fact about each block is a fact about the stack. This file proves that once, and the
architectures use it.

* **Stacks.** `stack_rel`: a relation between two states that every block preserves is
  preserved by the stack. Two cases have names. `stack_commutes`: if every block
  commutes with a change of its input (reorder the tokens, rotate the positions), so
  does the stack. `stack_swap`: blocks that compute the same can be swapped for each
  other, one by one, and the stack computes the same.
* **Affine steps.** A linear recurrence takes steps `h ↦ A h + B`, and steps compose
  to steps, associatively. So the states can be computed in pieces: `scanDC` (halves,
  in parallel) and `chunked` (chunks, in turn) both equal the recurrence `seqScan`,
  for steps that need not commute. Mamba's scalars and Gated DeltaNet's matrices are
  instances.
* **Networks of recurrences.** `scanNet_eq`: a network of any depth, whose blocks
  read off the states of recurrences, is the same function with either schedule.

A property that a nonlinearity between the blocks breaks does not pass to the stack
this way: the Fourier neural operator's (`LMProof.Fno`) is about one spectral layer.

Core Lean only.
-/

namespace LMProof.Compose

/-! ## Stacks -/

/-- Blocks in turn, the first one first; `run` says what a block does. -/
def stack {L X : Type} (run : L → X → X) (blocks : List L) (x : X) : X :=
  blocks.foldl (fun x l => run l x) x

/-- **What every block preserves, the stack preserves.** The two sides may run
different programs, on different types of state. -/
theorem stack_rel {L X Y : Type} (r : X → Y → Prop) (run : L → X → X) (run' : L → Y → Y)
    (blocks : List L) (h : ∀ l ∈ blocks, ∀ x y, r x y → r (run l x) (run' l y))
    {x : X} {y : Y} (hxy : r x y) : r (stack run blocks x) (stack run' blocks y) := by
  induction blocks generalizing x y with
  | nil => exact hxy
  | cons l ls ih =>
    exact ih (fun l' hl' => h l' (by simp [hl'])) (h l (by simp) x y hxy)

/-- **Equivariance passes to the stack**: if every block commutes with `T`, on states
with a property `I` that the blocks keep, so does the stack. -/
theorem stack_commutes {L X : Type} (T : X → X) (I : X → Prop) (run : L → X → X) (blocks : List L)
    (h : ∀ l ∈ blocks, ∀ x, I x → run l (T x) = T (run l x) ∧ I (run l x)) (x : X) (hx : I x) :
    stack run blocks (T x) = T (stack run blocks x) ∧ I (stack run blocks x) :=
  stack_rel (fun a b => a = T b ∧ I b) run run blocks
    (fun l hl _ b hab => hab.1 ▸ h l hl b hab.2) ⟨rfl, hx⟩

/-- **Blocks can be swapped**: if each block computes the same by `run` and by `run'`,
on states with a property `I` that the blocks keep, so do the stacks. -/
theorem stack_swap {L X : Type} (I : X → Prop) (run run' : L → X → X) (blocks : List L)
    (h : ∀ l ∈ blocks, ∀ x, I x → run l x = run' l x ∧ I (run' l x)) (x : X) (hx : I x) :
    stack run blocks x = stack run' blocks x :=
  (stack_rel (fun a b => a = b ∧ I b) run run' blocks
    (fun l hl _ b hab => hab.1 ▸ h l hl b hab.2) ⟨rfl, hx⟩).1

/-! ## Affine steps -/

/-- `R` acts on states `M`: numbers on numbers, or matrices on matrices. -/
class Act (R M : Type) where
  act : R → M → M

/-- The laws that the steps need: `R`'s product is associative, the action
respects it, and distributes over `+`, which is associative. Square matrices
acting on `dk × dv` matrices over any semiring satisfy them. -/
class Lawful (R M : Type) [Mul R] [Add M] [Act R M] : Prop where
  mul_assoc : ∀ a b c : R, a * b * c = a * (b * c)
  act_mul : ∀ (a b : R) (h : M), Act.act (a * b) h = Act.act a (Act.act b h)
  act_add : ∀ (a : R) (h k : M), Act.act a (h + k) = Act.act a h + Act.act a k
  add_assoc : ∀ h k l : M, h + k + l = h + (k + l)

/-- Numbers act on numbers by the product. -/
instance (priority := low) {α : Type} [Mul α] : Act α α := ⟨(· * ·)⟩

instance (priority := low) {α : Type} [Lean.Grind.Semiring α] : Lawful α α where
  mul_assoc := Lean.Grind.Semiring.mul_assoc
  act_mul := Lean.Grind.Semiring.mul_assoc
  act_add := Lean.Grind.Semiring.left_distrib
  add_assoc := Lean.Grind.Semiring.add_assoc

section Defs

variable {R M : Type} [Mul R] [Add M] [Act R M]

/-- A step `h ↦ A h + B`, as the pair `(A, B)`. -/
def apply (s : R × M) (h : M) : M := Act.act s.1 h + s.2

/-- `s`, then `t`. -/
def comb (s t : R × M) : R × M := (t.1 * s.1, Act.act t.1 s.2 + t.2)

/-- The recurrence from `h`, step by step: every state. -/
def seqScan (h : M) : List (R × M) → List M
  | [] => []
  | s :: l => apply s h :: seqScan (apply s h) l

/-- Each step composed onto the ones before it, from `s`: the map from the
starting state to each state. -/
def prefixesFrom (s : R × M) : List (R × M) → List (R × M)
  | [] => []
  | t :: l => comb s t :: prefixesFrom (comb s t) l

def prefixes : List (R × M) → List (R × M)
  | [] => []
  | s :: l => s :: prefixesFrom s l

/-- Steps composed onto `s`. -/
def total (s : R × M) (l : List (R × M)) : R × M := l.foldl comb s

/-- **The parallel scan** (divide and conquer): scan both halves independently,
then compose the left half's total onto every prefix of the right. -/
def scanDC : List (R × M) → List (R × M)
  | [] => []
  | [s] => [s]
  | a :: b :: t =>
    let k := (t.length + 2) / 2
    let pl := scanDC ((a :: b :: t).take k)
    let pr := scanDC ((a :: b :: t).drop k)
    pl ++ pr.map (comb (pl.getLastD a))
termination_by l => l.length
decreasing_by all_goals simp only [List.length_take, List.length_drop, List.length_cons]; all_goals omega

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

/-- The recurrence's states are the prefixes applied to the start. -/
theorem prefixes_states (h : M) (l : List (R × M)) : (prefixes l).map (apply · h) = seqScan h l := by
  cases l with
  | nil => rfl
  | cons s l => simp only [prefixes, seqScan, List.map_cons, prefixesFrom_states]

theorem prefixesFrom_eq (s : R × M) (l : List (R × M)) :
    prefixesFrom s l = (prefixes l).map (comb s) := by
  induction l generalizing s with
  | nil => rfl
  | cons t l ih =>
    simp only [prefixesFrom, prefixes, List.map_cons, ih (comb s t), ih t, List.map_map]
    congr 1
    apply List.map_congr_left
    intro x _
    simp [Function.comp, comb_assoc]

omit [Lawful R M] in
theorem prefixesFrom_append (s : R × M) (l r : List (R × M)) :
    prefixesFrom s (l ++ r) = prefixesFrom s l ++ prefixesFrom (total s l) r := by
  induction l generalizing s with
  | nil => rfl
  | cons t l ih => simp [prefixesFrom, total, ih]

omit [Lawful R M] in
/-- The last prefix is the total. -/
theorem getLastD_prefixesFrom (s d : R × M) (l : List (R × M)) :
    (s :: prefixesFrom s l).getLastD d = total s l := by
  induction l generalizing s d with
  | nil => rfl
  | cons t l ih =>
    simp only [prefixesFrom, total, List.foldl_cons]
    rw [List.getLastD_cons, ih, total]

theorem prefixes_append (d : R × M) (l r : List (R × M)) (hl : l ≠ []) :
    prefixes (l ++ r) = prefixes l ++ (prefixes r).map (comb ((prefixes l).getLastD d)) := by
  match l, hl with
  | s :: l, _ =>
    simp only [List.cons_append, prefixes, prefixesFrom_append, prefixesFrom_eq (total s l) r,
      getLastD_prefixesFrom]

theorem scanDC_eq (l : List (R × M)) : scanDC l = prefixes l := by
  fun_induction scanDC l with
  | case1 => rfl
  | case2 s => rfl
  | case3 a b t k pl pr ihl ihr =>
    simp only [pl, pr] at ihl ihr ⊢
    rw [ihl, ihr]
    have hk : (a :: b :: t).take k ≠ [] := by simp [k]
    rw [← prefixes_append _ _ _ hk, List.take_append_drop]

/-- **The parallel scan equals the recurrence**, also for steps that do not commute. -/
theorem scanDC_states (h : M) (l : List (R × M)) : (scanDC l).map (apply · h) = seqScan h l := by
  rw [scanDC_eq, prefixes_states]

/-- The state after the last step of `seqScan`. -/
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

/-- **The chunked form equals the recurrence.** -/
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

/-! ## Networks of recurrences -/

/-- A block that runs recurrences: from the state of the network, each recurrence `i`
gets its start and its steps, and the block's output is any function of the state and
of what the recurrences went through. A block with no recurrences (attention, an MLP)
ignores that argument. -/
structure ScanBlock (X I R M : Type) where
  start : X → I → M
  steps : X → I → List (R × M)
  out : X → (I → List M) → X

/-- The block, with its recurrences run by `scan`. -/
def ScanBlock.run {X I R M : Type} (scan : M → List (R × M) → List M) (b : ScanBlock X I R M) (x : X) : X :=
  b.out x fun i => scan (b.start x i) (b.steps x i)

/-- **A network of any depth is the same function by any schedule** that equals the
recurrence. -/
theorem scanNet_eq {X I R M : Type} [Add M] [Act R M] (scan : M → List (R × M) → List M)
    (h : ∀ s l, scan s l = seqScan s l) (blocks : List (ScanBlock X I R M)) (x : X) :
    stack (ScanBlock.run scan) blocks x = stack (ScanBlock.run seqScan) blocks x :=
  stack_swap (fun _ => True) _ _ blocks
    (fun b _ x _ => ⟨by simp only [ScanBlock.run, h], trivial⟩) x trivial

/-- info: 'LMProof.Compose.stack_rel' depends on axioms: [propext] -/
#guard_msgs in #print axioms stack_rel

end LMProof.Compose
