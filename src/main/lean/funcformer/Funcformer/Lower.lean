import Funcformer.Tensor

/-!
# Lowering containers to tensors (roadmap phase T2)

A tensor library only knows dense arrays, so a Funcformer block over trees or
functions has to reach it as a block over vectors. This file says when that is
exact.

* A `Lowering f g` is a map `f α → g α` that commutes with `map` and `pair`.
  `Lowering.block_run` is the general theorem: if it also carries the counit of
  `f` to the counit of `g`, it carries `Block.run` over `f` to `Block.run` over
  `g`. No other property of the containers is used, because the block only
  touches its sequence container through `map`, `pair` and `counit`.
* Trees of one fixed shape (`Shaped s`) form an applicative. Two lowerings out of
  it give the tree instance on tensors: `Shaped.val` into `Tree`, and
  `Shaped.toVec` into `Vec`, reading the leaves left to right. Every container a
  block builds from its input has the input's shape, so this covers a block on
  any tree.
* `Funcformer.Proofs.Lower` supplies the counit hypotheses (sums of leaves, which
  need associativity, so Mathlib) and states the result for trees.

Distributions do not lower this way: their `pair` is the independent product, so
two distributions on `n` points pair to one on `n²`. The Chebyshev block is
already dense (coefficient vectors and kernel matrices) and is written over the
backend in `Funcformer.ChebT`.

Core Lean only.
-/

namespace Funcformer

/-! ## Lowerings and the general theorem -/

/-- A map between sequence containers that commutes with `map` and `pair`. -/
structure Lowering (f g : Type → Type) [Applicative f] [Applicative g] where
  φ : {α : Type} → f α → g α
  map_eq : ∀ {α β : Type} (h : α → β) (x : f α), φ (h <$> x) = h <$> φ x
  pair_eq : ∀ {α β : Type} (a : f α) (b : f β), φ (pair a b) = pair (φ a) (φ b)

namespace Lowering
variable {f g : Type → Type} [Applicative f] [Applicative g]

/-- The softmax commutes with a lowering that preserves the counit on scalars. -/
theorem softmax_eq (L : Lowering f g) {α : Type} [Counit f α] [Counit g α] [Exp α] [Div α]
    (hc : ∀ x : f α, counit x = counit (L.φ x)) (scale : α) (x : f α) :
    L.φ (softmax scale x) = softmax scale (L.φ x) := by
  simp only [softmax, L.map_eq, hc]

/-- **Lowering a block.** If `L` carries the counit of `f` to the counit of `g`,
on scalars and on model vectors, and the softmaxes correspond, then lowering the
output of a block is running the block on the lowered input. -/
theorem block_run [LawfulFunctor g] (L : Lowering f g) {d k h : Type → Type} {α : Type}
    [Applicative d] [Applicative k] [Applicative h] [Add α] [Mul α]
    [Counit d α] [Counit k α] [Counit h α] [Add (d α)]
    [Counit f (d α)] [Counit g (d α)]
    (hc : ∀ x : f (d α), counit x = counit (L.φ x))
    (blk : Block d k h α) (softF : f α → f α) (softG : g α → g α)
    (hsoft : ∀ x, L.φ (softF x) = softG (L.φ x)) (act : α → α) (xs : f (d α)) :
    L.φ (blk.run softF act xs) = blk.run softG act (L.φ xs) := by
  simp only [Block.run, attention, mulMM, mulMMT, L.map_eq, L.pair_eq, hc, Functor.map_map]
  simp only [hsoft, L.map_eq, Functor.map_map]

end Lowering

/-! ## Trees of a fixed shape -/

namespace Tree
variable {α β : Type}

/-- The shape of a tree: the tree with its leaves erased. -/
def shape (t : Tree α) : Tree Unit := t.map fun _ => ()

theorem map_map (f : α → β) {γ : Type} (g : β → γ) (t : Tree α) :
    (t.map f).map g = t.map (g ∘ f) := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [map, ihl, ihr]

@[simp] theorem shape_leaf (a : α) : (leaf a).shape = leaf () := rfl
@[simp] theorem shape_node (l r : Tree α) : (node l r).shape = node l.shape r.shape := rfl

@[simp] theorem shape_map (f : α → β) (t : Tree α) : (t.map f).shape = t.shape := by
  simp only [shape, map_map]

theorem map_id' (t : Tree α) : t.map (fun a => a) = t := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [map, ihl, ihr]

instance : LawfulFunctor Tree where
  map_const := rfl
  id_map t := map_id' t
  comp_map f g t := (map_map f g t).symm

/-- A shape is its own shape. -/
@[simp] theorem shape_shape (s : Tree Unit) : s.shape = s := by
  induction s with
  | leaf u => rfl
  | node l r ihl ihr => simp [ihl, ihr]

@[simp] theorem leaves_map (f : α → β) (t : Tree α) : (t.map f).leaves = t.leaves.map f := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [map, leaves, ihl, ihr]

/-- Zipping two trees of the same shape keeps that shape. -/
theorem shape_zip {a : Tree α} {b : Tree β} (h : a.shape = b.shape) : (zip a b).shape = a.shape := by
  induction a generalizing b with
  | leaf x =>
    cases b with
    | leaf y => rfl
    | node l r => simp at h
  | node l r ihl ihr =>
    cases b with
    | leaf y => simp at h
    | node l' r' =>
      simp only [shape_node, Tree.node.injEq] at h
      simp [zip, ihl h.1, ihr h.2]

