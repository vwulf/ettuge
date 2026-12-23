# tactic-choice: does a decision model pick tactics better than a fixed order?

An experiment for Roadmap 5's `Decide` effect: one coarse decision per goal
(which tactic to run), made outside the kernel, where a good choice might save
more than the call costs. MiniLean's library is too small to make the choice
interesting, so this runs on real Lean 4 and Mathlib.

## What it does

`TacticChoice/Sweep.lean` takes a sample of theorems, states each one's type as
a fresh goal, and tries each of 13 tactics on it alone (`intros` first):
`rfl`, `trivial`, `simp`, `simp_all`, `norm_num`, `omega`, `linarith`,
`nlinarith`, `positivity`, `ring`, `tauto`, `aesop`, `grind`. Each try has a
heartbeat limit (20,000, a tenth of Lean's default) and a 5 s wall-clock
watchdog, and records success and time.

A proof counts only if it could have been found when the theorem was written:
one that uses the theorem itself, or a declaration from a module the theorem's
module does not import, is a failure (`leak`). This matters: `simp`,
`simp_all`, `norm_num` and `aesop` "prove" about a fifth of the sample by
using the theorem as a simp lemma (1,447 such tries in 395 goals).

CI (`.github/workflows/tactic-choice.yml`, any `tactic-choice/**` branch) runs
8 shards of 250 Mathlib theorems each (a hash-sampled 1 in 25 of the ones that
are not generated equation or injectivity lemmas, statements up to 600
characters) and, as a held-out set, all 227 of ettuge's own Mathlib theorems
(`aten-model-proofs`, `tileproof-proofs`). The data of the Dec 23 run is in
`data/sweep-2026-12-23.jsonl.gz`.

`scripts/choosers.py` compares tactic choosers on it. Each orders the 13
tactics; they are tried in order until one works, and a goal costs the time of
every tactic tried. Mathlib goals are split by module (a fifth of modules held
out).

```sh
python3 -I scripts/choosers.py <(gunzip -c data/sweep-2026-12-23.jsonl.gz) \
  --tamev ../lmproof/.lake/tamev > RESULTS.md   # after ../lmproof/scripts/fetch-tamev.sh
```

## Results

Full tables: [RESULTS.md](RESULTS.md). Some tactic closes 32% of the Mathlib
training goals, 29% of the held-out modules' and 10% of ettuge's.

Held-out Mathlib modules, over the goals some tactic closes:

| Chooser | first try works | tries | ms to proof |
| --- | --- | --- | --- |
| fixed order (greedy on training goals) | 54.5% | 2.15 | 21 |
| decision tree on the goal's symbols | 68.6% | 2.39 | 36 |
| TAMEV-Micro, zero-shot | 40.5% | 3.05 | 45 |
| TAMEV-Micro's encoder, a trained logistic head | 67.8% | 2.23 | 32 |
| perfect (bound) | 100% | 1 | 12 |

What it says:

1. **The choice is cheap to get wrong.** These tactics fail fast: running all
   13 costs a median of 124 ms per goal (mean 253 ms). The perfect chooser saves
   about 9 ms per closable goal over a fixed order. A TAMEV-Micro decision
   costs about 24 ms in float64 PyTorch on 4 cores (5 s in the Lean port), so
   here a call costs more than it can save. Per goal, including the 70% no
   tactic closes, every chooser is within 4% of the bound (171–181 ms), because
   on a goal nothing closes every chooser tries everything.
2. **Zero-shot, TAMEV-Micro is worse than a fixed order** (40% vs 55% first
   try right). Its training was business decisions, not Lean.
3. **Its encoder carries the signal.** A logistic head on TAMEV's pooled goal
   vector, trained on 1,588 goals, gets the first try right 68% of the time,
   as often as a depth-6 tree on symbol counts. Both order by predicted success
   per expected millisecond, which puts slower tactics first more often, so
   they take more milliseconds than the fixed order despite more first tries
   right.
4. **ettuge's proofs are harder** (10% closable, mostly by `rfl`/`simp`), and
   the fixed order already gets 78% of those first.

So for whole-goal tactic choice with cheap tactics, a fixed order is the
answer, and the decision model would pay off only where tries are expensive.

## Where a decision model could pay off (not yet run)

- **Expensive tactics.** With Lean's default heartbeats and `grind`, `aesop`
  or `exact?` given a lemma list, a failed try costs seconds, and predicting
  failure (skip the tactic) is worth more than ordering.
- **Lemma selection.** Which of thousands of lemmas to hand `simp`/`grind`
  is a choice with a large search space, unlike 13 tactics.
- **Real proof states.** Theorem statements are the start of a proof; the
  goals inside proofs (after `intro`, `induction`, `cases`) are where tactics
  close most. Extracting them needs Mathlib's info trees, as LeanDojo does.

## Caveats

- Times are from GitHub's shared runners, single runs; small differences are
  noise.
- Same-file lemmas proved after the theorem are not caught as leaks (the check
  is by module).
- 70% of the sample is closed by no single tactic: the numbers about choosers
  are over the 30% that are.
