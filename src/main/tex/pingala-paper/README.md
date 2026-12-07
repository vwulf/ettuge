# Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*, with Machine-Checked Proofs — LaTeX source

The paper version of the Read the Verse entries: every theorem and proof of the Lean development [`src/main/lean/pingala`](../../lean/pingala), written as mathematics, each linked to its Lean declaration.

- Published PDF: [`src/main/md/pl/pingala-paper.pdf`](../../md/pl/pingala-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/pingala-paper.pdf>
- Articles it condenses: [Piṅgala](../../md/pl/pingala-read-the-verse.md), [Virahāṅka](../../md/pl/virahanka-matra-meru.md)

## Build

```sh
pdflatex pingala-paper.tex && pdflatex pingala-paper.tex   # twice, for the cross-references
cp pingala-paper.pdf ../../md/pl/pingala-paper.pdf
```

Needs a TeX Live with `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links are pinned to one commit (the `\gh` macro). After the Lean changes, update the commit and check the line numbers in `\src{Module}{line}`. The literate links (`\lean{Module}{name}{text}`) use Verso's anchors, where every `.` in a qualified name becomes `___`.
