# lmproof-jax: lmproof's models on XLA

lmproof's language models (the A1 decoder, SmolLM2-135M, LoRA, the A3 mixture of experts, A4 DeepSeek-V3 MLA, A5 BERT, A6 ViT, A7 CLIP, A8 Mamba, A9 Gated DeltaNet, A10 SD3's diffusion transformer, A11 the Fourier neural operator, A12 owkin's VN-EGNN, A13 an Evoformer block) traced to
**StableHLO** and run on **XLA**'s CPU client through the PJRT C API, with the
shim from [jaxproof](../jaxproof), and checked against [lmproof](../lmproof)'s
own kernels. No Python: Lean prints the program and the shim hands it to XLA.

- `LMProofJax/Builder.lean`: a small tracer. `B` is a state monad that writes
  one `func.func @main`, an operation per line; a `Val` is a value's name and
  shape. Weights, token ids and RoPE tables are function arguments, so the
  same shapes print the same text and XLA compiles them once. jaxproof's `Hlo`
  is typed by shape and proved to mean ProofFormer's block, but the decoder
  needs operations it does not have (gather, 4- and 5-dimensional reshapes,
  batched `dot_general`, slices, concatenation, `log`, an `iota` mask), so this
  tracer is untyped: XLA's verifier checks shapes when it compiles, and the
  checks below check the numbers.
- `LMProofJax/Ops.lean`: `ops : LMProof.Lower.Ops B Val`, so `Lower.forward`
  (from lmproof, the same decoder `lmproof-torch` runs) traces the whole model
  as one program, LoRA included. Embedding is a `gather`; RoPE is Hugging
  Face's `rotate_half` on a `[batch, n, heads, hd]` reshape; attention
  broadcasts each key/value head over its query group, masks with `iota`
  compares and a `select` to `-∞`, and takes a stable softmax.
- **Gradients as programs.** StableHLO has no autodiff, so `ops` keeps a tape
  of the decoder's operations and `grad loss wrt` traces the backward pass:
  each operation's vector–Jacobian product (the ones lmproof's tape uses), in
  reverse, summing a value's cotangents where it is used twice (a tied
  embedding). The loss and every gradient come out of one XLA program.
- `Main.lean`: `lmproof-jax-check`.

Run `../jaxproof/scripts/fetch-pjrt.sh` from `../jaxproof` first, and
`scripts/fetch-smollm2.sh` from `../lmproof` for the SmolLM2 checks. Results on
the cloud container (one process, CPU, f64):

| Check | Result |
| --- | --- |
| A1 on 12 random models (MHA, GQA, MQA, tied): logits, loss | 2.3e-15, 5.0e-16 relative |
| gradients of every parameter, traced backward pass vs lmproof's tape | 1.3e-14 relative |
| LoRA (q,v and all seven projections, tied and untied): logits, adapter gradients | 2.3e-15, 1.0e-14 relative |
| MoE (A3), 4 small Mixtrals, one dense program: logits, router logits vs `Moe.logits` | 1.9e-15, 7.1e-16 relative (forward only) |
| MLA (A4), 6 random DeepSeek-style models vs `Mla.logits`; tiny DeepSeek-V3.1 vs PyTorch float64 | 2.9e-15; router 1.8e-15, logits 1.1e-15, 12 greedy tokens the same (forward only) |
| BERT (A5), 6 random encoders vs `Bert.mlmLogits`; BERT-Tiny vs PyTorch float64 | 3.3e-15; logits 1.5e-15, log-sum-exp 2.8e-14, top 5 at [MASK] the same (forward only; GELU via CHLO `erf`) |
| ViT (A6), 6 random models vs `Vit.logits`; ViT-Tiny vs PyTorch float64 | 1.4e-15; logits 4.3e-15, top 5 the same (forward only) |
| CLIP (A7), both towers of 6 random models vs `Clip`'s; TinyCLIP vs PyTorch float64 | 5.1e-16, 6.1e-16; image 9.7e-16, text 9.7e-16, logits 4.2e-16, loss 7.6e-13, captions right (forward only) |
| Mamba (A8), 6 random models vs `Mamba.logits`; Mamba-130M vs PyTorch float64 | 1.3e-15; 6.5e-15 (shifted slices for the convolution, `select` for softplus, a log-depth doubling scan; forward only) |
| Gated DeltaNet (A9), 6 random Qwen3.5-style models vs `Qwen35.logits`; Qwen3.5-0.8B-Base's first 4 layers vs PyTorch float64 | 2.6e-15; 1.9e-15 (the rule as a doubling scan of affine steps by batched `dot_general`; forward only) |
| SD3's transformer (A10), a random 3-layer model and tiny-sd3-pipe vs diffusers float64: velocity, 4 guided Euler steps, loss | 8.5e-16, 6.9e-15, 2.9e-16; 4.4e-16, 4.0e-16, 6.4e-16 (forward only) |
| FNO (A11), a small random one and The Well's FNO-turbulent_radiative_layer_2D vs neuraloperator float64 | 1.2e-15; 2.4e-15 (the DFT's matrices for the kept modes as `dot_general`s; forward only) |
| owkin's VN-EGNN (A12), on a made-up 32-residue protein vs owkin's code float64 | 2.0e-14 binding-site logits, 2.6e-14 virtual-node positions, 9.1e-14 features, 8.7e-14 confidence (the means over edges as `dot_general`s with a `1/deg` matrix; forward only) |
| ESMFold's first trunk block (A13, the Evoformer), 10 residues vs transformers float64 | residue state 6.1e-16, pair state 2.8e-15 (the triangle products as one `dot_general` batched over channels; forward only) |
| SmolLM2-135M, 10 tokens: logits vs lmproof | 1.3e-14 relative; lmproof 6.1 s, XLA 1.1 s with compiling, 0.66 s compiled |
| ARC-Easy, 100 questions on XLA vs PyTorch's recorded scores | acc 0.58, acc_norm 0.52, log-likelihoods 1.4e-13; 5.4 min |

The eval pads each question's choices to a multiple of 32 tokens, so a few
programs are compiled rather than one per question. Most of XLA's time is
copying the 135M weights (1 GB in f64) into the client on every call: the shim
keeps compiled programs, not buffers. Keeping weights on the device between
calls is the next step for speed, and f32 (which Metal needs) is not wired in
here yet.
