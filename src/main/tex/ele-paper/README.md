# Ele: Extensible Lean Effects — LaTeX source

The paper version of the Ele effect system: every definition and law of the Lean development [`src/main/lean/ele`](../../lean/ele), written as mathematics, each linked to its line of Lean.

- Published PDF: [`src/main/md/pl/ele-paper.pdf`](../../md/pl/ele-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/ele-paper.pdf>
- Hub entry: [Effects, Provably: Ele](../../md/pl/ele-effects.md)
- Companion papers: [EleAi](../eleai-paper) (models, tools, MCP, speech) and [EleTts](../eletts-paper) (the podcast tool), split out of this paper in December 2026

## Build

```sh
pdflatex ele-paper.tex && pdflatex ele-paper.tex   # twice, for the cross-references
cp ele-paper.pdf ../../md/pl/ele-paper.pdf
```

Needs a TeX Live with `mathpartir`, `stmaryrd`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\ele{Module}{line}`, `\med{Module}{line}`, `\cfile{line}`) are pinned to one commit, in the `\gh` macro. The sections on storage and batching (`\elv`), exact search (`\eln`, and `\eld` for the searches on the disk) and containers (`\els`) are pinned to later commits, each in its own macro. After the Lean changes, update the commit and check the line numbers. Ele has no literate (Verso) pages yet, so there are no `\lean` links.
