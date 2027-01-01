# lmproof-tile: lmproof's models as tileproof kernels

lmproof's language models (the A1 decoder, SmolLM2-135M, LoRA, the A3 mixture of experts, A4 DeepSeek-V3 MLA, A5 BERT, A6 ViT, A7 CLIP, A8 Mamba, A9 Gated DeltaNet, A10 SD3's diffusion transformer, A11 the Fourier neural operator, A12 owkin's VN-EGNN, A13 an Evoformer block) run as launches
of [tileproof](../tileproof)'s kernels, the tile language that prints to
Triton, TTIR and Metal, and checked against [lmproof](../lmproof)'s own kernels.

- `../tileproof/TileProof/Decoder.lean`: the kernels the decoder needs beyond
  `Kernels.linear`: `rmsnorm`, `rope`, `causalAttention` (one head, online
  softmax, a `0`/`-∞` mask matrix), `swiglu`, `addMat`, `scaleMat`. They are in
  tileproof's farm, so `tileproof-check` runs each over 500 random shapes
  against a plain-Lean reference, prints it as Triton, TTIR and Metal, and CI
  replays the cases under Triton's CPU interpreter and on the TTIR Triton
  compiles.
- `LMProofTile/Ops.lean`: `ops : LMProof.Lower.Ops (Except String) FloatArray`.
  Every operation that computes is a kernel launch in tileproof's Lean
  interpreter; what only moves data stays on the host (the embedding gather,
  splitting and merging heads, RoPE tables by position, the causal mask), and
  so does the loss (the IR has no `log`).
- `Main.lean`: `lmproof-tile-check`.

tileproof and lmproof both compile ProofFormer's core from `../proofformer`,
and Lake refuses two providers of one module, so this package requires lmproof
and compiles the tileproof modules it needs (IR, interpreter, DSL, launches,
kernels) from `../tileproof` directly.

Results on the cloud container (one process, CPU, f64):

| Check | Result |
| --- | --- |
| A1 on 12 random models (MHA, GQA, MQA, tied): logits, loss | 1.8e-15, 5.4e-16 relative |
| LoRA (q,v and all seven projections, tied and untied): logits | 7.9e-16 relative |
| MoE (A3), 4 small Mixtrals, per-expert launches: logits, router logits vs `Moe.logits` | 2.6e-15, 1.2e-15 relative |
| MLA (A4), 6 random DeepSeek-style models vs `Mla.logits`; tiny DeepSeek-V3.1 vs PyTorch float64 | 1.5e-15; router 1.3e-15, logits 5.7e-16, 2 greedy tokens the same (2.6 min) |
| BERT (A5), 6 random encoders vs `Bert.mlmLogits`; BERT-Tiny vs PyTorch float64 | 3.8e-15; logits 1.8e-15, log-sum-exp 3.9e-14, top 5 at [MASK] the same (11 s) |
| ViT (A6), 6 random models vs `Vit.logits`; ViT-Tiny vs PyTorch float64 | 8.4e-16; logits 3.9e-15, top 5 the same (18 min; local only, `LMPROOF_TILE_VITTINY=1`) |
| CLIP (A7), both towers of 6 random models vs `Clip`'s; TinyCLIP vs PyTorch float64 | 6.2e-16, 5.9e-16; image 7.7e-16, text 1.3e-15, logits 1.1e-15, loss 7.6e-13, captions right (about 40 min; local only, `LMPROOF_TILE_TINYCLIP=1`) |
| Mamba (A8), 6 random models vs `Mamba.logits`; Mamba-130M vs PyTorch float64 | 1.0e-15; 5.0e-15 (about 2 min; `TileProof.Ssm`: a chunked scan, softplus by an `artanh` series) |
| Gated DeltaNet (A9), 6 random Qwen3.5-style models vs `Qwen35.logits`; Qwen3.5-0.8B-Base's first 4 layers vs PyTorch float64 | 1.7e-14; 2.2e-15 (about 5 min; `TileProof.Delta`: the rule chunked, one head per program) |
| SD3's transformer (A10), a random 3-layer model and tiny-sd3-pipe vs diffusers float64: velocity, 4 guided Euler steps, loss | 8.5e-16, 7.8e-15, 5.8e-16; 4.4e-16, 4.0e-16, 6.4e-16 (2.3 s; `TileProof.Dit`: `modulate`, `geluTanh`) |
| FNO (A11), a small random one and The Well's FNO-turbulent_radiative_layer_2D vs neuraloperator float64 | 1.3e-15; 2.0e-15 (the DFT's matrices as `Examples.matmul`, one product per mode; The Well's takes 15 min, so CI runs only the random one) |
| owkin's VN-EGNN (A12), on a made-up 32-residue protein vs owkin's code float64 | 2.0e-14 binding-site logits, 2.7e-14 virtual-node positions, 9.5e-14 features, 8.7e-14 confidence (`Egnn.graphNorm`, `rowNorm`, `coors`, the means as `Examples.matmul`; 14 s) |
| ESMFold's first trunk block (A13, the Evoformer), 10 residues vs transformers float64 | residue state 1.1e-15, pair state 2.3e-15 (`Decoder.causalAttention` with the pair bias as its mask, `Examples.matmul` per channel, `Evoformer.mulMat`; 11 s) |
| SmolLM2-135M, 5 tokens: logits vs lmproof | 1.8e-14 relative; lmproof 3.4 s, interpreter 72 s |
| the six decoder kernels, 500 shapes each, interpreter vs reference | `rmsnorm`, `rope`, `swiglu`, `addMat`, `scaleMat` bit for bit; `causalAttention` 3.3e-16 |
| the same under Triton 3.9's CPU interpreter | at most 6.7e-16 |

Not here: gradients (the kernels are forward only; backward kernels would be
new tile programs) and a whole model on a GPU. The kernels themselves, compiled,
agree with the interpreter on an NVIDIA A100
([tileproof](../tileproof#results-on-an-a100)). The Metal printed from them is not
yet run on a Mac.
