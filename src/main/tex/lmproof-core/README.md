# The shared core of lmproof, in mathematical notation — LaTeX source

A companion to [The Models of lmproof](../lmproof-paper). It covers what the models share:

- **Tokenizers (proved)** (`BpeCore.lean`, `Bpe.lean`, `HfTokenizer.lean`): one merge keeps the bytes, lowest-rank-first BPE keeps the bytes for any rank function and table, cutting into pieces loses nothing, and the round trip `decode (encode x) = x` of both tokenizers, with each proof in prose.
- **The kernels as floating-point programs** (`Kernels.lean`): each kernel's exact order of operations, row locality, and why the KV cache equals recomputation bit for bit.
- **The tape** (ProofFormer's `Autodiff.lean`): record and backward.
- **Names and checkpoints** (`Model.lean`, `Safetensors.lean`, `Train.lean`): Hugging Face parameter names, the safetensors format, training checkpoints.
- **What the architectures share** (`HfJson.lean`, `Safetensors.lean`, `BackendCheck.lean`, the `*Lower.lean` files): configuration readers, checkpoints checked against specs, seeded random models, the lowering interface and its bit-for-bit reference instance, and the lemmas the eleven proofs share, with a table of their axioms.
- **Index of theorems**: every theorem in lmproof (114), linked.

- Published PDF: [`src/main/md/pl/lmproof-core.pdf`](../../md/pl/lmproof-core.pdf), served at <https://vwulf.github.io/ettuge/FP/lmproof-core.pdf>

## Build

```sh
pdflatex lmproof-core.tex && pdflatex lmproof-core.tex
cp lmproof-core.pdf ../../md/pl/lmproof-core.pdf
```

The source links are pinned in two macros: `\gh` (`02b2333`, the tokenizers, kernels, tape and checkpoints) and `\gha` (`0325024`, the architectures). After the Lean changes, repin and recheck the line numbers. The index was generated from the Lean files' `theorem` lines at those commits.
