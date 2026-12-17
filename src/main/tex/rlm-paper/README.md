# λ-RLM in Lean — LaTeX source

The paper on [`EleRlm`](../../lean/ele/EleRlm), ele-λ, the port of kyo-lambda-rlm to Lean on Ele: the planner's laws (SPLIT, the recursion tree, termination, the leaf bound of the λ-RLM paper's Theorem 1) with each proof read from its Lean declaration and linked to its line, then the executor and the tests that carry over what the Scala reproduction learned from real models.

- Published PDF: [`src/main/md/pl/rlm-paper.pdf`](../../md/pl/rlm-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/rlm-paper.pdf>
- Hub entry: [The Lean Stack](../../md/essays/lean-stack.md)

## Build

```sh
pdflatex rlm-paper.tex && pdflatex rlm-paper.tex   # twice, for the cross-references
cp rlm-paper.pdf ../../md/pl/rlm-paper.pdf
```

Needs a TeX Live with `enumitem`, `stmaryrd`, `cleveref` and `hyperref`. CI does not build the PDF; rebuild and copy it after editing the source.

## Links

The source links (`\rlm{Module}{line}`, `\eai{Module}{line}`, `\ele{Module}{line}`) are pinned to one commit, in the `\gh` macro. After the Lean changes, update the commit and check the line numbers.
