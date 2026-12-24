import ProofFormer.Autodiff

/-!
# Backpropagation as lenses

A layer with its backward pass is a pair of maps: forward, `x ↦ f x`, and
backward, which takes the input `x` and a gradient of the output to a gradient of
the input. Such a pair is a *lens*, and lenses compose: forward passes run one way
and backward passes the other. Backpropagation through a stack of layers is that
composition (Fong, Spivak and Tuyéras, "Backprop as Functor", 2019; Cruttwell et
al., "Categorical Foundations of Gradient-Based Learning", 2022).

* `comp_assoc`, `id_comp`, `comp_id`: how a stack is bracketed doesn't matter;
* `Adjoint.comp`, `Adjoint.par`, `Adjoint.residual`: if each layer's backward map
  is the transpose of its derivative, so is the composite's: one after another,
  side by side, and around a residual connection;
* `backward_stack`: recording a stack of layers on the tape and running the
  tape's own backward pass gives the composite lens's backward map.

A decoder is not a chain: the residual stream is read twice, and a key head by
several query heads. The theorem that covers any graph is
`ProofFormer.AD.backwardOf_sound`; `backward_stack` is proved from it.

Core Lean only.
-/

namespace ProofFormer.AD

/-- A map `X → Y` with a backward map: given the input, from gradients of the
output to gradients of the input. -/
structure Lens (X X' Y Y' : Type) where
  fwd : X → Y
  bwd : X → Y' → X'

namespace Lens
variable {X X' Y Y' Z Z' W W' : Type}

/-- The layer that does nothing. -/
def id : Lens X X' X X' := ⟨fun x => x, fun _ g => g⟩

/-- `f`, then `g`: forward passes run left to right, backward passes right to left,
and `g`'s backward map is given the value that `f` computed. -/
def comp (f : Lens X X' Y Y') (g : Lens Y Y' Z Z') : Lens X X' Z Z' :=
  ⟨fun x => g.fwd (f.fwd x), fun x dz => f.bwd x (g.bwd (f.fwd x) dz)⟩

theorem comp_assoc (f : Lens X X' Y Y') (g : Lens Y Y' Z Z') (h : Lens Z Z' W W') :
    (f.comp g).comp h = f.comp (g.comp h) := rfl
theorem id_comp (f : Lens X X' Y Y') : id.comp f = f := rfl
theorem comp_id (f : Lens X X' Y Y') : f.comp id = f := rfl

/-- Two layers side by side. -/
def par (f : Lens X X' Y Y') (g : Lens Z Z' W W') : Lens (X × Z) (X' × Z') (Y × W) (Y' × W') :=
  ⟨fun x => (f.fwd x.1, g.fwd x.2), fun x d => (f.bwd x.1 d.1, g.bwd x.2 d.2)⟩

