# Paxos Told to Small Language Models — LaTeX source

The paper on [`paxos-models`](../../lean/paxos-models): twelve small language models that are told Paxos, a guard behind which they never choose two values, the proof of that, and what the models do by themselves. Its numbers are those of the package's README.

- Published PDF: [`src/main/md/pl/paxos-paper.pdf`](../../md/pl/paxos-paper.pdf), served at <https://vwulf.github.io/ettuge/FP/paxos-paper.pdf>
- Site page: [paxos-models](../../md/pl/paxos-models.md)

## Build

```sh
pdflatex paxos-paper.tex && pdflatex paxos-paper.tex   # twice, for the cross-references
cp paxos-paper.pdf ../../md/pl/paxos-paper.pdf
```

## Links

`\ghroot` pins the Lean links to one commit. After the Lean changes, repin and recheck the line numbers.
