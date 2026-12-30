# Look It Up, or Say That Nothing Fits — LaTeX source

The paper on [`lmproof-search`](../../lean/lmproof-search): retrieval for small language models in Lean, with an exact search and citations that carry their proof (both in [`ele`](../../lean/ele): `Ele.Nearest`, `Ele.Vectors`, `Ele.Keywords`, `EleAi.Lookup`), and what SmolLM2 showed about when it helps. Its numbers are those of the READMEs of `lmproof-search` and [`retrieval-test`](../../python/retrieval-test).

- Published PDF: [`src/main/md/pl/lookup-paper.pdf`](../../md/pl/lookup-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/lookup-paper.pdf>
- Site page: [Look It Up, or Say Nothing Fits](../../md/pl/lookup-with-a-source.md)

## Build

```sh
pdflatex lookup-paper.tex && pdflatex lookup-paper.tex   # twice, for the cross-references
cp lookup-paper.pdf ../../md/pl/lookup-paper.pdf
```

## Links

`\ghroot` pins the Lean links to commit `1ec5cab`, and `\ghmillion` the section on a million passages to a later one. After the Lean changes, repin and recheck the line numbers. The numbered results are listed in [`EleLedger.lean`](../../lean/ele/EleLedger.lean), so renumbering them means changing them there.
