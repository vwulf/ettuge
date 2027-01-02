# paxos-models: Small Models and a Proved Guard

*Jan 2, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [Paxos Told to Small Language Models](paxos-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/paxos-paper)). The code is in [`paxos-models`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/paxos-models).

Twelve agents have to agree on one value. Each is a small language model that was told the Paxos protocol in its prompt. A program beside it keeps its notes, and a guard holds back every answer that would break the protocol. The function that judges the answers, the one that guards them and the one in the theorems are the same Lean definition.

## What is proved {#proved}

- Behind the guard two values are never chosen, whatever the models say, however messages are lost, late or repeated, and also if agents crash and begin again with the notes they had written down.
- A chosen value was proposed by somebody, and it stays chosen.
- If one proposer is left alone with a majority for long enough, a value is chosen. With random waiting, the share of ways in which that never happens falls below every bound.
- A network of 41 whole numbers that reads the notes as numbers answers exactly as the protocol does, so it needs no guard.

## What is tested {#tested}

- Told the rules alone, six models from 135 million to 4 billion parameters almost never agree. With notes of a few words, SmolLM2 360M and 1.7B and Qwen3 1.7B and 4B agree in all 20 runs each.
- SmolLM2 135M agrees in all 20 runs if it only chooses between two messages.
- Success is not understanding. If a rule in the description is changed, models of up to 1.7 billion parameters give the same answers as before. From 4 billion on they often follow the simplest change, also if the rule is told only in Lean.

## Related pages {#related}

- [The experiments on small models and a protocol](lean-stack-experiments#paxos), one line for each question.
- [Small Models in Lean](../Essays/small-models): the thread about what small models can do.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
