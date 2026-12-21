# The proofs behind tileproof, in mathematical notation — LaTeX source

A companion to the [tileproof paper](../tileproof-paper). It states the Lean theorems of tileproof in ordinary mathematical notation, with each proof in prose and a link to the Lean declaration that proves it:

- **Memory, for every shape** (`Bounds.lean`, `Semantics.lean`): masked accesses in bounds, distinct lanes distinct entries, grids and loops cover each index once, what loads and stores do.
- **The linear kernels** (`Exact.lean`, `KernelsExact.lean`, `AgainstHlo.lean`): sums, tile representations, the accumulation loop, blocked = flat, the tiled grid, `linear`/`linearBiasRelu`/`linearBiasRes` over exact arithmetic and against jaxproof's `Hlo`.
- **Fused attention** (`SoftmaxExact.lean`, `SoftmaxModel.lean`, `AttentionExact.lean`, `AttentionHlo.lean`): `ExactSoftmax` and its 𝔽₄ model, the kernel's loop as a recurrence, the recurrence is softmax, against jaxproof.
- **The whole block** (`BlockExact.lean`): the six launches through `runProgram` compute jaxproof's trace and ProofFormer's `Block.run`.
- **Online softmax over ℝ** (`tileproof-proofs`, Mathlib).
- **Index of theorems**: every theorem in those files (148), linked, with the ones stated in the text in bold.

- Published PDF: [`src/main/md/pl/tileproof-proofs.pdf`](../../md/pl/tileproof-proofs.pdf), served at <https://vwulf.github.io/ettuge/FP/tileproof-proofs.pdf>

## Build

```sh
pdflatex tileproof-proofs.tex && pdflatex tileproof-proofs.tex
cp tileproof-proofs.pdf ../../md/pl/tileproof-proofs.pdf
```

The source links are pinned to one commit in the `\gh` macro; after the Lean changes, repin and recheck the line numbers. The index was generated from the Lean files' `theorem` lines at that commit.