/-- On trees of the same shape, `zip` zips the leaves. -/
theorem leaves_zip {a : Tree α} {b : Tree β} (h : a.shape = b.shape) :
    (zip a b).leaves = a.leaves.zip b.leaves := by
  induction a generalizing b with
  | leaf x =>
    cases b with
    | leaf y => rfl
    | node l r => simp at h
  | node l r ihl ihr =>
    cases b with
    | leaf y => simp at h
    | node l' r' =>
      simp only [shape_node, Tree.node.injEq] at h
      simp only [zip, leaves, ihl h.1, ihr h.2]
      rw [List.zip_append]
      have hl : l.leaves.length = l'.leaves.length := by
        have := congrArg (fun t => t.leaves.length) h.1
        simpa [shape] using this
      exact hl

theorem length_leaves_eq {a : Tree α} {b : Tree β} (h : a.shape = b.shape) :
    a.leaves.length = b.leaves.length := by
  have := congrArg (fun t => t.leaves.length) h
  simpa [shape] using this

end Tree

/-- Trees of shape `s`. Pairing two of them is zipping, so they form an
applicative, and their leaves are a vector of fixed length. -/
structure Shaped (s : Tree Unit) (α : Type) where
  tree : Tree α
  shape_eq : tree.shape = s

namespace Shaped
variable {s : Tree Unit} {α β : Type}

@[ext] theorem ext {x y : Shaped s α} (h : x.tree = y.tree) : x = y := by
  cases x; cases y; cases h; rfl

instance : Applicative (Shaped s) where
  map f x := ⟨x.tree.map f, by simp [x.shape_eq]⟩
  pure a := ⟨s.map fun _ => a, by simp⟩
  seq f x := ⟨(Tree.zip f.tree (x ()).tree).map fun p => p.1 p.2, by
    rw [Tree.shape_map, Tree.shape_zip (f.shape_eq.trans (x ()).shape_eq.symm), f.shape_eq]⟩

@[simp] theorem tree_map (h : α → β) (x : Shaped s α) : (h <$> x).tree = x.tree.map h := rfl

/-- Pairing in `Shaped s` is pairing the underlying trees. -/
@[simp] theorem tree_pair (a : Shaped s α) (b : Shaped s β) : (pair a b).tree = pair a.tree b.tree := rfl

instance [Add α] : Counit (Shaped s) α := ⟨fun x => Tree.sum x.tree⟩

/-- Forget the shape: a lowering into `Tree`. -/
def val : Lowering (Shaped s) Tree where
  φ x := x.tree
  map_eq _ _ := rfl
  pair_eq _ _ := rfl

theorem length_leaves (x : Shaped s α) : x.tree.leaves.length = s.leaves.length :=
  Tree.length_leaves_eq (by rw [x.shape_eq, Tree.shape_shape])

/-- The leaves, left to right, as a vector. -/
def leavesVec (x : Shaped s α) : Vec s.leaves.length α :=
  ⟨x.tree.leaves.toArray, by simp [length_leaves]⟩

@[simp] theorem get_leavesVec (x : Shaped s α) (i : Fin s.leaves.length) :
    (leavesVec x).get i = x.tree.leaves[i.val]'(by rw [length_leaves]; exact i.isLt) := by
  simp [leavesVec, Vec.get]

/-- The leaves of a pair are the pairs of leaves. -/
theorem leaves_pair (a : Shaped s α) (b : Shaped s β) :
    (pair a b).tree.leaves = a.tree.leaves.zip b.tree.leaves := by
  have hs : (a.tree.map (Prod.mk (β := β))).shape = b.tree.shape := by simp [a.shape_eq, b.shape_eq]
  show (Tree.map (fun p => p.1 p.2) (Tree.zip (a.tree.map (Prod.mk (β := β))) b.tree)).leaves = _
  rw [Tree.leaves_map, Tree.leaves_zip hs, Tree.leaves_map, List.zip_map_left, List.map_map]
  conv => rhs; rw [← List.map_id (a.tree.leaves.zip b.tree.leaves)]
  congr 1

/-- Read the leaves: a lowering into vectors. -/
def toVec : Lowering (Shaped s) (Vec s.leaves.length) where
  φ := leavesVec
  map_eq h x := by
    apply Vec.ext; intro i
    simp
  pair_eq a b := by
    apply Vec.ext; intro i
    simp only [get_leavesVec, Vec.get_pair]
    rw [List.getElem_of_eq (leaves_pair a b)]
    simp

/-- The leaves of a shaped tree, as a list, are its vector of leaves. -/
theorem toList_leavesVec (x : Shaped s α) : (leavesVec x).toList = x.tree.leaves := by
  apply List.ext_getElem
  · simp [Vec.toList, length_leaves]
  · intro i h₁ h₂
    simp [Vec.toList]

/-- A block on shaped trees is the block on the underlying trees. The counits
agree by definition, so this holds for any scalar type. -/
theorem block_run_val {d k h : Nat} {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Exp α]
    (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α) (act : α → α) (x : Shaped s (Vec d α)) :
    (blk.run (softmax scale) act x).tree = blk.run (softmax scale) act x.tree :=
  val.block_run (fun _ => rfl) blk _ _ (fun y => val.softmax_eq (fun _ => rfl) scale y) act x

end Shaped

/-- View a tree as a tree of its own shape. -/
def Tree.shaped {α : Type} (t : Tree α) : Shaped t.shape α := ⟨t, rfl⟩

end Funcformer
