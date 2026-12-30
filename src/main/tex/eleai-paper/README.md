# EleAi: Language Models, Tools, MCP and Speech as Effects in Lean — LaTeX source

The companion paper on EleAi, the agent library built on Ele: models, tools, MCP and speech as effects, each definition linked to its line of Lean in [`src/main/lean/ele/EleAi`](../../lean/ele/EleAi).

- Published PDF: [`src/main/md/pl/eleai-paper.pdf`](../../md/pl/eleai-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/eleai-paper.pdf>
- Hub entry: [Effects, Provably: Ele](../../md/pl/ele-effects.md)

## Build

```sh
pdflatex eleai-paper.tex && pdflatex eleai-paper.tex   # twice, for the cross-references
cp eleai-paper.pdf ../../md/pl/eleai-paper.pdf
```

Needs a TeX Live with `mathpartir`, `stmaryrd`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\ele`, `\tts`, `\eai`) are pinned to one commit, in the `\gh` macro, as in the [Ele paper](../ele-paper). Those of the lookup section (`\look`) are pinned to a later one, in `\ghk`. After the Lean changes, update the commit and check the line numbers.
