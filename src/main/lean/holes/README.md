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
$holes find problems.jsonl --out found.jsonl  # definitions and theorems for each goal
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
   `native_decide`. A file in Lean's module system, as all of Mathlib's are, sees an imported
   theorem as if it were an axiom. For those the judge goes by the axioms their own module put on record.

`selftest` runs it on [`HolesFixture.lean`](HolesFixture.lean) and [`HolesFixtureModule.lean`](HolesFixtureModule.lean):
the proofs cut from those files, and cheats such as a later lemma, a new axiom, a second theorem, an open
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
larger ones at 4. [`scripts/runs.json`](scripts/runs.json) holds the exact files, and the
workflow `holes-models.yml`, started by hand, runs the ones it is given. Every answer and its verdict is in
[`data/baselines.jsonl.gz`](data).

## More code to read

The table above shows a model very little: the end of one file. Does the 4B do better
when it sees more of the code? The same model and the same 180 problems of levels 2 to 4,
four tries each, on December 30, 2026:

| What Qwen3.5 4B sees, besides the goal | Level 2, of 60 | Level 3, of 60 | Level 4, of 60 | Solved, of 180 | First try | A try, on average |
|---|---|---|---|---|---|---|
| the last 1,500 characters of the file, in the table above | 8 | 4 | 7 | 19 | 13 | 10.0 |
| the same, run again | 7 | 4 | 7 | 18 | 11 | 9.0 |
| **the last 24,000 characters of the file** | 12 | 7 | 9 | **28** | 21 | 14.2 |
| 1,500, and what `find` found | 6 | 4 | 6 | 16 | 15 | 10.2 |
| 24,000, and what `find` found | 11 | 6 | 8 | 25 | 20 | 13.5 |
| 1,500, and the very theorems the removed proof names | 7 | 6 | 4 | 17 | 12 | 9.8 |

- **More of the same file helps.** It solves 14 problems that the rerun misses, and misses 4
  that the rerun solves (p = 0.03, exact McNemar test). Little of the gain is copying: 7 of
  the 28 have an answer that stands word for word earlier in the file, against 5 of 18.
- **Theorems from elsewhere do not, even the right ones.** 81 of the problems have a removed
  proof that names a theorem of these packages. Handed exactly those theorems, with the definitions
  behind the goal, the model solves 4 of the 81, against 6 without. So a better search would
  not help this model. It names such a theorem in some answer for 60 of the 81, against 58 without:
  what it lacks is how to use one, and earlier proofs in the file seem to show that.
- With 24,000 characters, adding what was found makes no difference that can be told from noise.

**`find`** gives, for each goal, the definitions behind its names and the 16 theorems whose
statements share the most names with it, by keyword search
([`Ele.Keywords`](../ele/Ele/Keywords.lean)) over the constants Lean resolved. It works from the
state before the theorem, as the judge does, so it can't offer the theorem itself, a later one, or
one from a module that is not imported. How to search was chosen on 180 training problems, by the
share of the packages' theorems named in the removed proof that are among the first 16:

| Search | Found in the first 16 |
|---|---|
| keywords over constant names | 77% |
| the nearest ones above in the file, then the rest | 65% |
| vectors (MiniLM) of the goal against the statements | 64% |
| keywords and vectors joined | 71% |

The program as built finds 74% there, and 71% on the 180 test problems. For theorems of Lean's own
library, the same keywords find 17%, so `find` leaves them out.

**What this does not show.** It is one model without training, writing on from the text. A model trained to use
found theorems, or a much larger one, may gain from them. The problems come from 16 modules, so
they are less independent than the test assumes, and six rows were compared, so p = 0.03 is
weaker than it looks. In level 4 every row names the removed proof's theorems, as before. The found
text goes before the file's text: on training problems that solved 20 of 180, and 16 when it stood next to the
theorem, which is within noise. These packages do not use Mathlib.

**Cost.** On a GitHub runner a problem took about 60 s with 1,500 characters and 240 s with 24,000,
nearly all of it reading. The 180 prompts hold 2.4 million characters of file text, from files that
come to 0.27 million, so a cache that reads each file once would have about nine times less to read.

`scripts/runs.json` has these runs as `again-4b`, `file-4b`, `found-4b`, `both-4b` and `given-4b`. Every
answer and its verdict is in [`data/context.jsonl.gz`](data).

## Training on accepted proofs

