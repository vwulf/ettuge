import Ledger

/-! The claims of [`mlxproof`](../mlxproof), [`proofformer-mlx`](../proofformer-mlx) and this package in the stack's
ledger, checked as it builds: [`../ledger`](../ledger). -/

area "mlxproof, Apple's MLX from Lean"

claim "Arrays whose shapes do not fit do not compile" tested exe "mlxproof/mlxproof-check"
claim "Each of MLX's operations that is given a type computes its definition, on the CPU and on a Mac's GPU, but for rounding" tested
    exe "mlxproof/mlxproof-check"
claim "A type here that says another shape or dtype than MLX gives is an error, not a wrong number" tested
    exe "mlxproof/mlxproof-check"
claim "ProofFormer's block on MLX gives the proved block's output, and MLX's gradients agree with the tape's, but for rounding" tested
    exe "proofformer-mlx/proofformer-mlx-check"
claim "Mixtral and OLMoE with weights of 4 and 8 bits, as one graph on MLX, give the logits of `lmproof-experts` but for rounding, and in float32 the same text" tested
    exe "lmproof-mlx/lmproof-mlx-check"
claim "Llama with plain weights on MLX gives the logits of `LMProof.Decode` but for rounding, and in float32 the same text" tested
    exe "lmproof-mlx/lmproof-mlx-check"
claim "Several texts in one pass, each with its own number of next tokens, are in float32 the texts written alone" tested
    exe "lmproof-mlx/lmproof-mlx-check"
claim "The indices given to `take` and `gather` are in range" trusted
    "MLX reads whatever is there if one is not; the models check token ids, and take the others from a sort or a top k"
