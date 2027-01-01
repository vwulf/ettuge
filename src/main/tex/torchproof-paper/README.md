# torchproof: libtorch from Lean, checked against proofs — LaTeX source

The paper on [`src/main/lean/torchproof`](../../lean/torchproof) (the libtorch binding and its op generator) and [`src/main/lean/proofformer-torch`](../../lean/proofformer-torch) (the ProofFormer backend on libtorch), how they are tied to the proved ProofFormer block, and [`src/main/lean/aten-model`](../../lean/aten-model) (a Lean model of libtorch's Core ATen operations and decompositions, checked against libtorch). A section covers the same for Apple's MLX: [`mlxproof`](../../lean/mlxproof) and [`proofformer-mlx`](../../lean/proofformer-mlx).

- Published PDF: [`src/main/md/pl/torchproof-paper.pdf`](../../md/pl/torchproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/torchproof-paper.pdf>
- Companions: [ProofFormer](../proofformer-paper), and [the proofs in mathematical notation](../torchproof-proofs)

## Build

```sh
pdflatex torchproof-paper.tex && pdflatex torchproof-paper.tex
cp torchproof-paper.pdf ../../md/pl/torchproof-paper.pdf
```

Needs TeX Live with `tikz`, `enumitem`, `cleveref` and `hyperref`. The source links are pinned to one commit in the `\gh` macro, and those of the MLX section in `\ghm`.
