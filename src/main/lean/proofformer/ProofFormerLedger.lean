import Ledger
import ProofFormer.Autodiff
import ProofFormer.Instances
import ProofFormer.Lens
import ProofFormer.Lower
import ProofFormer.Proofs.Autodiff
import ProofFormer.Proofs.Cheb
import ProofFormer.Proofs.Dist
import ProofFormer.Proofs.Lower
import ProofFormer.Proofs.Tensor
import ProofFormer.Proofs.Tree
import ProofFormer.Proofs.Vec
import ProofFormer.Tape
import ProofFormer.Tensor

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "ProofFormer"

claim "The block does not depend on the order of its tokens" proved ProofFormer.Block.run_perm
claim "The tensor block is the block of the proofs" proved ProofFormer.Backend.BlockT.run_dense
claim "The fast CPU backend (`Flat`) agrees with the proved one (`Dense`)" tested
    exe "proofformer/proofformer-tensor-suite"
claim "The tape's forward pass is the tensor block, bit for bit on floats" proved
    ProofFormer.AD.lossAndGrad_forward
claim "The backward pass sums the chain rule over any graph of operations" proved
    ProofFormer.AD.backwardOf_sound
claim "The tape's gradients are the derivatives, over the reals" proved
    ProofFormer.AD.lossAndGrad_hasFDerivAt ProofFormer.AD.lossAndGrad_directional
claim "On floats, the tape's gradients agree with finite differences" tested
    exe "proofformer/proofformer-train"
claim "The continuous block in tensor form is the one on functions" tested
    exe "proofformer/proofformer-tensor-suite"
claim "How well truncated series approximate ReLU and softmax" open "no theorem bounds the error"
claim "How far results in `Float` are from those over the reals" open
    "Lean's `Float` is opaque; every numeric check has a tolerance"

paper "proofformer-paper"

result "Theorem 3.3" "Vec n is a lawful applicative" proved ProofFormer.Vec.instLawfulApplicative
result "Lemma 3.4" "The counit is the sum" proved ProofFormer.Vec.foldl_add_eq ProofFormer.Vec.get_sum
result "Theorem 3.5" "Agreement with linear algebra" proved ProofFormer.Vec.dot_eq ProofFormer.Vec.get_mulMV
result "Lemma 5.2" "Refinement is associative" proved ProofFormer.Tree.zip_assoc
result "Theorem 5.3" "Tree is a lawful applicative" proved ProofFormer.Tree.instLawfulApplicative
result "Theorem 5.5" "Dist P is lawful when P is a monoid" proved ProofFormer.Dist.instLawfulApplicative
result "Lemma 6.2" "Softmax commutes with permutations" proved ProofFormer.softmax_perm
result "Theorem 6.3" "Attention ignores the order of keys and values" proved ProofFormer.attention_perm_keys
result "Theorem 6.4" "Self-attention is equivariant" proved ProofFormer.attention_perm
result "Theorem 6.5" "A block is equivariant" proved
    ProofFormer.Block.run_perm ProofFormer.softmax_attention_perm
result "Lemma 7.3" "Integrals of U" proved ProofFormer.integral_U ProofFormer.integral_U'
result "Theorem 7.4" "Integrals of T" proved ProofFormer.integral_T
result "Theorem 7.5" "The weight matrix is exact" proved ProofFormer.integral_T_mul_T
result "Theorem 7.6" "The executable dot product is the integral" proved
    ProofFormer.CFun.integral_eval_mul_eval ProofFormer.CFun.dot_toCVec
result "Corollary 7.7" "The kernel application is exact on polynomials" argued
    "It follows from Theorem 7.5 by linearity."
result "Lemma 8.2" "Softmax" proved ProofFormer.Lowering.softmax_eq
result "Theorem 8.3" "Lowering a block" proved ProofFormer.Lowering.block_run
result "Lemma 8.5" "The counits agree" proved ProofFormer.Shaped.counit_scalar ProofFormer.Shaped.counit_vec
result "Theorem 8.6" "Trees on vectors" proved ProofFormer.Tree.block_run_leaves
result "Theorem 8.7" "The tensor block on Dense" proved
    ProofFormer.Backend.BlockT.run_dense ProofFormer.Backend.BlockT.run_dense_perm

result "Theorem 9.1" "The tape computes the block" proved
    ProofFormer.AD.lossAndGrad_forward ProofFormer.AD.lossAndGrad_loss
result "Theorem 9.2" "The backward pass does the chain rule" proved ProofFormer.AD.backwardOf_sound
result "Proposition 9.3" "Transposes compose" proved
    ProofFormer.AD.Lens.Adjoint.comp ProofFormer.AD.Lens.Adjoint.par ProofFormer.AD.Lens.Adjoint.residual
result "Theorem 9.4" "The tape runs the composite" proved ProofFormer.AD.Lens.backward_stack
result "Lemma 9.5" "Each VJP is a transpose" proved
    ProofFormer.AD.linear_adjoint ProofFormer.AD.scores_adjoint ProofFormer.AD.mix_adjoint
    ProofFormer.AD.softmaxRows_adjoint ProofFormer.AD.add_adjoint ProofFormer.AD.addBias_adjoint
    ProofFormer.AD.relu_adjoint ProofFormer.AD.mse_adjoint
result "Theorem 9.6" "The gradient is the derivative of the loss" proved ProofFormer.AD.lossAndGrad_hasFDerivAt
result "Corollary 9.7" "Along a line" proved ProofFormer.AD.lossAndGrad_directional

paper "torchproof-paper"

result "Theorem 5.1" "The tensor block is the applicative block" proved ProofFormer.Backend.BlockT.run_dense

paper "torchproof-proofs"

result "Theorem 3.1" "Vectors are a lawful applicative" proved ProofFormer.Vec.instLawfulApplicative
result "Lemma 3.2" "The counit is the sum" proved ProofFormer.Vec.foldl_add_eq ProofFormer.Vec.counit_eq
result "Lemma 3.3" "Sums of vectors, entry by entry" proved ProofFormer.Vec.get_sum
result "Theorem 3.4" "The generic operations are linear algebra" proved
    ProofFormer.Vec.dot_eq ProofFormer.Vec.get_mulMV
result "Lemma 4.1" "Permutations commute with the vector operations" proved
    ProofFormer.Vec.map_perm ProofFormer.Vec.pair_perm ProofFormer.Vec.sum_perm ProofFormer.Vec.sum_perm_vec
result "Lemma 4.2" "Softmax commutes with permutations" proved ProofFormer.softmax_perm
result "Lemma 4.3" "Attention ignores the order of keys" proved ProofFormer.attention_perm_keys
result "Theorem 4.4" "Self-attention is equivariant" proved ProofFormer.attention_perm
result "Theorem 4.5" "A block is equivariant" proved ProofFormer.Block.run_perm
result "Lemma 5.1" "The dense backend, operation by operation" proved
    ProofFormer.Dense.add_pair ProofFormer.Dense.linear_run
result "Theorem 5.2" "The tensor block is the applicative block" proved ProofFormer.Backend.BlockT.run_dense
result "Corollary 5.3" "The tensor block is equivariant" proved ProofFormer.Backend.BlockT.run_dense_perm
