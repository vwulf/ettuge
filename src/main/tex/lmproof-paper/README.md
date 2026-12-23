# The models of lmproof, in mathematical notation — LaTeX source

What the [lmproof](../../lean/lmproof) Lean code computes, written out in ordinary mathematical notation, with a section for each model it covers and a link from every definition to its Lean declaration:

- **The A1 decoder** (`Model.lean`, `Kernels.lean`, `Train.lean`): configuration and named parameters, RMSNorm, RoPE, causal grouped-query attention, SwiGLU, the loss; the hand-written vector–Jacobian products; data, schedule, AdamW and exact resume; the gradient checks and the 158k-parameter training run.
- **SmolLM2-135M** (`Hf.lean`): reading a Hugging Face Llama config, the parameter count, the float64 reference, logits against PyTorch.
- **KV cache and sampling** (`Decode.lean`): one step, why it equals recomputation, temperature / top-k / top-p.
- **LoRA** (`Lora.lean`): the adapted projection, initialisation, adapter gradients, merge, PEFT's format, checks against PEFT and a small fine-tune.
- **Lowering to three frameworks** (`Ops.lean`, `lmproof-torch`, `lmproof-jax`, `lmproof-tile`, tileproof's `Decoder.lean`): the `Ops` interface, libtorch, a StableHLO tracer with traced gradients on XLA, six tile kernels, and one table of checks. Its links are pinned to 33070a8.

The model code is tested, not proved. What the models share, and what is proved, is in the companion, [The Shared Core of lmproof](../lmproof-core).

- Published PDF: [`src/main/md/pl/lmproof-paper.pdf`](../../md/pl/lmproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf>

## Build

```sh
pdflatex lmproof-paper.tex && pdflatex lmproof-paper.tex
cp lmproof-paper.pdf ../../md/pl/lmproof-paper.pdf
```

The source links are pinned to one commit in the `\gh` macro; after the Lean changes, repin and recheck the line numbers.
