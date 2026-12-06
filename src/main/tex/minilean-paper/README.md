# No Magic, Top Down — LaTeX source

The paper version of the MiniLean articles: the sum formula, from its calculation down to MiniLean's kernel rules, with every formula linked to the line of Lean it comes from.

- Published PDF: [`src/main/md/pl/minilean-paper.pdf`](../../md/pl/minilean-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/minilean-paper.pdf>
- Articles it condenses: [No Magic](../../md/pl/lean-no-magic.md), [MiniLean](../../md/pl/minilean.md)

## Build

```sh
pdflatex minilean-paper.tex && pdflatex minilean-paper.tex   # twice, for the cross-references
cp minilean-paper.pdf ../../md/pl/minilean-paper.pdf
```

Needs a TeX Live with `mathpartir`, `stmaryrd`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links are pinned to one commit (the `\gh` macro). After MiniLean's source changes, update the commit and check the line numbers in `\src{File}{line}`. The literate links (`\lean{Page}{Anchor}{text}`) use Verso's anchors, where every `.` and `?` in a qualified name becomes `___`.
