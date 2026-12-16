import ProofFormer.Lower
import ProofFormer.Proofs.Vec

/-!
# Trees on tensors

The counit of `Shaped s` sums the leaves bottom-up; the counit of `Vec` sums them
left to right from `0`. They agree in any commutative monoid, which is the one
fact `Lowering.block_run` still needs. So a block on a tree is the block on the
vector of its leaves, and, by `BlockT.run_dense`, the tensor block on `Dense`.
-/

namespace ProofFormer

open Finset

theorem Tree.sum_eq_sum_leaves {β : Type} [AddMonoid β] (t : Tree β) : Tree.sum t = t.leaves.sum := by
  induction t with
  | leaf a => simp [Tree.sum, Tree.leaves]
  | node l r ihl ihr => simp [Tree.sum, Tree.leaves, ihl, ihr, List.sum_append]

theorem Tree.get_sum {β : Type} [Add β] {d : ℕ} (t : Tree (Vec d β)) (j : Fin d) :
    (Tree.sum t).get j = Tree.sum (t.map (·.get j)) := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [Tree.sum, Tree.map, Vec.get_add, ihl, ihr]

/-- A sum over `Fin n` of the entries of a list of length `n`. -/
theorem sum_fin_getElem {β : Type} [AddCommMonoid β] {n : ℕ} (l : List β) (h : l.length = n) :
    ∑ i : Fin n, l[i.val]'(h ▸ i.isLt) = l.sum := by
  subst h
  rw [← List.sum_ofFn, List.ofFn_getElem]

namespace Shaped
variable {s : Tree Unit}

theorem sum_leavesVec {β : Type} [AddCommMonoid β] (x : Shaped s β) :
    Vec.sum (leavesVec x) = x.tree.leaves.sum := by
  rw [Vec.sum_eq]
  simp only [get_leavesVec]
  exact sum_fin_getElem _ (length_leaves x)

theorem counit_scalar {β : Type} [AddCommMonoid β] (x : Shaped s β) :
    counit x = counit (toVec.φ x) := by
  show Tree.sum x.tree = Vec.sum (leavesVec x)
  rw [sum_leavesVec, Tree.sum_eq_sum_leaves]

theorem counit_vec {β : Type} [AddCommMonoid β] {d : ℕ} (x : Shaped s (Vec d β)) :
    counit x = counit (toVec.φ x) := by
  show Tree.sum x.tree = Vec.sum (leavesVec x)
  apply Vec.ext; intro j
  rw [Tree.get_sum, Vec.get_sum]
  have hm := toVec.map_eq (fun v : Vec d β => v.get j) x
  have hc := counit_scalar ((fun v : Vec d β => v.get j) <$> x)
  change Tree.sum (x.tree.map _) = Vec.sum (leavesVec ((fun v : Vec d β => v.get j) <$> x)) at hc
  rw [hc]
  change Vec.sum (toVec.φ _) = _
  rw [hm, Vec.sum_eq]
  simp only [Vec.get_map]
  rfl

/-- A block on a shaped tree, read off at the leaves, is the block on the vector
of leaves. -/
theorem block_run_toVec {α : Type} [CommSemiring α] [Div α] [Exp α] {d k h : ℕ}
    (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α) (act : α → α) (x : Shaped s (Vec d α)) :
    leavesVec (blk.run (softmax scale) act x) = blk.run (softmax scale) act (leavesVec x) :=
  toVec.block_run (fun y => counit_vec y) blk _ _
    (fun y => toVec.softmax_eq (fun z => counit_scalar z) scale y) act x

end Shaped

/-- **Trees on tensors.** The leaves of a block run on any tree are the block run
on the vector of its leaves, which is the tensor block on `Dense`
(`BlockT.run_dense`). -/
theorem Tree.block_run_leaves {α : Type} [CommSemiring α] [Div α] [Exp α] {d k h : ℕ}
    (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α) (act : α → α) (t : Tree (Vec d α)) :
    (blk.run (softmax scale) act t).leaves
      = (blk.run (softmax scale) act (Shaped.leavesVec t.shaped)).toList := by
  rw [← Shaped.block_run_toVec, Shaped.toList_leavesVec, Shaped.block_run_val]
  rfl

end ProofFormer
