# ele-λ: λ-RLM in Lean

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [λ-RLM in Lean](rlm-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/rlm-paper)). The code is in [`ele/EleRlm`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleRlm).

λ-RLM answers a question about a text longer than a model's context window. It splits the text into pieces until each fits, asks the model about each piece, combines the answers, and makes one final call. ele-λ is a rewrite of it in Lean, built on [EleAi](eleai) and seeded from [kyo-lambda-rlm](https://github.com/vwulf/kyo-lambda-rlm), an earlier rewrite in Scala on Kyo.

The combinators and the planner are pure functions. The executor walks the recursion as a tree of [Ele](ele-effects) fibers.

## What is proved {#proved}

- The recursion is well-founded, so Lean checks that it terminates.
- Splitting keeps the text, and the leaves read it exactly once, in order.
- A text of length at most τ·kᵈ has at most kᵈ leaves, which is the original paper's count of calls, as an upper bound.
- Only the root's synthesis is scoped to the whole document.

## What is tested {#tested}

- What live runs taught (found flags on search leaves, telling the root that it reads evidence, Liquid's settings) is checked against fake models, which also count the calls.
- Against Gemini 3.5 Flash-Lite, the demo finds its answer in six calls and 2.1 seconds. That run replays in CI.

## Related pages {#related}

- [EleAi](eleai): the model effect it is written against.
- [Decision Points as Effects](decision-points-as-effects): the wider idea of model-backed decisions as an effect.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
