# holes: `sorry` problems cut from the stack's own Lean, and a judge

Lean says for certain whether a proof is right, so problems made from Lean code can
be scored without a person or a second model. `holes` takes a Lean package that
builds, cuts proofs or parts of proofs out of it, and judges what a solver puts back.
It is step 1 of "Specialised models, with Lean as the training ground" in Roadmap 6,
and the first task suite of Roadmap 4. The package itself calls no model; a script beside it does, for the scores below.

```sh
lake build                                   # here; the packages to cut must be built too
holes=.lake/build/bin/holes
$holes selftest                              # the judge against honest proofs and cheats
$holes cut --out problems.jsonl              # every package below, about a minute
$holes prompts --lemmas problems.jsonl --out prompts.jsonl
$holes judge problems.jsonl answers.jsonl --out verdicts.jsonl
$holes report problems.jsonl verdicts.jsonl  # a table by level
```

An answer is one JSON line, `{"id": …, "by_": "model name", "answer": "tactics"}`,
with the tactics written as if at column 0.

## The problems

6,571 problems from the 1,040 theorems of seven packages that need no Mathlib: `ele`,
`lmproof`, `lmproof-kv`, `tileproof`, `pingala`, `no-magic` and `panini`. 4,643 are in
65 training modules and 1,928 in 18 held-out ones.

| Level | The hole | Problems |
|---|---|---|
| 1 | any of the holes below that one tactic of a fixed list closes | 2,866 |
| 2 | the last step of a block of tactics | 1,125 |
| 3 | a whole nested block (a case, a bullet, a `have … := by`) of two steps or more | 1,633 |
| 4 | a whole proof, with the lemmas it named given | 947 |
| 5 | the same without the lemmas: `prompts` without `--lemmas` | the same |

Level 1 is measured. The others are where a problem was cut, and are a first guess at
how hard it is. `cut` keeps that place for a problem that moved to level 1. Level 6
(helper lemmas removed too) is not built.

Each problem has the goal at the hole as Lean prints it, the theorems the removed text
names, the removed proof written as an answer, and `split`. One module in five is
held out as `test`, chosen by a hash of its name, so neighbouring proofs stay on one
side. A problem is tied to its file by a hash of the text: after the file changes, the
judge refuses its old problems, and `cut` makes new ones.

[`data/problems.jsonl.gz`](data) is the graded set, cut at ettuge commit db271cb.
Four of its files have changed since, so judge it against that commit: check it out
beside this one, build the packages there, and pass `--root that-checkout/src/main/lean`.

## The judge

An answer is accepted only if all of these hold.

1. **It fills the hole and nothing else.** The theorem with the answer in it parses as
   one command, with no text left over, so an answer can't end the proof early and
   state something easier.
2. **It runs no programs.** `run_tac`, `by_elab`, `unsafe` and `include_str` are
   refused.
3. **It is proved from what came before.** Lean checks it in the state just before the
   theorem. The theorem itself, later lemmas in the same file and modules that import
   this one do not exist there. The sweep in [`tactic-choice`](../tactic-choice) looked
   for such leaks afterwards, and missed later lemmas in the same file.
4. **The statement is unchanged**, compared as a term with the original's.
5. **The kernel accepts it a second time.** Every constant the answer added is checked
   again from the state before the theorem, whatever the elaborator did.
6. **It adds no axiom** to Lean's three standard ones. This rules out `sorry` and
   `native_decide`.

`selftest` runs it on [`HolesFixture.lean`](HolesFixture.lean): the proofs cut from
that file, and cheats such as a later lemma, a new axiom, a second theorem, an open
comment, and a lemma forged with the kernel's check turned off.

Each file is judged in its own process ([`Ele.Workers`](../ele/Ele/Workers.lean)). An
answer over its time limit, or one that crashes Lean, costs only itself.

**Answers from a model.** Forbidden syntax stops the plain ways to run code while Lean
checks a proof, but it is a list, and may have gaps. So judge them in containers:

```sh
docker pull debian:stable-slim
$holes judge problems.jsonl answers.jsonl --box debian:stable-slim --out verdicts.jsonl
```

Each worker then runs in one ([`Ele.Sandbox`](../ele/Ele/Sandbox.lean)) that sees Lean and the
packages, read only, and has no network. On 1,112 answers to problems from `panini` and `tileproof`
the verdicts were the same as without, in the same time (3 min 22 s against 3 min 26 s).
`ELE_SANDBOX_RUNTIME=runsc` uses gVisor, which needs a high limit on open files:
Lean opens thousands, and gVisor holds several for each.

The container protects the machine, not the score. An answer that did run code in its
worker could print verdicts for itself and for the others in its batch, though for no
other batch.

The judge also trusts the files it cuts from, their macros included.

## Checks and a baseline

