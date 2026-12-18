# The proofs behind torchproof, in mathematical notation — LaTeX source

A companion to the [torchproof paper](../torchproof-paper). It states the Lean theorems the torchproof paper relies on in ordinary mathematical notation, with each proof in prose and a link to the Lean declaration that proves it:

- **The proved block** ([`src/main/lean/proofformer`](../../lean/proofformer)): vectors as a lawful applicative whose counit is the sum, the generic dot and matrix products as linear algebra, permutation equivariance of attention and the block, and `BlockT.run_dense` (the tensor block on the reference backend is the applicative block).
- **The libtorch model** ([`src/main/lean/aten-model`](../../lean/aten-model)): row-major indexing as a bijection, tabulation and extensionality, broadcasting, reshape and permute, reductions, the `as_strided` decomposition of `narrow`, and the unit tensors behind the backward-kernel reference.
- **The linear-algebra laws** ([`src/main/lean/aten-model-proofs`](../../lean/aten-model-proofs), Mathlib): LU loops as folds, the elimination invariant, `P·L·U = A`, `detMat = det`, forward and back substitution, `getrs` solving `A·X = B`, `inv` as the two-sided inverse (none exactly when `det A = 0`), and the model's own `Rat` instance.
- **Index of theorems**: every theorem in those files (156), linked, with the ones stated in the text in bold.

Out of scope by choice: ProofFormer's Chebyshev, tree, distribution and lowering proofs, which the torchproof chain doesn't use.

- Published PDF: [`src/main/md/pl/torchproof-proofs.pdf`](../../md/pl/torchproof-proofs.pdf), served at <https://vwulf.github.io/ettuge/FP/torchproof-proofs.pdf>

## Build

```sh
pdflatex torchproof-proofs.tex && pdflatex torchproof-proofs.tex
cp torchproof-proofs.pdf ../../md/pl/torchproof-proofs.pdf
```

The source links are pinned to one commit in the `\gh` macro; after the Lean changes, repin and recheck the line numbers.
