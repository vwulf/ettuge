import ProofFormer.Tensor
import ProofFormer.Proofs.Vec

/-!
# Proofs about the tensor block

`BlockT.run_dense` (core Lean, in `ProofFormer.Tensor`) says the tensor block on
the reference backend is `Block.run`. So the theorems about `Block.run` carry
over unchanged; here, permutation equivariance.
-/

namespace ProofFormer.Backend

open ProofFormer

/-- The tensor block on `Dense` is permutation-equivariant: reorder the tokens
and the output is reordered the same way. -/
theorem BlockT.run_dense_perm {α : Type} [CommSemiring α] [Div α] [Max α] [Exp α]
    {d k h n : ℕ} (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α)
    (σ : Equiv.Perm (Fin n)) (xs : Vec n (Vec d α)) :
    (BlockT.ofBlock (T := Dense α) blk).run scale (Vec.perm σ xs)
      = Vec.perm σ ((BlockT.ofBlock (T := Dense α) blk).run scale xs) := by
  rw [BlockT.run_dense, BlockT.run_dense]
  exact Block.run_perm blk _ (fun σ s => softmax_perm scale σ s) _ σ xs

end ProofFormer.Backend
