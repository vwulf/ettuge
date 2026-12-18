# The proofs behind torchproof, in mathematical notation — LaTeX source

A companion to the [torchproof paper](../torchproof-paper). It states the Lean theorems the torchproof paper relies on in ordinary mathematical notation, with each proof in prose and a link to the Lean declaration that proves it:

- **The proved block** ([`src/main/lean/proofformer`](../../lean/proofformer)): vectors as a lawful applicative whose counit is the sum, the generic dot and matrix products as linear algebra, permutation equivariance of attention and the block, and `BlockT.run_dense` (the tensor block on the reference backend is the applicative block).
- **The libtorch model** ([`src/main/lean/aten-model`](../../lean/aten-model)): row-major indexing as a bijection, tabulation and extensionality, broadcasting, reshape and permute, reductions, and the `as_strided` decomposition of `narrow`.

- Published PDF: [`src/main/md/pl/torchproof-proofs.pdf`](../../md/pl/torchproof-proofs.pdf), served at <https://vwulf.github.io/ettuge/FP/torchproof-proofs.pdf>

## Build

```sh
pdflatex torchproof-proofs.tex && pdflatex torchproof-proofs.tex
cp torchproof-proofs.pdf ../../md/pl/torchproof-proofs.pdf
```

The source links are pinned to one commit in the `\gh` macro; after the Lean changes, repin and recheck the line numbers.
