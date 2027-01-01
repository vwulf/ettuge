# Lookup: an Answer with Its Source, or None

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [Look It Up, or Say That Nothing Fits](lookup-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/lookup-paper)). The code is in [`ele/EleAi/Lookup.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean), [`lmproof-search`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-search).

A small model knows few facts, but it can read. The lookup searches a store of documents, hands the model a passage, and answers with a citation or says that nothing fits. The search is [Ele](ele-effects)'s, the lookup is part of [EleAi](eleai), and the encoders that turn text into vectors and rank passages are in `lmproof-search`.

## What is proved {#proved}

- The search returns the true best passages by its score.
- A citation cannot be built without proofs that its passage was found, that it scored high enough, and that the quote stands in it letter for letter.

## What is tested {#tested}

- The right passage raises the share of Wikipedia questions answered from 5 to 12% up to 51 to 77%, and most for the largest model, SmolLM2 with 1.7 billion parameters.
- With two small encoders as judges, the program declines 87 to 93% of the questions whose passage was taken out of the store. It also declines most questions put in other words than their passage.
- Among 972,535 passages instead of a few thousand, the answers right fall by at most 4 points, but it says less often that nothing fits.

## Related pages {#related}

- [Look It Up, or Say Nothing Fits](lookup-with-a-source): the article, with every measurement.
- [Small Models in Lean](../Essays/small-models): the thread it belongs to.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
