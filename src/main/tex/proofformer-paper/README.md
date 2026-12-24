# ProofFormer: Funcformer in Lean — LaTeX source

A self-study companion to Laakkonen's *Generalized Transformers from Applicative Functors*, reverse-engineered from the Lean port [`src/main/lean/proofformer`](../../lean/proofformer): every definition and theorem written as mathematics, each proof read from its Lean declaration and linked to its line, with exercises. The package was called `funcformer` until December 2026.

- Published PDF: [`src/main/md/pl/proofformer-paper.pdf`](../../md/pl/proofformer-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/proofformer-paper.pdf> (the old address, `FP/funcformer-paper.pdf`, serves the same file)
- Companions: [torchproof](../torchproof-paper), [jaxproof](../jaxproof-paper), [tileproof](../tileproof-paper), [lmproof](../lmproof-paper)
- Hub entry: [Algebra and Categories](../../md/pl/buckets/algebra-categories.md)

## Build

```sh
pdflatex proofformer-paper.tex && pdflatex proofformer-paper.tex   # twice, for the cross-references
cp proofformer-paper.pdf ../../md/pl/proofformer-paper.pdf
```

Needs a TeX Live with `enumitem`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\src{Module}{line}`) are pinned to one commit, in the `\gh` macro. After the Lean changes, update the commit and check the line numbers.
