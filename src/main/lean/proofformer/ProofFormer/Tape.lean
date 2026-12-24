/-!
# The tape, and why its backward pass is right

A tape is a list of recorded operations. Each node holds its value, the nodes it
read, and its vector–Jacobian product (VJP): how a gradient of its output becomes
gradients of its inputs. `backward` walks the tape from the end and adds each
node's contribution into its inputs' gradients.

This file has the part of reverse mode that does not depend on what the values
are or on which operations were recorded. `backwardOf` is the loop that training
runs (`ProofFormer.AD.backward` is `backwardOf` at `FloatArray`), written for any
type of values, and `backwardOf_sound` says that it does the chain rule:

> Suppose that every node's VJP moves a gradient from the node to its inputs
> without changing what it pairs to. Then the gradients that `backward` leaves on
> the *leaves* pair to what the seed on the last node pairs to.

"Pairs to" is a function `P i g`: for training, the gradient `g` of node `i`
applied to the derivative of node `i`'s value, `Σ_j g_j · ∂v_{i,j}`. The hypothesis
on a node is then that its VJP is the transpose of its Jacobian, and the
conclusion is that the loss's derivative is `Σ_leaves Σ_j grad_j · ∂leaf_j`: the
leaves' gradients are the gradient (`ProofFormer.Proofs.Autodiff`).

The tape is any graph whose nodes come after what they read. A value read twice,
as the residual stream is, collects both contributions. A chain of layers is the
special case in `ProofFormer.Lens`.

Core Lean only.
-/

namespace ProofFormer.AD

/-- One recorded operation: its value, the nodes it read, and how to turn the
gradient of its output into gradients for each input. -/
structure NodeOf (V : Type) where
  value : V
  parents : Array Nat
  vjp : V → Array V

