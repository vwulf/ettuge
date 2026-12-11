# Read the Verse, Almost: A Surreal Take on Bhāskara's 0/0 — LaTeX source

The paper version of the Read the Verse entry: every theorem and proof of the Lean development [`src/main/lean/bhaskara`](../../lean/bhaskara), written as mathematics, each linked to its Lean declaration.

- Published PDF: [`src/main/md/pl/bhaskara-paper.pdf`](../../md/pl/bhaskara-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/bhaskara-paper.pdf>
- Article it condenses: [Bhāskara](../../md/pl/bhaskara-read-the-verse.md)

## Build

```sh
pdflatex bhaskara-paper.tex && pdflatex bhaskara-paper.tex   # twice, for the cross-references
cp bhaskara-paper.pdf ../../md/pl/bhaskara-paper.pdf
```

Needs a TeX Live with `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links are pinned to one commit (the `\gh` macro, now `2fb1d4d`). After the Lean changes, update the commit and check the line numbers in `\src{Module}{line}`. The literate links (`\lean{Module}{name}{text}`) use Verso's anchors, where every `.` in a qualified name becomes `___`; declarations whose names contain `ε` are linked by `\src` only.

## arXiv submission

The paper is self-contained: one `.tex` file, an inline `thebibliography` (so no `.bib` or `.bbl`), and no figures. To upload, tar or zip `bhaskara-paper.tex` on its own. arXiv's TeX Live builds it with pdflatex in three passes, and the result is identical to the committed PDF. Don't upload the PDF: arXiv rejects PDFs built from TeX.
