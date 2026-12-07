# Read the Verse: Mādhava's Series for π, by Mādhava's Route — LaTeX source

The paper version of the Read the Verse entry: every theorem and proof of the Lean development [`src/main/lean/madhava`](../../lean/madhava), written as mathematics, each linked to its Lean declaration.

- Published PDF: [`src/main/md/pl/madhava-paper.pdf`](../../md/pl/madhava-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/madhava-paper.pdf>
- Articles it condenses: [Mādhava](../../md/pl/madhava-read-the-verse.md)

## Build

```sh
pdflatex madhava-paper.tex && pdflatex madhava-paper.tex   # twice, for the cross-references
cp madhava-paper.pdf ../../md/pl/madhava-paper.pdf
```

Needs a TeX Live with `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links are pinned to one commit (the `\gh` macro). After the Lean changes, update the commit and check the line numbers in `\src{Module}{line}`. The literate links (`\lean{Module}{name}{text}`) use Verso's anchors, where every `.` in a qualified name becomes `___`.
