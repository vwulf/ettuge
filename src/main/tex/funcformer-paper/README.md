# Funcformer in Lean — LaTeX source

A self-study companion to Laakkonen's *Generalized Transformers from Applicative Functors*, reverse-engineered from the Lean port [`src/main/lean/funcformer`](../../lean/funcformer): every definition and theorem written as mathematics, each proof read from its Lean declaration and linked to its line, with exercises.

- Published PDF: [`src/main/md/pl/funcformer-paper.pdf`](../../md/pl/funcformer-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/funcformer-paper.pdf>
- Hub entry: [Algebra and Categories](../../md/pl/buckets/algebra-categories.md)

## Build

```sh
pdflatex funcformer-paper.tex && pdflatex funcformer-paper.tex   # twice, for the cross-references
cp funcformer-paper.pdf ../../md/pl/funcformer-paper.pdf
```

Needs a TeX Live with `enumitem`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\src{Module}{line}`) are pinned to one commit, in the `\gh` macro. After the Lean changes, update the commit and check the line numbers.
