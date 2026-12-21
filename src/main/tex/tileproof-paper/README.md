# tileproof: a tile language in Lean, printed as Triton and Metal — LaTeX source

The paper on [`src/main/lean/tileproof`](../../lean/tileproof) (the tile IR, its interpreter, the Triton, TTIR and Metal emitters, the Lean driver for Triton's compiler, `tile_kernel`, the kernels and the example farm) and [`src/main/lean/tileproof-proofs`](../../lean/tileproof-proofs) (the online softmax, proved over ℝ with Mathlib). The proofs were reverse-engineered from the code: what each kernel relies on, stated and proved.

- Published PDF: [`src/main/md/pl/tileproof-paper.pdf`](../../md/pl/tileproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/tileproof-paper.pdf>
- Write-up: [GPU Kernels with tileproof](../../md/pl/tileproof-use-examples.md)
- Companions: [torchproof](../torchproof-paper), [ProofFormer](../proofformer-paper), [jaxproof](../jaxproof-paper)

## Build

```sh
pdflatex tileproof-paper.tex && pdflatex tileproof-paper.tex
cp tileproof-paper.pdf ../../md/pl/tileproof-paper.pdf
```

Needs TeX Live with `listings`, `enumitem`, `cleveref` and `hyperref`. The source links are pinned to one commit in the `\gh` macro; §12 (whole kernels over exact arithmetic) uses `\ghx`, pinned to the commit that added those proofs.
