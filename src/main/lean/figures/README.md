# figures: the charts of the other packages, drawn in Lean

```bash
lake exe figures            # draw every chart from data/ into its package, as SVG
lake exe figures check      # are the files there what the data gives? CI runs this
lake exe figures png DIR    # the same charts as PNG
```

| Chart | Code | Data |
|---|---|---|
| [`servesim/figures/split-or-chunks.svg`](../servesim/figures/split-or-chunks.svg) | `Figures/SplitOrChunks.lean` | `servesim sweep csv=FILE` |
| [`lmproof-kv/figures/chunked-prefill.svg`](../lmproof-kv/figures/chunked-prefill.svg) | `Figures/ChunkedPrefill.lean` | `lmproof-kv-serve times=FILE` |

[LeanPlot](https://github.com/alok/LeanPlot) (Apache 2.0) does the drawing: axes, layout, fonts
and both file formats, all in Lean. It is the only dependency, pinned to a commit in
`lakefile.lean`, and this package exists so that no other needs it.

For a new chart: a file in `Figures/` with a function from data to a `Figure`, a line in
`charts` in `Main.lean`, and its data in `data/`. Things to know:

- A grid of cells is made of polygons, because a heatmap leaves no gaps between cells.
- Points in one `scatterPts` call are all filled first and outlined after, so outlines cut into
  neighbours. Where points overlap, make one call for each.
- Text is written as outlines of letters: it looks the same everywhere, but it cannot be
  selected, and a chart with much text is large (split-or-chunks is about 0.6 MB, 0.1 MB zipped).
