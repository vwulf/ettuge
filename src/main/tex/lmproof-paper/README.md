# The models of lmproof, in mathematical notation — LaTeX source

What the [lmproof](../../lean/lmproof) Lean code computes, written out in ordinary mathematical notation, with a section for each model it covers and a link from every definition to its Lean declaration:

- **The A1 decoder** (`Model.lean`, `Kernels.lean`, `Train.lean`): configuration and named parameters, RMSNorm, RoPE, causal grouped-query attention, SwiGLU, the loss; the hand-written vector–Jacobian products; data, schedule, AdamW and exact resume; the gradient checks and the 158k-parameter training run.
- **SmolLM2-135M** (`Hf.lean`): reading a Hugging Face Llama config, the parameter count, the float64 reference, logits against PyTorch.
- **KV cache and sampling** (`Decode.lean`): one step, why it equals recomputation, temperature / top-k / top-p.
- **LastKV** (`LastKV.lean`, `LastKVExact.lean`): one layer's cache for finished chunks, the proof that decoding with it is its forward pass, and its size.
- **LoRA** (`Lora.lean`): the adapted projection, initialisation, adapter gradients, merge, PEFT's format, checks against PEFT and a small fine-tune.
- **Evals** (`Eval.lean`): multiple-choice scoring as lm-evaluation-harness does it (acc and acc_norm), the proofs that the pick and the accuracy count are right, the shared KV cache, bits per byte, and the ARC-Easy check against PyTorch.
- **Roadmap 6, eleven architectures** (`Moe.lean` … `Evoformer.lean`): MoE, MLA, BERT, ViT, CLIP, Mamba, Gated DeltaNet, DiT with flow matching, FNO, VN-EGNN and an Evoformer block. A section each: the model, the property proved over an algebraic structure (absorption, equivariance, the parallel scans, the sampler's exactness, discretisation invariance, residue-order independence), the checks against a public checkpoint, and the lowering. A summary table gives every checkpoint and error.
- **Lowering to three frameworks** (`Ops.lean`, `lmproof-torch`, `lmproof-jax`, `lmproof-tile`, tileproof's `Decoder.lean`): the `Ops` interface, libtorch, a StableHLO tracer with traced gradients on XLA, six tile kernels, and one table of checks. Its links are pinned to 33070a8.
- **4-bit mixtures on Apple's GPU** (`Quant.lean`, `lmproof-experts`, `lmproof-mlx`): MLX's weight format and what is proved about it, Mixtral and OLMoE on MLX from Lean, accuracy and speed.
- **TAMEV-Micro** (`Tamev.lean`): a 22.8M-parameter decision model (MiniLM encoder and a pointer head) that picks one of a list of options; the proof that the choice does not depend on the options' order, and the checks against a float64 rebuild.

The Float model code is tested, not proved (except what the evals make of their scores); the architectures' properties are proved over rings, fields or ℕ and tested on Float. What the models share, and what is proved, is in the companion, [The Shared Core of lmproof](../lmproof-core). Serving is in [another](../lmproof-kv-paper).

- Published PDF: [`src/main/md/pl/lmproof-paper.pdf`](../../md/pl/lmproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf>

## Build

```sh
pdflatex lmproof-paper.tex && pdflatex lmproof-paper.tex
cp lmproof-paper.pdf ../../md/pl/lmproof-paper.pdf
```

The source links are pinned in macros: `\gh` (the A1 family, `02b2333`), `\ghl` (the lowering, `33070a8`), `\gha` (the architectures, `0325024`), `\ght` (TAMEV-Micro, `9389338`) and `\ghe` (the evals, `263bd76`), `\ghk`, `\ghc` and `\ghd` (the later proofs) and `\ghv` (LastKV and MLA's compressed cache, `5397494`) and `\ghm` (the part on MLX, `4b3f381`). After the Lean changes, repin and recheck the line numbers.