[`train/`](train) lets a model practise and learn from what Lean accepts. One round, on Qwen3.5 4B:

1. `ask.py` (GPU) answers the 521 held-out problems of levels 2 to 4, for the score before, and
   1,229 practice problems: at most three from any theorem, from training modules only.
2. `judge.sh` (another machine, in containers) says which answers are proofs.
3. `pick.py` turns those into examples, and `learn.py` (GPU) fine-tunes a LoRA on them.
4. `ask.py` answers the held-out problems again, and `score.py` compares.

Each problem is shown in two ways: with the last 24,000 characters of its file, and with that plus
what `find` found. So the round also tests whether practice teaches the model to use found theorems,
which it could not do untrained. Two models are trained from the same practice: `own` learns
only from proofs it found itself, `removed` also from the cut proofs of the problems it missed.

**What is kept apart.** No example comes from a held-out module, and no practice goal is word for word
a held-out one. `pick.py` checks the first again before it writes. The text shown is input only:
the loss counts the proof alone. Statements from held-out modules may appear in what `find` shows.
The 180 problems above are the first 60 a level of the 521, so scores can be set beside the tables here;
those were made at 8 bits with llama.cpp, so the fair "before" is the one this run makes itself.

**The machines.** `pod.sh` runs the GPU's side on a [Runpod](https://docs.runpod.io) pod and
[`holes-judge.yml`](../../../../.github/workflows/holes-judge.yml) the judge's on GitHub, because Docker does not
run in a pod. They pass files through a network volume, which `volume.sh` reaches by Runpod's S3 address.
Every finished step stays on the volume, so a new pod goes on from there. The pod removes itself at the end,
on an error, or after `HOURS` (5). Check in the console that it has gone.

To start a run, with `RUNPOD_S3_KEY` and `RUNPOD_S3_SECRET` among the repository's secrets:

```sh
gh workflow run holes-judge.yml -f run=first -f volume=VOLUME_ID -f datacenter=EU-RO-1   # it waits for the pod
# On the pod, as its start command:
git clone --depth 1 https://github.com/vwulf/ettuge /root/ettuge && RUN=first /root/ettuge/src/main/lean/holes/train/pod.sh
```

As settings of the pod: the image `runpod/pytorch:1.0.2-cu1281-torch280-ubuntu2404`, 80 GB of its own disk, the
volume at `/workspace`, a stop time, no restarts, and to be removed when its program ends.

**The first run** (December 31, 2026, an A100 80 GB). Untrained, the model solved 206 of the 1,229 practice
problems, which gave 259 examples of its own proofs. `removed` learnt from those and 962 cut proofs. Then the 521
held-out problems again, four tries each:

| Model and view | Solved, of 521 | First try | Gained | Lost | p | Solved, of the 180 |
|---|---|---|---|---|---|---|
| untrained, file | 60 | 41 | | | | 26 |
| `own`, file | **84** | 60 | 31 | 7 | 0.0001 | 40 |
| `removed`, file | **88** | 56 | 42 | 14 | 0.0002 | 36 |
| untrained, file and found theorems | 64 | 44 | | | | 26 |
| `own`, file and found theorems | **89** | 72 | 33 | 8 | 0.0001 | 40 |
| `removed`, file and found theorems | **85** | 56 | 37 | 16 | 0.005 | 34 |

- **One round of practice helps.** Every trained row solves more than its untrained one, by 33% to 47%
  (gained, lost and p are against that row, by the exact McNemar test). Counting each theorem once changes little:
  28 theorems up and 7 down for `own` with the file alone (p = 0.0005).
- **Its own proofs were enough.** The 962 cut proofs made no difference that can be told from noise (p = 0.7 in both views),
  and took nearly four times as long to learn from.
- **Practice did not teach it to use found theorems.** With them `own` solves 89, without them 84 (p = 0.46).
- Fewer answers fail to parse: 608 of 2,084 before, 492 for `own` and 321 for `removed` (file alone). Part of the gain may
  be tidier Lean and not better ideas.

**What this does not show.** It is one run with one seed. The held-out modules are separate from the training ones but come from
the same packages by the same authors, so this says little about other Lean code. How many of the new answers
copy a line from the file above was not counted.

**Cost.** $5.10 for about 2 h 21 min at $2.19 an hour, and 20 GB of volume at $1.80 a month. Of that: 30 min for the first
14,000 answers, 8 min waiting for the judge, 16 min and 60 min to train the two models, 11 min each to ask them
again. Training `own` alone would take about 70 min. The verdicts are in [`data/trained.jsonl.gz`](data), without the answers.