**The removed proofs.** Every one was judged in its own hole. All 5,531 parts of proofs
and 1,040 of the 1,043 whole proofs are accepted. The other three, in `tileproof`, rest
on `native_decide`, which the judge must refuse, so they are not in the set.

**The fixed list.** `rfl`, `trivial`, `assumption`, `simp`, `simp_all`, `omega`, `decide`
and `grind`, each alone, with Lean's default heartbeats. A solver has to beat these.

| Hole | Closed by one of them |
|---|---|
| last step | 2,267 of 3,392 (67%) |
| nested block | 506 of 2,139 (24%) |
| whole proof | 93 of 1,040 (9%) |

On whole proofs almost all of that is `trivial` (87) and `rfl` (82). Bare `simp` closes
none: these theorems are about the packages' own definitions, which it does not unfold.

`probe` tries the list in turn as one answer, which is how the table was made; `tactics`
then tries each tactic alone wherever the probe stopped early. All of it took about an
hour and a half on 4 cores, most of it on a few very long proofs in `ele`.

## Open models, before any training

Eleven open models, each asked four times about the same 240 held-out problems: 60 a
level, no two of a level from one theorem. The first answer is the model's most likely
one, the other three are sampled at temperature 0.7. The table counts problems solved
by any of the four, and in brackets by the first alone.

| Model | Level 1, of 60 | Level 2, of 60 | Level 3, of 60 | Level 4, of 60 | Levels 2 to 4, of 180 |
|---|---|---|---|---|---|
| SmolLM2 135M | 19 | 5 | 1 | 1 | 7 (6) |
| SmolLM2 360M | 17 | 3 | 2 | 2 | 7 (5) |
| Qwen3.5 0.8B | 23 | 5 | 2 | 3 | 10 (8) |
| Qwen2.5-Coder 1.5B | 25 | 6 | 3 | 4 | 13 (10) |
| SmolLM2 1.7B | 19 | 5 | 2 | 4 | 11 (9) |
| Kimina-Prover 1.7B | 26 | 7 | 2 | 4 | 13 (8) |
| Qwen3.5 2B | 29 | 6 | 2 | 2 | 10 (6) |
| **Qwen3.5 4B** | 39 | 8 | 4 | 7 | **19 (13)** |
| Qwen2.5-Coder 7B | 36 | 12 | 5 | 6 | 23 (14) |
| Qwen3.5 9B | 34 | 8 | 7 | 6 | 21 (14) |
| DeepSeek-Prover-V2 7B | 42 | 10 | 3 | 8 | 21 (11) |

- **The fixed list is still the better solver overall.** It closes all of level 1 and
  none of the rest, by definition. Weighted to the whole held-out set, that is 46% of
  the problems. The models alone reach 15% to 38%. The list with a model behind it
  reaches 48% to 53%.
- **The step up is between 2B and 4B.** On levels 2 to 4, Qwen3.5 4B solves nine
  problems that the 2B misses, and misses none that it solves. The 4B, the 7Bs and the
  9B can't be told apart: each larger one solves some that the 4B misses, and the reverse.
- **Being trained on Lean shows little here.** DeepSeek-Prover has the best level 1, but
  42 against 39 for Qwen3.5 4B is within noise, as is 21 against 19 above it.
- **Small models mostly copy.** For the two smallest, 4 of the 7 problems solved above
  level 1 have an answer that stands word for word in the text just above the hole.
  For the 4B it is 5 of 19, and for the 7B coder 4 of 23.
- Together the models solve 44 of the 180. The other 136 no model solved.

What this does not show. One sample of 180 gives counts a few problems either way. The
two provers are used here as plain text completers, not in the chat format with long
reasoning they were trained for, so they are likely undersold.

`scripts/complete.py` asks a llama.cpp server, showing the model the last 1,500
characters of the file before the theorem, the goal, and the proof up to the hole. The
answer is cut off where the layout says the hole ends; the 240 original proofs put
through the same step are all accepted. Showing the goal was chosen on training
problems, where it barely mattered (5 of 60 against 4). Models up to 4B run at 8 bits,
larger ones at 4. The workflow `holes-models.yml` holds the exact files, and is started
by hand. Every answer and its verdict is in
[`data/baselines.jsonl.gz`](data).

## Limits

- Only theorems are cut: no `mutual` blocks, and no proofs inside definitions or instances.
- The context a solver sees includes its own proof up to the hole, and `prompts` gives
  the last 4,000 characters of the file before the theorem, not the imported files.
- Many problems come from one long proof. The 100 theorems with the most give
  48% of the set, and `Ele.Trace.step_kept` alone gives 174. Scores should be read by level, and
  averaged by theorem where that matters.
- All of this code is public. The proofs are from late 2026, so models trained before
  then have not seen them, but later ones may have.
