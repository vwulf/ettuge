# The models of lmproof, in mathematical notation — LaTeX source

What the [lmproof](../../lean/lmproof) Lean code computes, written out in ordinary mathematical notation, with a section for each model it covers and a link from every definition to its Lean declaration:

- **The A1 decoder** (`Model.lean`, `Kernels.lean`, `Train.lean`): configuration and named parameters, RMSNorm, RoPE, causal grouped-query attention, SwiGLU, the loss; the hand-written vector–Jacobian products; data, schedule, AdamW and exact resume; the gradient checks and the 158k-parameter training run.
- **SmolLM2-135M** (`Hf.lean`): reading a Hugging Face Llama config, the parameter count, the float64 reference, logits against PyTorch.
- **KV cache and sampling** (`Decode.lean`): one step, why it equals recomputation, temperature / top-k / top-p.
- **LoRA** (`Lora.lean`): the adapted projection, initialisation, adapter gradients, merge, PEFT's format, checks against PEFT and a small fine-tune.
- **Lowering to three frameworks** (`Ops.lean`): one interface, instances for libtorch, XLA and tileproof kernels, checked against the Lean kernels.
- **Roadmap 6, eleven architectures** (`Moe.lean` … `Evoformer.lean`): MoE, MLA, BERT, ViT, CLIP, Mamba, Gated DeltaNet, DiT with flow matching, FNO, VN-EGNN and an Evoformer block. A section each: the model, the property proved over an algebraic structure (absorption, equivariance, the parallel scans, the sampler's exactness, discretisation invariance, residue-order independence), the checks against a public checkpoint, and the lowering. A summary table gives every checkpoint and error.
- **Lowering to three frameworks** (`Ops.lean`, `lmproof-torch`, `lmproof-jax`, `lmproof-tile`, tileproof's `Decoder.lean`): the `Ops` interface, libtorch, a StableHLO tracer with traced gradients on XLA, six tile kernels, and one table of checks. Its links are pinned to 33070a8.

The Float model code is tested, not proved; the architectures' properties are proved over rings, fields or ℕ and tested on Float. What the models share, and what is proved, is in the companion, [The Shared Core of lmproof](../lmproof-core).

- Published PDF: [`src/main/md/pl/lmproof-paper.pdf`](../../md/pl/lmproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf>

## Build

```sh
pdflatex lmproof-paper.tex && pdflatex lmproof-paper.tex
cp lmproof-paper.pdf ../../md/pl/lmproof-paper.pdf
```

The source links are pinned in three macros: `\gh` (the A1 family, `02b2333`), `\ghl` (the lowering, `33070a8`) and `\gha` (the architectures, `0325024`). After the Lean changes, repin and recheck the line numbers.
