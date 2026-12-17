import AtenModel.Tensor
import AtenModel.Scalar

/-!
# Elementwise operations and broadcasting

`map` applies a scalar function to every entry. `zipWith` and `zipWith3` first
broadcast their arguments to a common shape, the way torch does: shapes are
aligned at their last axis, missing leading axes count as size 1, and an axis
of size 1 stretches to match. `broadcastShapes` is that rule; it fails exactly
when torch raises its "must match the size" error.

The theorems state each operation's index spec: the entry of the result at
index `i` is the scalar function of the arguments' entries at the broadcast
index of `i`.
-/

namespace AtenModel

open T

/-- The shape two broadcast shapes produce, or torch's error. -/
def broadcastShapes (a b : List Nat) : Except String (List Nat) :=
  let n := max a.length b.length
  let pa := List.replicate (n - a.length) 1 ++ a
  let pb := List.replicate (n - b.length) 1 ++ b
  (pa.zip pb).mapM fun (x, y) =>
    if x == y then pure x
    else if x == 1 then pure y
    else if y == 1 then pure x
    else throw s!"The size of tensor a ({x}) must match the size of tensor b ({y}) at a non-singleton dimension"

/-- The index of an argument of shape `s` that index `i` of the broadcast shape
reads: drop the leading axes `s` doesn't have, and read 0 along axes of size 1. -/
def broadcastIndex (s : List Nat) (i : List Nat) : List Nat :=
  (s.zip (i.drop (i.length - s.length))).map fun (d, j) => if d == 1 then 0 else j

namespace T

variable {α β γ δ : Type} [Inhabited α] [Inhabited β] [Inhabited γ]

def map (f : α → β) (x : T α) : T β := tabulate x.shape fun i => f (x.get i)

/-- Read `x` as if broadcast to shape `o`. -/
def bget (x : T α) (i : List Nat) : α := x.get (broadcastIndex x.shape i)

def zipWithCore (o : List Nat) (f : α → β → γ) (x : T α) (y : T β) : T γ :=
  tabulate o fun i => f (x.bget i) (y.bget i)

def zipWith (f : α → β → γ) (x : T α) (y : T β) : Except String (T γ) := do
  let o ← broadcastShapes x.shape y.shape
  return zipWithCore o f x y

def zipWith3 (f : α → β → γ → δ) (x : T α) (y : T β) (z : T γ) : Except String (T δ) := do
  let o ← broadcastShapes x.shape y.shape
  let o ← broadcastShapes o z.shape
  return tabulate o fun i => f (x.bget i) (y.bget i) (z.bget i)

omit [Inhabited γ] in
theorem get_map (f : α → β) {x : T α} {i : List Nat} (h : Valid x.shape i) :
    (x.map f).get i = f (x.get i) := get_tabulate _ h

theorem get_zipWithCore {o : List Nat} (f : α → β → γ) (x : T α) (y : T β)
    {i : List Nat} (h : Valid o i) :
    (zipWithCore o f x y).get i = f (x.get (broadcastIndex x.shape i)) (y.get (broadcastIndex y.shape i)) :=
  get_tabulate _ h

/-- Mapping is functorial: two maps are one map of the composite. -/
theorem map_map (f : α → β) (g : β → γ) (x : T α) :
    (x.map f).map g = x.map (g ∘ f) :=
  ext_get (wf_tabulate _ _) (wf_tabulate _ _) rfl fun i h => by
    have h' : Valid x.shape i := h
    have h1 : ((x.map f).map g).get i = g ((x.map f).get i) := get_map g h'
    rw [h1, get_map f h', get_map (g ∘ f) h']
    rfl

/-- Broadcasting a shape against itself changes nothing. -/
theorem broadcastShapes_self (s : List Nat) : broadcastShapes s s = .ok s := by
  unfold broadcastShapes
  simp only [Nat.max_self, Nat.sub_self, List.replicate_zero, List.nil_append]
  induction s with
  | nil => rfl
  | cons d ds ih =>
    simp only [List.zip_cons_cons, List.mapM_cons, BEq.rfl, ite_true] at ih ⊢
    rw [ih]; rfl

end T

end AtenModel
