/-!
# Tensors as index functions

The model's tensor is libtorch's contiguous tensor with nothing else: a shape
and the entries in row-major order. Every operation in the model is written as
an *index function*, a rule saying which input entry (or entries) each output
entry comes from, and `tabulate` turns that rule into the row-major array.

This file proves the one fact that makes that sound: reading index `i` of
`tabulate s f` gives `f i` (`get_tabulate`). Every operation's spec is then the
index rule it was built from, read off by `get_tabulate`.
-/

namespace AtenModel

/-- The number of entries of a tensor of shape `s`. -/
def numel (s : List Nat) : Nat := s.foldr (· * ·) 1

@[simp] theorem numel_nil : numel [] = 1 := rfl
@[simp] theorem numel_cons (d : Nat) (ds : List Nat) : numel (d :: ds) = d * numel ds := rfl

/-- The row-major offset of index `i` in shape `s`. -/
def ravel : List Nat → List Nat → Nat
  | _ :: ds, i :: is => i * numel ds + ravel ds is
  | _, _ => 0

/-- The index at row-major offset `k` in shape `s`. -/
def unravel : List Nat → Nat → List Nat
  | [], _ => []
  | _ :: ds, k => (k / numel ds) :: unravel ds (k % numel ds)

/-- `i` is an index of shape `s`: one coordinate per axis, each in range. -/
def Valid : List Nat → List Nat → Prop
  | [], [] => True
  | d :: ds, i :: is => i < d ∧ Valid ds is
  | _, _ => False

theorem ravel_lt : ∀ {s i : List Nat}, Valid s i → ravel s i < numel s
  | [], [], _ => by simp [ravel]
  | d :: ds, i :: is, ⟨hi, hr⟩ => by
    have ih := ravel_lt hr
    simp only [ravel, numel_cons]
    have h1 : (i + 1) * numel ds ≤ d * numel ds := Nat.mul_le_mul_right _ hi
    rw [Nat.succ_mul] at h1
    omega

theorem unravel_ravel : ∀ {s i : List Nat}, Valid s i → unravel s (ravel s i) = i
  | [], [], _ => rfl
  | _ :: ds, i :: is, ⟨_, hr⟩ => by
    have hlt := ravel_lt hr
    have hpos : 0 < numel ds := Nat.lt_of_le_of_lt (Nat.zero_le _) hlt
    simp only [ravel, unravel]
    rw [Nat.mul_comm, Nat.mul_add_div hpos, Nat.div_eq_of_lt hlt, Nat.add_zero,
      Nat.mul_add_mod, Nat.mod_eq_of_lt hlt, unravel_ravel hr]

theorem valid_unravel : ∀ {s : List Nat} {k : Nat}, k < numel s → Valid s (unravel s k)
  | [], _, _ => trivial
  | d :: ds, k, h => by
    simp only [numel_cons] at h
    have hpos : 0 < numel ds := Nat.pos_of_ne_zero (by intro h0; simp [h0] at h)
    refine ⟨?_, valid_unravel (Nat.mod_lt _ hpos)⟩
    exact (Nat.div_lt_iff_lt_mul hpos).2 h

theorem ravel_unravel : ∀ {s : List Nat} {k : Nat}, k < numel s → ravel s (unravel s k) = k
  | [], k, h => by simp at h; simp [ravel, h]
  | d :: ds, k, h => by
    simp only [numel_cons] at h
    have hpos : 0 < numel ds := Nat.pos_of_ne_zero (by intro h0; simp [h0] at h)
    simp only [unravel, ravel, ravel_unravel (Nat.mod_lt k hpos)]
    exact Nat.div_add_mod' k (numel ds)

theorem Valid.length : ∀ {s i : List Nat}, Valid s i → i.length = s.length
  | [], [], _ => rfl
  | _ :: _, _ :: _, ⟨_, h⟩ => by simp [h.length]

/-- A tensor: a shape and its entries in row-major order. -/
structure T (α : Type) where
  shape : List Nat
  data : Array α
  deriving Repr, Inhabited

namespace T

variable {α β : Type}

/-- The tensor is well formed: one entry per index. -/
def WF (x : T α) : Prop := x.data.size = numel x.shape

/-- The entry at index `i`. -/
def get [Inhabited α] (x : T α) (i : List Nat) : α := x.data.getD (ravel x.shape i) default

/-- The tensor of shape `s` whose entry at index `i` is `f i`. -/
def tabulate (s : List Nat) (f : List Nat → α) : T α :=
  ⟨s, Array.ofFn (n := numel s) fun k => f (unravel s k.val)⟩

@[simp] theorem shape_tabulate (s : List Nat) (f : List Nat → α) : (tabulate s f).shape = s := rfl

theorem wf_tabulate (s : List Nat) (f : List Nat → α) : (tabulate s f).WF := by
  simp [WF, tabulate]

/-- The defining property of `tabulate`: index `i` of `tabulate s f` is `f i`. -/
theorem get_tabulate [Inhabited α] {s i : List Nat} (f : List Nat → α) (h : Valid s i) :
    (tabulate s f).get i = f i := by
  have hlt := ravel_lt h
  simp [get, tabulate, Array.getD, hlt, unravel_ravel h]

/-- A tensor is determined by its shape and its entries at valid indices. -/
theorem ext_get [Inhabited α] {x y : T α} (hx : x.WF) (hy : y.WF) (hs : x.shape = y.shape)
    (h : ∀ i, Valid x.shape i → x.get i = y.get i) : x = y := by
  cases x with | mk sx dx => cases y with | mk sy dy =>
  simp only at hs; subst hs
  simp only [WF] at hx hy
  congr 1
  apply Array.ext (by rw [hx, hy])
  intro k hk _
  have hv := valid_unravel (s := sx) (k := k) (hx ▸ hk)
  have := h _ hv
  simp only [get, ravel_unravel (hx ▸ hk), Array.getD, hk, dite_true] at this
  simpa [hy ▸ hx ▸ hk] using this

end T

/-- Every tensor is the tabulation of its own entries. -/
theorem T.tabulate_get {α : Type} [Inhabited α] {x : T α} (hx : x.WF) : T.tabulate x.shape x.get = x :=
  T.ext_get (T.wf_tabulate _ _) hx rfl fun _ h => T.get_tabulate _ h

end AtenModel
