import Ledger
import JaxProof.Faithful
import JaxProof.Grad

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "jaxproof"

claim "The program traced for XLA means ProofFormer's block" proved JaxProof.Hlo.eval_run_block
claim "XLA computes that meaning, and its gradients agree with the tape's" tested
    exe "jaxproof/jaxproof-check"
claim "The printer writes each operation as its StableHLO operation" trusted
    "a wrong name is caught only if the numbers change"

paper "jaxproof-paper"

result "Lemma 4.1" "One per operation" proved JaxProof.Hlo.eval_linear JaxProof.Hlo.eval_relu
result "Theorem 4.2" "The traced program computes the block of the dense backend" proved JaxProof.Hlo.eval_run
result "Theorem 4.3" "The traced program computes ProofFormer's block" proved JaxProof.Hlo.eval_run_block
result "Theorem 8.1" "The training program's first result is the block" proved
    JaxProof.Grad.eval_lossAndGrad_y
