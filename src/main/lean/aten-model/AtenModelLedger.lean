import Ledger
import AtenModel.Decomp
import AtenModel.Kernel
import AtenModel.Pointwise
import AtenModel.Reduce
import AtenModel.Shape
import AtenModel.Tensor

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "libtorch model"

claim "The model's index operations read the entries that their rules say" proved
    AtenModel.T.get_tabulate AtenModel.get_permuteCore AtenModel.T.get_reduceWith
claim "libtorch computes what the model says, for 306 operations, and for the backward ones" tested
    exe "aten-model/aten-model-check"

area "torchproof"

claim "The generated bindings call the libtorch functions they name" tested
    exe "torchproof/torchproof-ops" exe "torchproof/torchproof-smoke"
claim "ProofFormer's block on libtorch agrees with the proved one" tested
    exe "proofformer-torch/proofformer-torch-check"

paper "torchproof-proofs"

result "Theorem 6.2" "Row-major order is a bijection" proved
    AtenModel.ravel_lt AtenModel.unravel_ravel AtenModel.valid_unravel AtenModel.ravel_unravel
result "Theorem 7.2" "Every operation's specification is its index rule" proved
    AtenModel.T.wf_tabulate AtenModel.T.get_tabulate
result "Theorem 7.3" "Extensionality" proved AtenModel.T.ext_get AtenModel.T.tabulate_get
result "Theorem 8.2" "Pointwise operations" proved
    AtenModel.T.get_map AtenModel.T.get_zipWithCore AtenModel.T.map_map AtenModel.T.broadcastShapes_self
result "Theorem 9.1" "Reshaping moves no data" proved AtenModel.data_reshape
result "Theorem 9.2" "The index rule of `permute`" proved AtenModel.get_permuteCore
result "Theorem 10.2" "A reduction folds exactly its group" proved AtenModel.T.get_reduceWith
result "Lemma 11.1" "Offsets from strides" proved
    AtenModel.Decomp.Proofs.offsetOf_strides AtenModel.Decomp.Proofs.strides_getD
    AtenModel.Decomp.Proofs.ravel_shift
result "Theorem 11.2" "The `as_strided` decomposition of `narrow`" proved
    AtenModel.Decomp.Proofs.narrow_reads_same
result "Theorem 11.3" "The decomposition of `t`" proved AtenModel.Decomp.Proofs.t_eq
result "Lemma 12.1" "Basis tensors" proved AtenModel.Kernel.basis_shape AtenModel.Kernel.basis_wf
