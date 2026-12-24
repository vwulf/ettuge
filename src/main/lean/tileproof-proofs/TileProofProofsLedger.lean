import Ledger
import TileProofProofs.OnlineSoftmax

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "tileproof"

claim "Online softmax is softmax, and no factor exceeds one" proved
    TileProofProofs.result_eq_softmax TileProofProofs.factors_le_one

paper "tileproof-paper"

result "Lemma 12.1" "Shift" proved TileProofProofs.wsum_shift
result "Theorem 12.2" "The invariant" proved TileProofProofs.step_inv TileProofProofs.run_inv
result "Theorem 12.3" "Online softmax is softmax" proved TileProofProofs.result_eq_softmax
result "Theorem 12.4" "No overflow" proved TileProofProofs.factors_le_one

paper "tileproof-proofs"

result "Lemma 17.1" "Shift" proved TileProofProofs.wsum_shift TileProofProofs.vsum_shift
result "Theorem 17.2" "Invariant" proved
    TileProofProofs.init_inv TileProofProofs.step_inv TileProofProofs.run_inv
result "Theorem 17.3" "Online softmax is softmax" proved
    TileProofProofs.result_shift_free TileProofProofs.result_eq_softmax
result "Theorem 17.4" "No factor exceeds one" proved TileProofProofs.factors_le_one
