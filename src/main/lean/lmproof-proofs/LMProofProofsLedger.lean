import Ledger
import LMProofProofs.Decoder
import LMProofProofs.Lora
import LMProofProofs.Vjp

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "lmproof, gradients"

claim "The decoder's training gradient is the derivative of its loss, over the reals" proved
    LMProof.Model.lossAndGrad_hasFDerivAt LMProof.Model.lossAndGrad_directional
claim "So is LoRA's, for the adapters on a frozen model" proved
    LMProof.Lora.lora_hasFDerivAt LMProof.Lora.targets_fits
claim "Every layer's backward map is the transpose of its derivative, over the reals" proved
    LMProof.Model.matNT_adjoint LMProof.Model.embed_adjoint LMProof.Model.rmsnorm_adjoint
    LMProof.Model.rotate_adjoint LMProof.Model.attention_adjoint LMProof.Model.swiglu_adjoint
    LMProof.Model.crossEntropy_adjoint

paper "lmproof-paper"

result "Lemma 2.14" "Each VJP is a transpose" proved
    LMProof.Model.matNT_adjoint LMProof.Model.embed_adjoint LMProof.Model.rmsnorm_adjoint
    LMProof.Model.rotate_adjoint LMProof.Model.attention_adjoint LMProof.Model.swiglu_adjoint
    LMProof.Model.crossEntropy_adjoint
result "Theorem 2.15" "The training gradient is the derivative of the loss" proved
    LMProof.Model.lossAndGrad_hasFDerivAt
result "Corollary 2.16" "Along a line" proved LMProof.Model.lossAndGrad_directional
result "Theorem 5.4" "The adapters' gradient is the derivative" proved LMProof.Lora.lora_hasFDerivAt