**A second round** goes on from the first one's model, which `merge.py` makes again from the adapter on the volume:

```sh
RUN=second FROM=first/own ARMS=own PER_THEOREM=1000 SCORED_TRIES=8 pod.sh
```

It practised on all 2,483 allowed training problems rather than three a theorem. The model solved 558 of them, and learnt from
750 of those proofs and 2 kept from the first round. Then both models answered the 521 held-out problems with
eight tries, on the same machine:

| Model and view | Solved, of 521, in 8 tries | First try | A try, on average | p, for the average |
|---|---|---|---|---|
| first round, file | 96 | 60 | 53.1 | |
| second round, file | **106** | 73 | **66.6** | under 0.001 |
| first round, file and found theorems | 106 | 71 | 56.6 | |
| second round, file and found theorems | **119** | 75 | **71.1** | under 0.001 |

- **A second round helps again, mostly by making the model surer.** An average try solves a quarter more. The untrained model's
  average was 33.0 and 34.8, so two rounds double it.
- **Its reach grew less.** Problems solved by any of the eight tries went up by 10 and 13, which could be
  chance (p = 0.11 and 0.04). With both views together, 116 became 128.
- The first round's gain held when asked again with more tries: 53.1 and 56.6 a try, against 56.0 and 57.8 the first time.
  It is only partly a new measurement, because three of the first run's four tries had the same seeds as tries in this one.
- **Found theorems still make no sure difference**: 71.1 a try with them, 66.6 without (p = 0.12).

The p for the average flips the sign of the difference one theorem at a time (`score.py`). The limits of the first run
hold here too: one seed, and modules from the same packages. More practice problems and a second round came
together, so this does not say which of the two did it.

It cost $5.40 for about 2 h 27 min: 55 min for 28,200 answers, 24 min waiting for the judge, 48 min of training
and 14 min for the last answers. The verdicts are in [`data/trained-2.jsonl.gz`](data).

**Practice on Mathlib.** Those rounds used up our own practice problems, so [`data/mathlib.jsonl.gz`](data) holds
8,297 more, from Mathlib v4.36.0 (commit fc4f59e): lists, numbers, finite sets, orders, logic, computability and
combinatorics. The third round, below, practised on 3,000 of them.

| Level | Problems |
|---|---|
| 2, the last step of a block | 1,830 |
| 3, a nested block | 858 |
| 4, a whole proof | 5,609 |

They were made in four steps, without a GPU:

```sh
$holes cut --root DIR --pkg mathlib --libs Mathlib/Data/List,Mathlib/Order,… --out cut.jsonl   # DIR/mathlib, with its cache
train/choose.py cut.jsonl --problems data/problems.jsonl.gz --out chosen.jsonl
$holes references chosen.jsonl --out references.jsonl; $holes probe chosen.jsonl --out probes.jsonl
# then `judge` both, and `grade`
```

- The cut gave 48,091 problems. `choose.py` took 12,000 of them at random: at most three from a theorem, from training
  modules only. One Mathlib module in five is held out, and none of its problems are in the file, so they can be a test later.
- No problem asks word for word what a held-out one of ours does.
- 11,882 of the 12,000 original proofs were accepted. The fixed list of tactics closed 3,585 of those, which left the 8,297.
- A model may have read Mathlib before, and Mathlib's proofs are shorter and in another style than ours. Whether this practice helps
  on our own code is what the third round asked.
- `cut` takes `theorem`s only, and Mathlib writes many as `lemma`.

A round uses them with `PRACTICE=mathlib` for `pod.sh`, and `-f practice=mathlib` for the workflow. It takes at most
`MOST` of them (3,000), a different choice each round, and shows each with its file alone: `find` has not been run over Mathlib.

Our own set had 179 more practice problems than the rounds used. A proof written without tactics has no goal on record, and
all such problems counted as the same as a held-out one. They are compared by their statements now, so 2,662 are allowed.

**The third round** practised on Mathlib alone (December 31, 2026):

```sh
RUN=third FROM="first/own second/own" ARMS=own PRACTICE=mathlib SCORED_TRIES=8 pod.sh
```

The second round's model solved 804 of 3,000 Mathlib problems (27%) in four tries. It learnt from 1,131 of those proofs, plus
the 752 examples of the earlier rounds. Then the 521 held-out problems again, with eight tries:

