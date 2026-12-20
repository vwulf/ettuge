# EleTts: Voicing Podcast Scripts on an Effect System — LaTeX source

The companion paper on EleTts, the podcast voicing tool built on Ele and EleAi's speech effect: its proved plan of requests and audio assembly, lanes, cache and quotas, each linked to its line of Lean in [`src/main/lean/ele/EleTts`](../../lean/ele/EleTts).

- Published PDF: [`src/main/md/pl/eletts-paper.pdf`](../../md/pl/eletts-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/eletts-paper.pdf>
- Hub entry: [Effects, Provably: Ele](../../md/pl/ele-effects.md)

## Build

```sh
pdflatex eletts-paper.tex && pdflatex eletts-paper.tex   # twice, for the cross-references
cp eletts-paper.pdf ../../md/pl/eletts-paper.pdf
```

Needs a TeX Live with `mathpartir`, `stmaryrd`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\ele`, `\tts`, `\eai`) are pinned to one commit, in the `\gh` macro, as in the [Ele paper](../ele-paper). After the Lean changes, update the commit and check the line numbers.
