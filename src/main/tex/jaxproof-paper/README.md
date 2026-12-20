# jaxproof: a transformer block traced to StableHLO and run on XLA from Lean — LaTeX source

The paper on [`src/main/lean/jaxproof`](../../lean/jaxproof): a shape-typed fragment of StableHLO with a meaning over any scalar type, a tensor backend that traces ProofFormer's block into it, the proof that the traced program means the proved block, the printer, and the PJRT shim that runs the printed program on XLA's CPU client with no Python.

- Published PDF: [`src/main/md/pl/jaxproof-paper.pdf`](../../md/pl/jaxproof-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/jaxproof-paper.pdf>
- Companions: [torchproof](../torchproof-paper), [tileproof](../tileproof-paper), [ProofFormer](../proofformer-paper)

## Build

```sh
pdflatex jaxproof-paper.tex && pdflatex jaxproof-paper.tex
cp jaxproof-paper.pdf ../../md/pl/jaxproof-paper.pdf
```

Needs TeX Live with `listings`, `enumitem`, `cleveref` and `hyperref`. The source links are pinned to one commit in the `\gh` macro.
