# Holes: `sorry` Problems from Our Own Proofs

*Dec 29, 2026 · Vishwas*

> The code, the problems and every model's answers are in [`holes`](https://github.com/vwulf/ettuge/tree/1ec5cab2a6e86d9fba613c09e11ffbeadcaf3b87/src/main/lean/holes). The numbers on this page are those of that commit.

## Summary {#summary}

Lean says for certain whether a proof is right. So problems made from Lean code can be scored without a person and without a second model, and the same check can later reward a model in training.

**The problem** has three parts:

- Where do such problems come from, if not from competition mathematics?
- Can a judge be made that a clever wrong answer doesn't pass?
- How good are small open models at this before any training?

**The approach.** Cut proofs, or parts of proofs, out of this repository's own Lean packages. Judge what a solver puts back by Lean's kernel, from the state just before the theorem. Give the same problems to a fixed list of tactics and to eleven open models.

**The result.** There are 6,571 problems from 1,040 theorems. A list of eight tactics closes 46% of the held-out ones, and no model alone beats it. The models alone reach 15 to 38%, and the list with a model behind it 48 to 53%. On the harder problems the step up is between 2 and 4 billion parameters: Qwen3.5 4B solves 19 of 180, and larger ones do no clearly better.

## 1. A problem {#s1}

In Lean, `sorry` stands for a proof that is missing. One of the problems, from Ele:

```lean
/-- A main fiber that has finished gives its result. -/
theorem run_pure [Remove Async es es'] (n : Nat) (a : α) :
    run (n + 1) (.pure a : Pending es α) = .pure (some a) := by
  sorry
```

The solver sees the file before the theorem and the goal as Lean prints it. The proof that was cut is `cases n <;> rfl`, but any proof counts.

| Level | What was cut | Problems |
| --- | --- | --- |
| 1 | anything that one tactic of the fixed list closes | 2,866 |
| 2 | the last step of a proof | 1,125 |
| 3 | a whole case or intermediate claim, of two steps or more | 1,633 |
| 4 | a whole proof, with the lemmas it named given | 947 |

The theorems are about this stack's own programs: handlers, caches, tokenizers, tile kernels, Piṅgala's algorithms. They need no Mathlib. One module in five is held out whole, so that neighbouring proofs stay on one side.

## 2. Checkpoint: a judge that can't be talked round {#s2}

An answer is accepted only if all of these hold:

1. It fills the hole and nothing else, so it can't end the proof early and state something easier.
2. It runs no programs while Lean checks it.
3. It is proved from what came *before*. The theorem itself and every later lemma do not exist in the state where it is checked.
4. The statement is unchanged.
5. The kernel accepts it a second time, whatever the elaborator did.
6. It adds no axiom. That rules out `sorry` itself.

The third rule is easy to miss: a later lemma is often the theorem in other words. The judge tests itself on cheats of each kind, among them a lemma forged with the kernel's check turned off, and on the proofs that were cut, which it accepts. The judge itself is not a sandbox, so it can run each worker in a container without a network (`--box`), which [Ele](ele-paper.pdf) starts. That protects the machine. An answer that did manage to run code could still fake verdicts for its own batch.

## 3. Eight tactics {#s3}

The baseline is `rfl`, `trivial`, `assumption`, `simp`, `simp_all`, `omega`, `decide` and `grind`, each alone:

| Hole | Closed by one of them |
| --- | --- |
| last step | 67% |
| a case or claim | 24% |
| whole proof | 9% |

A model is worth its cost only for what is left after these.

## 4. Eleven open models {#s4}

Each was asked four times about the same 240 held-out problems, 60 a level. The table counts problems solved by any of the four answers, and in brackets by the first alone.

| Model | Level 1, of 60 | Levels 2 to 4, of 180 |
| --- | --- | --- |
| SmolLM2 135M | 19 | 7 (6) |
| SmolLM2 360M | 17 | 7 (5) |
| Qwen3.5 0.8B | 23 | 10 (8) |
| Qwen2.5-Coder 1.5B | 25 | 13 (10) |
| SmolLM2 1.7B | 19 | 11 (9) |
| Kimina-Prover 1.7B | 26 | 13 (8) |
| Qwen3.5 2B | 29 | 10 (6) |
| **Qwen3.5 4B** | 39 | **19 (13)** |
| Qwen2.5-Coder 7B | 36 | 23 (14) |
| Qwen3.5 9B | 34 | 21 (14) |
| DeepSeek-Prover-V2 7B | 42 | 21 (11) |

- **4B looks like the size to start training from.** It solves nine harder problems that the 2B misses, and can't be told apart from the 7Bs and the 9B.
- **Training on Lean shows little here.** DeepSeek-Prover solves the most of level 1, 42 against 39 for the 4B, which is within noise, as is 21 against 19 above it.
- **The smallest models mostly copy.** For the two smallest, 4 of the 7 harder problems they solve have an answer that stands word for word just above the hole. For the 4B it is 5 of 19.
- **Most of it is open.** Together the models solve 44 of the 180. None solved the other 136.

One sample of 180 gives counts that move by a few problems either way. The two provers were used as plain text completers, not in the long-reasoning chat format they were trained for, so they are likely undersold.

## 5. What is proved and what is checked {#s5}

| Property | How it is known |
| --- | --- |
| An accepted answer proves its theorem | Lean's kernel, for each answer |
| The judge refuses cheats | tested, on a file of them |
| The judge accepts honest proofs | tested: all of the cut proofs, but for three that rest on compiled code and are left out |
| Levels 2 to 4 are in order of difficulty | a guess: they say where the cut was made |
| How models score | measured, 240 problems |

A caution for later: this code is public, so models trained after 2026 may have read the answers. Many problems also come from a few long proofs, 48% of them from 100 theorems, so scores should be read by level.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

The Lean code, most of the proofs that the problems are cut from, the measurements and this page were written in sessions with Claude (Anthropic) in Claude Code, at the author's direction, this page with Claude Opus 5.6. Prose and measurements are not machine-checked.

## References {#references}

- Models: [SmolLM2](https://huggingface.co/HuggingFaceTB/SmolLM2-1.7B), [Kimina-Prover](https://arxiv.org/abs/2504.11354), [DeepSeek-Prover-V2](https://arxiv.org/abs/2504.21801), and the Qwen3.5 and [Qwen2.5-Coder](https://arxiv.org/abs/2409.12186) families.
- Zheng, Han and Polu, [miniF2F](https://arxiv.org/abs/2109.00110): the usual benchmark of formal proof, from competition mathematics.
