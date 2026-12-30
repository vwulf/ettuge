# Serving a Small Language Model from Lean — LaTeX source

The paper on [`lmproof-kv`](../../lean/lmproof-kv): the KV cache on disk with swappable parts, chunked and split prompts, speculative decoding (greedy and sampled) and the paged engine, each with the theorem that it changes no token, and what SmolLM2 showed about when it helps. It also covers the simulator [`servesim`](../../lean/servesim) and leans on Ele's `Batching`, `Prefix` and `Blocks`.

- Published PDF: [`src/main/md/pl/lmproof-kv-paper.pdf`](../../md/pl/lmproof-kv-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/lmproof-kv-paper.pdf>
- Site page: [Serving a Small Model from Lean](../../md/pl/serving-from-lean.md)

## Build

```sh
pdflatex lmproof-kv-paper.tex && pdflatex lmproof-kv-paper.tex   # twice, for the cross-references
cp lmproof-kv-paper.pdf ../../md/pl/lmproof-kv-paper.pdf
```

The two figures are the SVGs drawn in Lean, converted with `rsvg-convert -f pdf`: `chunked-prefill.svg` and `split-or-chunks.svg` in [`src/main/md/pl`](../../md/pl).

## Links

`\gh` pins the Lean links to commit `5397494`, and `\ghs` those into `servesim` to `4d8499e`. After the Lean changes, repin and recheck the line numbers.