/-- A residual connection: `x + f x`. The gradient goes both ways and is summed. -/
def residual [Add X] [Add X'] (f : Lens X X' X X') : Lens X X' X X' :=
  ⟨fun x => x + f.fwd x, fun x d => d + f.bwd x d⟩

/-- Layers one after another. -/
def stack : List (Lens X X' X X') → Lens X X' X X'
  | [] => id
  | l :: ls => l.comp (stack ls)

/-- Splitting a network into two halves splits its backward pass. -/
theorem stack_append (l l' : List (Lens X X' X X')) : stack (l ++ l') = (stack l).comp (stack l') := by
  induction l with
  | nil => rfl
  | cons f l ih => exact congrArg f.comp ih

/-! ## Transposes compose -/

section
variable {R DX DY DZ DW : Type}

/-- The backward map of `f` is the transpose of the derivative `jvp` (which takes
the input and a small change of it to the change of the output), under pairings of
gradients with changes. -/
def Adjoint (f : Lens X X' Y Y') (jvp : X → DX → DY) (px : X' → DX → R) (py : Y' → DY → R) : Prop :=
  ∀ x dx g, py g (jvp x dx) = px (f.bwd x g) dx

theorem Adjoint.id (px : X' → DX → R) : (id : Lens X X' X X').Adjoint (fun _ dx => dx) px px :=
  fun _ _ _ => rfl

/-- **The chain rule for lenses.** The derivative of a composite is the composite
of the derivatives, and its transpose is the composite lens's backward map. -/
theorem Adjoint.comp {f : Lens X X' Y Y'} {g : Lens Y Y' Z Z'} {jf : X → DX → DY} {jg : Y → DY → DZ}
    {px : X' → DX → R} {py : Y' → DY → R} {pz : Z' → DZ → R} (hf : f.Adjoint jf px py)
    (hg : g.Adjoint jg py pz) : (f.comp g).Adjoint (fun x dx => jg (f.fwd x) (jf x dx)) px pz :=
  fun x dx d => (hg _ _ d).trans (hf x dx _)

theorem Adjoint.par [Add R] {f : Lens X X' Y Y'} {g : Lens Z Z' W W'} {jf : X → DX → DY}
    {jg : Z → DZ → DW} {px : X' → DX → R} {py : Y' → DY → R} {pz : Z' → DZ → R} {pw : W' → DW → R}
    (hf : f.Adjoint jf px py) (hg : g.Adjoint jg pz pw) :
    (f.par g).Adjoint (fun x (dx : DX × DZ) => (jf x.1 dx.1, jg x.2 dx.2))
      (fun g dx => px g.1 dx.1 + pz g.2 dx.2) (fun g (dy : DY × DW) => py g.1 dy.1 + pw g.2 dy.2) :=
  fun x dx d => congr (congrArg _ (hf x.1 dx.1 d.1)) (hg x.2 dx.2 d.2)

theorem Adjoint.residual [Add R] [Add X] [Add X'] [Add DX] {f : Lens X X' X X'} {jf : X → DX → DX}
    {px : X' → DX → R} (hf : f.Adjoint jf px px) (hl : ∀ a b dx, px (a + b) dx = px a dx + px b dx)
    (hr : ∀ a dx dy, px a (dx + dy) = px a dx + px a dy) :
    f.residual.Adjoint (fun x dx => dx + jf x dx) px px :=
  fun x dx d => (hr _ _ _).trans ((congrArg _ (hf x dx d)).trans (hl _ _ _).symm)

end

/-! ## The tape runs the composite -/

section
variable {V : Type} [Inhabited V]

/-- Record a layer on the tape. -/
def run (l : Lens V V V V) (x : Var []) : TapeOf V (Var []) := do
  let X ← val x
  record (l.fwd X) #[x.id] fun g => #[l.bwd X g]

def runAll : List (Lens V V V V) → Var [] → TapeOf V (Var [])
  | [], x => pure x
  | l :: ls, x => do runAll ls (← l.run x)

/-- The tape of a stack of layers run on `x`. -/
def tape (ls : List (Lens V V V V)) (x : V) : Array (NodeOf V) :=
  ((do runAll ls (← record x #[] fun _ => #[])).run #[]).2

/-- What the tape of a stack holds: the input as a leaf, then a node per layer
that reads the one before it. -/
structure IsStack (ls : List (Lens V V V V)) (x : V) (t : Array (NodeOf V)) : Prop where
  size : t.size = ls.length + 1
  leaf : t[0]!.parents = #[]
  value : ∀ i ≤ ls.length, t[i]!.value = (stack (ls.take i)).fwd x
  parents : ∀ i < ls.length, t[i + 1]!.parents = #[i]
  vjp : ∀ (i : Nat) (h : i < ls.length), ∀ g,
    t[i + 1]!.vjp g = #[ls[i].bwd ((stack (ls.take i)).fwd x) g]

theorem push_get! (t : Array (NodeOf V)) (nd : NodeOf V) (i : Nat) (h : i ≤ t.size) :
    (t.push nd)[i]! = if i < t.size then t[i]! else nd := by
  rw [getElem!_pos _ i (by simp; omega), Array.getElem_push]
  split
  · rw [getElem!_pos t i (by assumption)]
  · rfl

theorem isStack_push {ls : List (Lens V V V V)} {x : V} {t : Array (NodeOf V)} (h : IsStack ls x t)
    (l : Lens V V V V) :
    IsStack (ls ++ [l]) x (((l.run ⟨ls.length⟩).run t).2) := by
  have hv : (t[ls.length]?.map (·.value)).getD default = (stack ls).fwd x := by
    have := h.value ls.length (Nat.le_refl _)
    rw [List.take_length] at this
    rw [← this, getElem?_pos t _ (by rw [h.size]; omega), getElem!_pos t _ (by rw [h.size]; omega)]
    rfl
  show IsStack _ _ (t.push ⟨l.fwd ((t[ls.length]?.map (·.value)).getD default), #[ls.length],
    fun g => #[l.bwd ((t[ls.length]?.map (·.value)).getD default) g]⟩)
  rw [hv]
  have hsz := h.size
  constructor
  · simp [hsz]
  · rw [push_get! _ _ _ (by omega), ite_eq_left (by omega)]; exact h.leaf
  · intro i hi
    simp only [List.length_append, List.length_singleton] at hi
    rw [push_get! _ _ _ (by omega)]
    by_cases hl : i ≤ ls.length
    · rw [ite_eq_left (by omega), List.take_append_of_le_length hl]; exact h.value i hl
    · have : i = ls.length + 1 := by omega
      subst this
      rw [ite_eq_right (by omega), List.take_of_length_le (by simp), stack_append]
      rfl
  · intro i hi
    simp only [List.length_append, List.length_singleton] at hi
    rw [push_get! _ _ _ (by omega)]
    by_cases hl : i < ls.length
    · rw [ite_eq_left (by omega)]; exact h.parents i hl
    · have : i = ls.length := by omega
      subst this
      rw [ite_eq_right (by omega)]
  · intro i hi g
    simp only [List.length_append, List.length_singleton] at hi
    rw [push_get! _ _ _ (by omega), List.take_append_of_le_length (by omega)]
    by_cases hl : i < ls.length
    · rw [ite_eq_left (by omega), List.getElem_append_left hl]; exact h.vjp i hl g
    · have : i = ls.length := by omega
      subst this
      rw [ite_eq_right (by omega), List.getElem_append_right (by omega), List.take_length]
      simp

theorem isStack_runAll (l' : List (Lens V V V V)) :
    ∀ (ls : List (Lens V V V V)) (x : V) (t : Array (NodeOf V)), IsStack ls x t →
      IsStack (ls ++ l') x ((runAll l' ⟨ls.length⟩).run t).2 := by
  induction l' with
  | nil => intro ls x t h; rw [List.append_nil]; exact h
  | cons l l' ih =>
    intro ls x t h
    have hp := ih _ x _ (isStack_push h l)
    have hid : ((l.run ⟨ls.length⟩).run t).1 = (⟨(ls ++ [l]).length⟩ : Var []) := by
      show (⟨t.size⟩ : Var []) = _
      rw [h.size]; simp
    rw [List.append_assoc, List.singleton_append, ← hid] at hp
    exact hp

theorem isStack_tape (ls : List (Lens V V V V)) (x : V) : IsStack ls x (tape ls x) := by
  refine isStack_runAll ls [] x #[⟨x, #[], fun _ => #[]⟩] ⟨rfl, rfl, ?_, ?_, ?_⟩
  · intro i hi
    have : i = 0 := by simpa using hi
    subst this; rfl
  · intro i hi; simp at hi
  · intro i hi; simp at hi

variable [Lean.Grind.AddCommMonoid V]

/-- **The tape's backward pass on a stack of layers is the composite lens's backward
map**, when each layer's backward map is additive in the gradient, as a transpose
is. -/
theorem backward_stack (ls : List (Lens V V V V)) (x one : V)
    (h0 : ∀ l ∈ ls, ∀ y, l.bwd y 0 = 0) (ha : ∀ l ∈ ls, ∀ y a b, l.bwd y (a + b) = l.bwd y a + l.bwd y b) :
    (backwardOf (fun _ => 0) (· + ·) one (tape ls x))[0]! = (stack ls).bwd x one := by
  have ht := isStack_tape ls x
  generalize tape ls x = t at ht
  have hsz := ht.size
  have lin : ∀ l' : List (Lens V V V V), (∀ l ∈ l', l ∈ ls) → ∀ y,
      (stack l').bwd y 0 = 0 ∧ ∀ a b, (stack l').bwd y (a + b) = (stack l').bwd y a + (stack l').bwd y b := by
    intro l'
    induction l' with
    | nil => exact fun _ _ => ⟨rfl, fun _ _ => rfl⟩
    | cons l l' ih =>
      intro hm y
      obtain ⟨i0, ia⟩ := ih (fun k hk => hm k (by simp [hk])) (l.fwd y)
      constructor
      · show l.bwd y ((stack l').bwd _ 0) = 0
        rw [i0, h0 l (hm l (by simp))]
      · intro a b
        show l.bwd y ((stack l').bwd _ (a + b)) = l.bwd y _ + l.bwd y _
        rw [ia, ha l (hm l (by simp))]
  have hs : Sound (fun _ => 0) (· + ·) t (fun _ _ => True)
      (fun i g => (stack (ls.take i)).bwd x g) := by
    constructor
    · exact fun i _ => ⟨trivial, (lin _ (fun l hl => List.mem_of_mem_take hl) x).1⟩
    · exact fun i _ a b _ _ => ⟨trivial, (lin _ (fun l hl => List.mem_of_mem_take hl) x).2 a b⟩
    · intro i hi y hy
      cases i with
      | zero => rw [ht.leaf] at hy; simp at hy
      | succ i => rw [ht.parents i (by omega)] at hy; simp at hy; omega
    · exact fun _ _ _ _ _ _ => trivial
    · intro i hi hp g _
      cases i with
      | zero => exact absurd ht.leaf hp
      | succ i =>
        have hi' : i < ls.length := by omega
        rw [ht.parents i hi', ht.vjp i hi' g, List.take_succ_eq_append_getElem hi', stack_append]
        exact (Lean.Grind.AddCommMonoid.add_zero _).symm
  obtain ⟨-, -, he⟩ := backwardOf_sound hs (by omega) (one := one) trivial
  simp only [hsz, Nat.add_sub_cancel, List.take_length] at he
  rw [he]
  generalize backwardOf _ _ _ t = gr
  have : ∀ n, pairing (n + 1) (fun i => i == 0) (fun i g => (stack (ls.take i)).bwd x g) gr = gr[0]! := by
    intro n
    induction n with
    | zero => exact (Lean.Grind.AddCommMonoid.add_zero _)
    | succ n ih =>
      unfold pairing at ih ⊢
      rw [total_range_succ, ih]
      exact Lean.Grind.AddCommMonoid.add_zero _
  rw [← this ls.length]
  refine (total_congr fun i hi => ?_).symm
  have : isLeaf t i = (i == 0) := by
    cases i with
    | zero => simp [isLeaf, ht.leaf]
    | succ i => simp [isLeaf, ht.parents i (by omega)]
  rw [this]

end
end Lens
end ProofFormer.AD
