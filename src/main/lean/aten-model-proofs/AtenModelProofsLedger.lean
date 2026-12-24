import Ledger
import AtenModelProofs.Chol
import AtenModelProofs.Det
import AtenModelProofs.Jacobi
import AtenModelProofs.LU
import AtenModelProofs.Loops
import AtenModelProofs.QR
import AtenModelProofs.Rat
import AtenModelProofs.Solve
import AtenModelProofs.SolveT

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "libtorch model"

claim "LU, determinant, solve, inverse, Cholesky, QR and Jacobi in the model satisfy their laws" proved
    AtenModel.Linalg.Proofs.luPLU_mul AtenModel.Linalg.Proofs.detMat_eq_det
    AtenModel.Linalg.Proofs.luSolve_mul AtenModel.Linalg.Proofs.invMat_spec

paper "torchproof-proofs"

result "Lemma 15.1" "The loop is a fold" proved
    AtenModel.Linalg.Proofs.luFactor_eq AtenModel.Linalg.Proofs.triSolveVec_eq
result "Lemma 15.2" "One step, entry by entry" proved
    AtenModel.Linalg.Proofs.get_elim AtenModel.Linalg.Proofs.get_scaleCol AtenModel.Linalg.Proofs.get_swapR
    AtenModel.Linalg.Proofs.pivot_bounds AtenModel.Linalg.Proofs.pivot_zero
result "Theorem 16.2" "The invariant" proved AtenModel.Linalg.Proofs.inv_steps
result "Theorem 16.3" "PLU = A" proved AtenModel.Linalg.Proofs.luPLU_mul
result "Theorem 17.1" "`linalg_det` is the determinant" proved
    AtenModel.Linalg.Proofs.detMat_eq_det AtenModel.Linalg.Proofs.detMat_mul
    AtenModel.Linalg.Proofs.detMat_transpose
result "Theorem 18.1" "Forward and back substitution" proved
    AtenModel.Linalg.Proofs.triSolveVec_lower AtenModel.Linalg.Proofs.triSolveVec_upper
result "Lemma 19.1" "Info records a zero on U's diagonal" proved
    AtenModel.Linalg.Proofs.diag_step AtenModel.Linalg.Proofs.det_ne_zero_iff
    AtenModel.Linalg.Proofs.info_steps
result "Theorem 19.2" "`getrs` solves AX = B" proved AtenModel.Linalg.Proofs.luSolve_mul
result "Theorem 19.3" "`inv` is the inverse" proved
    AtenModel.Linalg.Proofs.invMat_spec AtenModel.Linalg.Proofs.invMat_mul
    AtenModel.Linalg.Proofs.invMat_eq_none_iff
result "Theorem 20.1" "The laws hold for the model's own rational code" proved
    AtenModel.Linalg.Proofs.fieldish_rat AtenModel.Linalg.Proofs.rat_luPLU_mul
    AtenModel.Linalg.Proofs.rat_pivotOK AtenModel.Linalg.Proofs.rat_invMat_eq_none_iff
result "Theorem 21.1" "Transposed `getrs`" proved AtenModel.Linalg.Proofs.luSolveT_mul
result "Theorem 22.1" "Cholesky" proved
    AtenModel.Linalg.Proofs.cholMat_lower AtenModel.Linalg.Proofs.cholMat_upper
    AtenModel.Linalg.Proofs.cholMat_posDef AtenModel.Linalg.Proofs.cholMat_isSome_iff
result "Lemma 23.1" "One reflector" proved
    AtenModel.Linalg.Proofs.larfg_spec AtenModel.Linalg.Proofs.Hm_mul_self
result "Theorem 23.2" "QR" proved AtenModel.Linalg.Proofs.qr_complete AtenModel.Linalg.Proofs.qr_reduced
result "Lemma 24.1" "The `eigh` angle" proved
    AtenModel.Linalg.Proofs.eigh_t AtenModel.Linalg.Proofs.eigh_rot_facts AtenModel.Linalg.Proofs.eigh_rot_toM
result "Theorem 24.2" "Jacobi invariants" proved
    AtenModel.Linalg.Proofs.eighSweeps_inv AtenModel.Linalg.Proofs.eighSweeps_diag
    AtenModel.Linalg.Proofs.hestenesSweeps_inv AtenModel.Linalg.Proofs.hestenesSweeps_factor
    AtenModel.Linalg.Proofs.hestenesSweeps_orth AtenModel.Linalg.Proofs.eighSweeps_spectral