| Model and view | Solved, of 521, in 8 tries | Gained | Lost | p | A try, on average | p, for the average |
|---|---|---|---|---|---|---|
| second round, file | 103 | | | | 67.1 | |
| third round, file | 101 | 6 | 8 | 0.79 | 70.1 | 0.20 |
| second round, file and found theorems | 119 | | | | 70.9 | |
| third round, file and found theorems | 106 | 6 | 19 | 0.015 | 70.0 | 0.75 |

- **Practice on Mathlib did not help on our own code.** An average try solves as many as before.
- **Its reach may have shrunk.** With found theorems it solves 13 fewer in eight tries, and with both views together 118
  and not 128 (p = 0.05). Of the 19 lost, 10 had been solved by only one try in eight. Meanwhile, more problems are solved by all eight tries:
  40 and 43, from 34 and 35. So the model repeats itself more, and finds less by luck.
- Whether it got better at Mathlib itself is the next test. The earlier examples were learnt from a second time, which may be part of why it repeats itself.
  It is one run with one seed.

It cost about $5.55 for 2 h 32 min: 29 min for 20,336 answers, 16 min waiting for the judge, 88 min of training and 15 min for
the last answers. The verdicts are in [`data/trained-3.jsonl.gz`](data).

**A test on Mathlib itself**, run on December 31, 2026. [`data/mathlib-test.jsonl.gz`](data) holds 1,000 problems, one a theorem,
from 162 of the Mathlib modules kept out of practice: 768 whole proofs, 58 nested blocks and 174 last steps, checked and graded
like the others. None asks what a practice problem asks. `choose.py --test` made it, and this asks three models, without training:

```sh
RUN=mathlib-test SCORED_TRIES=8 TEST_ONLY="base first/own+second/own first/own+second/own+third/own" pod.sh
# and for the judge: -f practice=mathlib-test -f batches="test-base test-second-own test-third-own"
```

Each saw the file alone, and had eight tries with the same seeds:

| Model | Solved, of 1,000, in 8 tries | Gained | Lost | p | A try, on average | p, for the average |
|---|---|---|---|---|---|---|
| untrained | 334 | | | | 146.2 | |
| second round, practised on our code only | **374** | 98 | 58 | 0.002 | **235.2** | under 0.001 |
| third round, practised on Mathlib too | **393** | 47 | 28 | 0.04 | **257.9** | under 0.001 |

Each row is compared with the one above it.

- **The third round did teach it Mathlib.** An average try solves 10% more, on modules it never practised on. The same holds when whole
  modules are compared and not single problems. On our own code that round changed nothing we could measure.
- **Practice on our code had already helped more on Mathlib**: 61% more a try, though no Mathlib had been shown. So the first two rounds
  taught something general about writing Lean proofs, and not just our packages.
- **Again surer more than broader.** Problems solved by all eight tries went from 34 to 115 to 143, while those solved by any try grew by 12% and 5%.
  Answers that do not parse fell from 828 of 8,000 to 552 to 463.
- Nearly all of the gain is in whole proofs. Nested blocks stayed at 3 of 58.
- Mathlib is public, and the model may have read these proofs before any training. That lifts all three rows, so the
  differences say more than the scores.

It cost about $1.80 for 48 minutes. The verdicts are in [`data/mathlib-tested.jsonl.gz`](data).

The random tries of the second and third run mostly shared their seeds, because vLLM counts up from the seed it is given. Comparisons
inside a run are fair, as both models get the same seeds, but the second round's model scoring alike in both runs is not
a second measurement. `ask.py` now keeps the rounds' seeds apart.

The layers, learning rate and versions follow [BertilBraun/LLM-Search-Lean-Proofs](https://github.com/BertilBraun/LLM-Search-Lean-Proofs)
([paper](https://arxiv.org/abs/2612.08936)), which trained the same model on Mathlib proofs.

## Limits

- Only theorems are cut: no `mutual` blocks, and no proofs inside definitions or instances.
- The context a solver sees includes its own proof up to the hole, and `prompts` gives
  the last 4,000 characters of the file before the theorem, not the imported files.
- Many problems come from one long proof. The 100 theorems with the most give
  48% of the set, and `Ele.Trace.step_kept` alone gives 174. Scores should be read by level, and
  averaged by theorem where that matters.
- All of this code is public. The proofs are from late 2026, so models trained before
  then have not seen them, but later ones may have.
