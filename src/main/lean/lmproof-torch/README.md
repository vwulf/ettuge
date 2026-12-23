# lmproof-torch: lmproof's models on libtorch

lmproof's language models (the A1 decoder, SmolLM2-135M, LoRA, the A3 mixture of experts, A4 DeepSeek-V3 MLA, A5 BERT, A6 ViT, A7 CLIP, A8 Mamba, A9 Gated DeltaNet, A10 SD3's diffusion transformer, A11 the Fourier neural operator, A12 owkin's VN-EGNN, A13 an Evoformer block) lowered onto
libtorch through [torchproof](../torchproof), and checked against
[lmproof](../lmproof)'s own kernels.

- `LMProof.Lower` (in lmproof, core Lean): the decoder written once against
  `Ops m T`, the operations it needs on tensors `T` in a monad `m` (embedding,
  linear, RMSNorm, RoPE, causal grouped-query attention, SwiGLU, add, scale,
  cross-entropy), with `Net.withAdapters` for LoRA. Its `reference` instance
  is lmproof's kernels over `FloatArray`, and `lmproof-model` checks that
  `Lower.forward` over it equals the tape's logits bit for bit.
- `LMProofTorch/Ops.lean`: `Ops IO Tensor`, each operation as libtorch calls
  in Float64 on the CPU. RoPE is Hugging Face's `rotate_half` on a
  `[batch, n, heads, hd]` view; attention repeats key/value heads
  (`repeat_interleave`), masks the upper triangle to `-∞` and takes `softmax`.
  Results keep torch's autograd graph.
- `Main.lean`: `lmproof-torch-check`.

Run `../torchproof/scripts/build-shim.sh` from `../torchproof` first, and
`scripts/fetch-smollm2.sh` from `../lmproof` for the SmolLM2 checks. Results on
the cloud container (one process, CPU):

| Check | Result |
| --- | --- |
| A1 on 12 random models (MHA, GQA, MQA, tied): logits, loss | 3.1e-15, 3.3e-16 relative |
| gradients of every parameter, torch autograd vs lmproof's tape | 1.2e-14 relative |
| LoRA (q,v and all seven projections, tied and untied): logits, adapter gradients | 1.6e-15, 7.5e-15 relative |
| MoE (A3), 4 small Mixtrals: logits, router logits vs `Moe.logits` | 5.8e-15, 1.6e-15 relative |
| MLA (A4), 6 random DeepSeek-style models vs `Mla.logits`; tiny DeepSeek-V3.1 vs PyTorch float64 | 2.2e-15; router 1.2e-15, logits 6.4e-16, 12 greedy tokens the same |
| BERT (A5), 6 random encoders vs `Bert.mlmLogits`; BERT-Tiny vs PyTorch float64 | 2.3e-15; logits 1.2e-15, log-sum-exp 2.5e-14, top 5 at [MASK] the same |
| ViT (A6), 6 random models vs `Vit.logits`; ViT-Tiny vs PyTorch float64 | 8.8e-16; logits 1.2e-15, top 5 the same |
| CLIP (A7), both towers of 6 random models vs `Clip`'s; TinyCLIP vs PyTorch float64 | 6.1e-16, 9.8e-16; image 1.1e-15, text 7.8e-16, logits 8.5e-16, loss 2.4e-13, captions right |
| Mamba (A8), 6 random models vs `Mamba.logits`; Mamba-130M vs PyTorch float64 | 1.2e-15; 4.5e-15 (`conv1d` with `groups = di`, `softplus`, and a log-depth doubling scan over the whole `n × di × N` state) |
| Gated DeltaNet (A9), 6 random Qwen3.5-style models vs `Qwen35.logits`; Qwen3.5-0.8B-Base's first 4 layers vs PyTorch float64 | 8.5e-15; 1.3e-15 (the rule as a log-depth doubling scan of affine steps, batched `matmul`s of `dk × dk` and `dk × dv` matrices) |
| SD3's transformer (A10), a random 3-layer model and tiny-sd3-pipe vs diffusers float64: velocity, 4 guided Euler steps, loss | 8.5e-16, 6.6e-15, 2.9e-16; 3.5e-16, 3.3e-16, 6.4e-16 |
| Flow-matching training (A10) on autograd: the loss's gradient vs finite differences of `Dit.forward`; 100 SGD steps on 4 latents | 8.8e-12 (relative to the largest); loss 1.03 → 0.30 |
| FNO (A11), a small random one and The Well's FNO-turbulent_radiative_layer_2D vs neuraloperator float64 | 9.4e-16; 1.9e-15 (`rfftn`, `einsum` over the kept modes, `irfftn`) |
| owkin's VN-EGNN (A12), on a made-up 32-residue protein vs owkin's code float64 | 3.6e-16 binding-site logits, 7.6e-16 virtual-node positions, 1.8e-15 features, 3.6e-15 confidence (the means over edges by `index_add`) |
| ESMFold's first trunk block (A13, the Evoformer), 10 residues vs transformers float64 | residue state 7.6e-17, pair state 5.8e-16 (attention batched with `matmul`, the triangle products as a batched `matmul` over channels) |
| SmolLM2-135M, 10 tokens: logits vs lmproof | 8.9e-15 relative; lmproof 5.8 s, libtorch 0.06–0.09 s |
| ARC-Easy, 100 questions on libtorch vs PyTorch's recorded scores | acc 0.58, acc_norm 0.52, log-likelihoods 1.3e-13; 1–2.5 min (lmproof: 12 min on 4 cores) |
| TinyMixtral-4x248M-MoE, 12 tokens, vs PyTorch float64 (local only, ~12 GB) | router logits 4.4e-16, logits 1.0e-15, log-sum-exp 1.1e-14 in 0.24 s; 12 greedy tokens the same |

The eval (`LMProof.BackendCheck.arcEasy`, shared with
[lmproof-jax](../lmproof-jax)) runs a question's choices as one padded batch
from scratch, with no KV cache: libtorch is fast enough that it doesn't matter
at this size.