instance {V : Type} [Inhabited V] : Inhabited (NodeOf V) :=
  ⟨{ value := default, parents := #[], vjp := fun _ => #[] }⟩

/-- Gradients of the last node with respect to every node, given the gradient
`one` of the last node. `zero v` is the zero gradient of a value `v`. Nodes are
recorded after their parents, so one pass from the end suffices. -/
@[specialize] def backwardOf {V : Type} [Inhabited V] (zero : V → V) (add : V → V → V) (one : V)
    (tape : Array (NodeOf V)) : Array V := Id.run do
  let mut grads : Array V := tape.map fun nd => zero nd.value
  if tape.size = 0 then return grads
  grads := grads.set! (tape.size - 1) one
  for j in [0:tape.size] do
    let i := tape.size - 1 - j
    let nd := tape[i]!
    let gs := nd.vjp grads[i]!
    for (p, g) in nd.parents.toList.zip gs.toList do
      grads := grads.set! p (add grads[p]! g)
  return grads

/-! ## The chain rule on a tape -/

section
universe u
variable {V : Type} {M : Type u} [Inhabited V] [Lean.Grind.AddCommMonoid M]

/-- The sum of a list. -/
def total : List M → M
  | [] => 0
  | x :: l => x + total l

/-- What the tape has to satisfy. `Fits i g` says that `g` has the right shape to
be a gradient of node `i`, and `P i g` is what it pairs to. -/
structure Sound (zero : V → V) (add : V → V → V) (tape : Array (NodeOf V))
    (Fits : Nat → V → Prop) (P : Nat → V → M) : Prop where
  /-- The zero gradient fits and pairs to zero. -/
  zero : ∀ i < tape.size, Fits i (zero tape[i]!.value) ∧ P i (zero tape[i]!.value) = 0
  /-- Gradients of one node add up. -/
  add : ∀ i < tape.size, ∀ a b, Fits i a → Fits i b → Fits i (add a b) ∧ P i (add a b) = P i a + P i b
  /-- A node read only earlier nodes. -/
  earlier : ∀ i < tape.size, ∀ x ∈ tape[i]!.parents, x < i
  /-- A node's VJP gives gradients that fit its inputs. -/
  fits : ∀ i < tape.size, ∀ g, Fits i g →
    ∀ x ∈ tape[i]!.parents.toList.zip (tape[i]!.vjp g).toList, Fits x.1 x.2
  /-- Together they pair to what the node's own gradient pairs to: the VJP is the
  transpose of the derivative. Leaves, which read nothing, are exempt. -/
  adjoint : ∀ i < tape.size, tape[i]!.parents ≠ #[] → ∀ g, Fits i g →
    P i g = total ((tape[i]!.parents.toList.zip (tape[i]!.vjp g).toList).map fun x => P x.1 x.2)

/-- A leaf: a node that read nothing (an input or a parameter). -/
def isLeaf (tape : Array (NodeOf V)) (i : Nat) : Bool := tape[i]!.parents.isEmpty

/-- `Σ P i grads[i]` over the nodes `i < n` for which `c` holds. -/
def pairing (n : Nat) (c : Nat → Bool) (P : Nat → V → M) (grads : Array V) : M :=
  total ((List.range n).map fun i => if c i then P i grads[i]! else 0)

theorem zero_add' (a : M) : 0 + a = a := by
  rw [Lean.Grind.AddCommMonoid.add_comm, Lean.Grind.AddCommMonoid.add_zero]

theorem total_append (l l' : List M) : total (l ++ l') = total l + total l' := by
  induction l with
  | nil => exact (zero_add' _).symm
  | cons x l ih =>
    show x + total (l ++ l') = x + total l + total l'
    rw [ih, Lean.Grind.AddCommMonoid.add_assoc]

theorem total_range_succ (n : Nat) (f : Nat → M) :
    total ((List.range (n + 1)).map f) = total ((List.range n).map f) + f n := by
  rw [List.range_succ, List.map_append, total_append]
  show _ + (f n + 0) = _
  rw [Lean.Grind.AddCommMonoid.add_zero]

theorem total_congr {n : Nat} {f g : Nat → M} (h : ∀ i < n, f i = g i) :
    total ((List.range n).map f) = total ((List.range n).map g) := by
  rw [List.map_congr_left fun i hi => h i (List.mem_range.mp hi)]

/-- Adding `x` to term `p` of a sum adds `x` to the sum. -/
theorem total_update {n p : Nat} (hp : p < n) {f g : Nat → M} {x : M} (h : g p = f p + x)
    (hne : ∀ i < n, i ≠ p → g i = f i) :
    total ((List.range n).map g) = total ((List.range n).map f) + x := by
  induction n with
  | zero => omega
  | succ n ih =>
    rw [total_range_succ, total_range_succ]
    by_cases hn : p = n
    · subst hn
      rw [h, total_congr fun i hi => hne i (by omega) (by omega), Lean.Grind.AddCommMonoid.add_assoc]
    · rw [ih (by omega) fun i hi => hne i (by omega), hne n (by omega) (by omega),
        Lean.Grind.AddCommMonoid.add_assoc, Lean.Grind.AddCommMonoid.add_assoc,
        Lean.Grind.AddCommMonoid.add_comm x]

theorem get_set! (a : Array V) {p i : Nat} (hp : p < a.size) (v : V) :
    (a.set! p v)[i]! = if i = p then v else a[i]! := by
  rw [Array.set!_eq_setIfInBounds]
  by_cases hi : i < a.size
  · rw [getElem!_pos _ i (by simpa using hi), Array.getElem_setIfInBounds (by simpa using hi),
      getElem!_pos a i hi]
    by_cases h : i = p
    · simp [h]
    · simp [h, Ne.symm h]
  · rw [getElem!_neg _ i (by simpa using hi), getElem!_neg a i hi]
    split
    · omega
    · rfl

/-- One node's contributions, added to its inputs' gradients. -/
def push (add : V → V → V) (grads : Array V) (l : List (Nat × V)) : Array V :=
  l.foldl (fun gr x => gr.set! x.1 (add gr[x.1]! x.2)) grads

/-- One step of the backward pass, at node `i`. -/
def backStep (add : V → V → V) (tape : Array (NodeOf V)) (grads : Array V) (i : Nat) : Array V :=
  push add grads (tape[i]!.parents.toList.zip (tape[i]!.vjp grads[i]!).toList)

/-- The loop as a fold. -/
theorem backwardOf_eq (zero : V → V) (add : V → V → V) (one : V) (tape : Array (NodeOf V))
    (h : tape.size ≠ 0) :
    backwardOf zero add one tape = (List.range tape.size).foldl
      (fun gr j => backStep add tape gr (tape.size - 1 - j))
      ((tape.map fun nd => zero nd.value).set! (tape.size - 1) one) := by
  unfold backwardOf backStep push
  simp only [h, ite_false, Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size,
    List.forIn_pure_yield_eq_foldl, pure_bind, Id.run_pure, Nat.sub_zero, Nat.add_sub_cancel,
    Nat.div_one, bind_pure, ← List.range_eq_range']

variable {zero : V → V} {add : V → V → V} {tape : Array (NodeOf V)}
  {Fits : Nat → V → Prop} {P : Nat → V → M}

/-- Adding gradients to nodes that are counted adds what they pair to. -/
theorem push_spec (hs : Sound zero add tape Fits P) (c : Nat → Bool) (l : List (Nat × V)) :
    ∀ grads : Array V, grads.size = tape.size → (∀ i < tape.size, Fits i grads[i]!) →
      (∀ x ∈ l, x.1 < tape.size ∧ c x.1 = true ∧ Fits x.1 x.2) →
      (push add grads l).size = tape.size ∧ (∀ i < tape.size, Fits i (push add grads l)[i]!) ∧
      (∀ i, (∀ x ∈ l, x.1 ≠ i) → (push add grads l)[i]! = grads[i]!) ∧
      pairing tape.size c P (push add grads l) =
        pairing tape.size c P grads + total (l.map fun x => P x.1 x.2) := by
  induction l with
  | nil => exact fun grads hz hf _ => ⟨hz, hf, fun _ _ => rfl, (Lean.Grind.AddCommMonoid.add_zero _).symm⟩
  | cons x l ih =>
    intro grads hz hf hl
    obtain ⟨hx, hc, hfx⟩ := hl x (by simp)
    have ha := hs.add x.1 hx _ _ (hf x.1 hx) hfx
    obtain ⟨h1, h2, h3, h4⟩ := ih (grads.set! x.1 (add grads[x.1]! x.2)) (by simpa using hz)
      (fun i hi => by
        rw [get_set! grads (by omega)]
        split
        · next h => subst h; exact ha.1
        · exact hf i hi)
      fun y hy => hl y (by simp [hy])
    refine ⟨h1, h2, fun i hi => ?_, ?_⟩
    · refine (h3 i fun y hy => hi y (by simp [hy])).trans ?_
      rw [get_set! grads (by omega), ite_eq_right fun h => hi x (by simp) h.symm]
    · refine h4.trans ?_
      show _ = _ + (P x.1 x.2 + _)
      rw [← Lean.Grind.AddCommMonoid.add_assoc]
      congr 1
      refine total_update hx ?_ fun i _ hne => ?_
      · simp only [hc, ite_true]
        rw [get_set! grads (by omega), ite_eq_left rfl, ha.2]
      · rw [get_set! grads (by omega), ite_eq_right hne]

/-- **The backward pass does the chain rule.** On a tape whose nodes are sound, what
the seed `one` on the last node pairs to is the sum, over the leaves, of what their
gradients pair to. Every node's gradient has the right shape. -/
theorem backwardOf_sound (hs : Sound zero add tape Fits P) (h0 : tape.size ≠ 0) {one : V}
    (h1 : Fits (tape.size - 1) one) :
    (backwardOf zero add one tape).size = tape.size ∧
      (∀ i < tape.size, Fits i (backwardOf zero add one tape)[i]!) ∧
      P (tape.size - 1) one =
        pairing tape.size (isLeaf tape) P (backwardOf zero add one tape) := by
  rw [backwardOf_eq _ _ _ _ h0]
  -- What is still to be handed on: nodes below `k`, and the leaves.
  let c : Nat → Nat → Bool := fun k i => decide (i < k) || isLeaf tape i
  have hinit : ∀ i < tape.size, (tape.map fun nd => zero nd.value)[i]! = zero tape[i]!.value := by
    intro i hi
    rw [getElem!_pos _ i (by simpa using hi), Array.getElem_map, getElem!_pos tape i hi]
  have key : ∀ m ≤ tape.size, ∀ gr, gr = (List.range m).foldl
      (fun gr j => backStep add tape gr (tape.size - 1 - j))
      ((tape.map fun nd => zero nd.value).set! (tape.size - 1) one) →
      gr.size = tape.size ∧ (∀ i < tape.size, Fits i gr[i]!) ∧
        P (tape.size - 1) one = pairing tape.size (c (tape.size - m)) P gr := by
    intro m
    induction m with
    | zero =>
      rintro - gr rfl
      refine ⟨by simp, fun i hi => ?_, ?_⟩
      · simp only [List.range_zero, List.foldl_nil]
        rw [get_set! _ (by simp; omega)]
        split
        · next h => subst h; exact h1
        · rw [hinit i hi]; exact (hs.zero i hi).1
      · simp only [List.range_zero, List.foldl_nil]
        have hzero : ∀ n, total ((List.range n).map fun _ => (0 : M)) = 0 := by
          intro n
          induction n with
          | zero => rfl
          | succ n ih => rw [total_range_succ, ih, zero_add']
        rw [← zero_add' (P (tape.size - 1) one), ← hzero tape.size]
        refine (total_update (p := tape.size - 1) (by omega) ?_ fun i hi hne => ?_).symm
        · have : c (tape.size - 0) (tape.size - 1) = true := by simp [c]; omega
          rw [this, get_set! _ (by simp; omega)]
          simp [zero_add']
        · rw [get_set! _ (by simp; omega), ite_eq_right hne, hinit i hi, (hs.zero i hi).2]
          split <;> rfl
    | succ m ih =>
      rintro hm gr rfl
      rw [List.range_succ, List.foldl_append]
      obtain ⟨hz, hf, he⟩ := ih (by omega) _ rfl
      generalize (List.range m).foldl _ _ = gr at hz hf he ⊢
      simp only [List.foldl_cons, List.foldl_nil]
      have hk : tape.size - 1 - m < tape.size := by omega
      have hk' : tape.size - m = tape.size - 1 - m + 1 := by omega
      have hk'' : tape.size - (m + 1) = tape.size - 1 - m := by omega
      rw [hk'] at he
      rw [hk'']
      generalize tape.size - 1 - m = k at *
      have hzip : ∀ x ∈ tape[k]!.parents.toList.zip (tape[k]!.vjp gr[k]!).toList, x.1 < k :=
        fun x hx => hs.earlier k hk x.1 (Array.mem_toList_iff.mp (List.of_mem_zip hx).1)
      obtain ⟨p1, p2, -, p4⟩ := push_spec hs (c k) _ gr hz hf fun x hx =>
        ⟨Nat.lt_trans (hzip x hx) hk, by simp [c, hzip x hx], hs.fits k hk _ (hf k hk) x hx⟩
      refine ⟨p1, p2, he.trans (Eq.trans ?_ p4.symm)⟩
      by_cases hl : tape[k]!.parents = #[]
      · rw [hl]
        show _ = _ + (0 : M)
        rw [Lean.Grind.AddCommMonoid.add_zero]
        refine total_congr fun i _ => ?_
        have : c (k + 1) i = c k i := by
          by_cases h : i = k
          · subst h; simp [c, isLeaf, hl]
          · simp only [c]; congr 1; simp; omega
        rw [this]
      · refine total_update hk ?_ fun i _ hne => ?_
        · have h1 : c (k + 1) k = true := by simp [c]
          have h2 : c k k = false := by simp [c, isLeaf, hl]
          simp only [h1, h2, ite_true]
          rw [← hs.adjoint k hk hl _ (hf k hk)]
          simp [zero_add']
        · have : c (k + 1) i = c k i := by simp only [c]; congr 1; simp; omega
          rw [this]
  obtain ⟨a, b, e⟩ := key tape.size (Nat.le_refl _) _ rfl
  refine ⟨a, b, e.trans (total_congr fun i _ => ?_)⟩
  simp [c]

end

end ProofFormer.AD
