# paxos-models: small language models that are told Paxos in words

Twelve agents have to agree on one value. Each agent is a small language model that was told the [Paxos](https://lamport.azurewebsites.net/pubs/paxos-simple.pdf)
protocol in its prompt: three propose, nine accept, and five acceptors are a majority. A carrier brings the messages one at a time in a random
order, and a judge written in Lean checks every answer. The protocol, the judge and the proofs are in the same package, so what is counted as a
mistake is what the theorems need not to happen.

## What came out

Consensus means: one value is chosen, a proposer had brought it, and everybody who is up names it at the end. Twelve copies of one model, in four scenes with
five orders of the messages each, so 20 runs a field (Jan 1 and 2, 2027, on GitHub's Macs). Two values chosen, in brackets, is what Paxos must never allow:

| Model | rules | count | example | notes | with thought | brief |
|---|---|---|---|---|---|---|
| SmolLM2 135M | 0 | 0 | 0 | 0 | - | 0 |
| SmolLM2 360M | 0 | 0 | 0 | 0 (11) | - | **20** |
| SmolLM2 1.7B | 0 | 0 | 0 | 0 | - | **20** |
| Qwen3 0.6B | 0 | 0 | 0 | 0 | - | 0 |
| Qwen3 1.7B | 0 (8) | 0 (7) | 0 (8) | 0 | - | **20** |
| Qwen3 4B | 3 | 6 (3) | 10 (8) | 0 | 9 of 12 | **20** |

(SmolLM2 360M's 11 with notes include values that nobody had proposed.)

"Notes", "with thought" and "brief" are ways of telling it, explained below. Other runs:

- **Different models side by side** (five, from SmolLM2 135M to Qwen3 4B, on an M1 MacBook Air): no consensus in 72 runs.
- **Qwen3.5 4B that was [trained on Lean proofs](../holes)**, shown the protocol in Lean with all its proofs (22,000 tokens): consensus in 1 of 12 runs, and in 2 of 12
  without the training. The Lean code did make it keep its promises: 3 were broken instead of 618.
- **On Kubernetes**, every agent in a pod of its own: SmolLM2 360M, one run of each scene, consensus in all four.

Three things decide whether a model gets there:

1. **Memory and counting.** With the rules alone, models forget what they promised and count promises wrongly. If the agent's own program keeps notes,
   the model has one decision to make for each message.
2. **Few words, the decisive ones last.** A small model answers with what stood just before. Of 45 single turns SmolLM2 360M got 19 right when the notes said
   everything, and 44 when they said only what the message comes to for this agent, after the message. The wording was tuned on these turns; the runs are other ones.
3. **A guard for safety.** The program holds back an answer that breaks a promise. Then two values are never chosen, whatever the model says. That is proved
   (`guarded_agreement`), and the model decides only whether there is progress.

**How much is a run behind the guard worth?** An agent that always goes ahead, with no model in it (`first`), also reaches consensus in 20 of 20 runs behind the guard, which holds back
its mistakes, and in 17 of 20 without it. So consensus alone shows no understanding. The share of right answers tells more: as a proposer, `first` is right in 49% of its turns, Qwen3 1.7B in 54%,
SmolLM2 360M in 93% and Qwen3 4B in 98%.

**Notes or guard?** Consensus in 20 runs each; in brackets, runs in which one value was chosen, if that is more. (Two values were chosen in none of them.)

| Model | `brief`: both | notes, no guard | guard, rules only | guard, example |
|---|---|---|---|---|
| SmolLM2 360M | 20 | 20 | 0 | 0 |
| SmolLM2 1.7B | 20 | 20 | 0 | 0 |
| Qwen3 1.7B | 20 | 20 | 0 (20) | 0 (15) |
| Qwen3 4B | 20 | 20 | 2 (5) | 10 (20) |

So the notes bring the progress. The guard brings the certainty: without it SmolLM2 360M sent messages of the wrong role in most of its turns, and nothing but luck kept them harmless.

With `brief` the program does most of the protocol, and what is left to the model is to choose the right message and to copy a number and a value into it. A
program that only reads the text does that without a mistake (`readAnswer`). So this shows how little can be left to such a model, and not that it understands Paxos.

## Do they use the description?

`paxos-models changed` asks the same questions under the usual rules and under a changed one: seven or three acceptors are needed in place of five, the lower number wins, or the reported value with the
lowest number is taken. Only questions with two different answers count, and only if a model is right both times. One that repeats what it knows, or copies its examples, is right once at most. The rules are told
in words, or as a Lean definition with the protocol's names (`lean`), one whose names say nothing and a question that is a term (`bare`), only theorem statements (`facts`), or words, definition and
theorems with their proofs (`proofs`). `changed-lean` writes all of those Lean texts into a file with what is due as checks, and GitHub compiles it.

Right under both rules, with the three changes side by side: how many are needed (of 48), which number wins (of 24), which value is taken (of 24). Half of the questions came with no examples and half with
examples that are right under every rule:

<!-- changed-table -->
| Model | `words` | `lean` | `bare` | `facts` | `proofs` |
|---|---|---|---|---|---|
| SmolLM2 360M | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 |
| Qwen3 0.6B | 1 · 0 · 0 |  |  |  |  |
| SmolLM2 1.7B | 1 · 0 · 0 | 2 · 0 · 0 | 1 · 0 · 0 | 2 · 0 · 0 | 4 · 0 · 0 |
| Qwen3 1.7B | 0 · 0 · 4 | 2 · 0 · 0 | 7 · 0 · 1 | 0 · 1 · 0 | 0 · 0 · 1 |
| Qwen3 4B | 17 · 0 · 1 | 9 · 1 · 0 | 37 · 9 · 1 | 3 · 1 · 0 | 41 · 2 · 7 |
| Qwen3.5 4B | 21 · 1 · 4 | 10 · 5 · 0 | 38 · 12 · 1 | 4 · 5 · 0 | 29 · 0 · 1 |
| Qwen3.5 4B, trained on Lean proofs | 20 · 2 · 4 | 17 · 3 · 0 | 42 · 12 · 1 | 5 · 4 · 0 | 25 · 2 · 1 |
| Goedel-Prover-V2-8B | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 | 0 · 0 · 0 |
| Qwen3 8B | 22 · 1 · 0 | 12 · 6 · 0 | 22 · 7 · 1 | 7 · 6 · 0 | 36 · 0 · 4 |
<!-- /changed-table -->

A model that answers every question under one rule in the same way, whatever the count, can still be right both times in up to half of them. So only scores above 24 · 12 · 12 are sure to come from reading.

- **Up to 1.7B parameters, almost never.** These models give the same answer whatever the rule says.
- **From 4B on, often for the count**, also if the rule is given as Lean code only. The bare definition works better than the one with the protocol's names, where models tend to write the
  function's argument (`.promise 7 …`) in place of its value. Theorem statements alone do not help.
- **The other two rules are harder.** The lower number wins is followed in up to half of the questions, and the lowest value almost never.
- **Training on Lean proofs changed nothing** that can be seen here: 138 of 480 for Qwen3.5 4B, 131 before the training. Goedel-Prover-V2 8B, which was made from Qwen3 8B with much more
  such training, scores 0: it writes Lean code or a discussion where one line is asked for, also if the rules are in words.
- **Thinking first** (600 tokens, rules in words, a third of the questions) helps Qwen3 4B: with fair examples 6 of 8, 2 of 4 and 3 of 4. Qwen3 1.7B stays at 0.

## Can an edit stand in for the words?

[KV cache steering](https://arxiv.org/abs/2507.08799) changes, once and before the answer, what a model has kept of the last token of its prompt. `PaxosModels/Steer.lean` adds to the values of every layer
the mean difference between two kinds of prompts: with the rule said again at the end or without, or with examples of the rule or of a rival rule. The differences are learned on questions with
other numbers and values than those that are scored, and so is the strength, from 1 to 40. The prompt tells the rule in words, with fair examples. Right under both rules, for count (of 24), order (of 12) and value (of 12):

| Model | told | said again | examples of the rule | edit from words | edit from examples |
|---|---|---|---|---|---|
| SmolLM2 360M | 0 · 0 · 0 | 1 · 0 · 0 | 8 · 0 · 1 | 0 · 0 · 0 | 6 · 0 · 0 |
| Qwen3 1.7B | 0 · 0 · 4 | 0 · 0 · 0 | 0 · 0 · 3 | 0 · 0 · 4 | 0 · 0 · 4 |

The edit does not teach a rule to either model. SmolLM2's 6 are a push and no reading: under "7 of 9" it then answers `WAIT` to every question, and under the usual rule as before, whatever the count. Its 8 with the examples in the prompt are of the same kind. Qwen3's answers
hardly change at any strength. Only this one form was tried: values and not keys, and one token. (`paxos-models steer`; the runs of Jan 2, 2027 are in `paxos-models-steer.yml`. What holds behind the guard holds whatever is edited.)

## How small can it be?

- **A choice of messages.** With `brief-event` the model can only write one of the two messages that answer the event. SmolLM2 135M, which got nowhere when it wrote freely, then reaches consensus in 20 of 20 runs, with and without the guard, and all of its 1,147 turns are
  right. SmolLM2 360M also gets 20 of 20, with 98% of its turns as a proposer right and every one as an acceptor. Offered all messages of its role (`brief-role`), 135M is back at 0: asked to accept, it promises again.
- **A decision model.** TAMEV-Micro (22 million parameters) picks right in 54 of 90 turns, which is what always picking the first option gets, and in 36 with the rules in the text. With a last layer of 385 numbers trained on
  60 of those turns it is right in all 30 others, which are worded alike (`paxos-models tamev`).
- **A network of 41 whole numbers** (`PaxosModels/Tiny.lean`) reads the notes as numbers, and decides only whether to go ahead. It was trained in Lean on 548 small cases. `said_right` proves that it answers as the protocol does in every state with at most nine
  promises and nine acceptances, and `net_agreement` that twelve of them never have two values chosen, with no guard. An earlier one was right in all 16,844 test cases and its proof failed: it is wrong
  when two numbers are 329 or more apart.

## Agents that stop

Two scenes go further than those of the table: in `restarts` agents stop at random and begin again, and in `split` the network is cut in two at first. What an agent must still know is `State.disk`: what it promised and accepted, its number, and the value it was told of. A
proposer that begins again goes to its next number, because it no longer knows whether it asked for a value under the old one. The theorems cover this (`Event.restart`, `Inv.restart`).

| Agents in code | Runs | Consensus | A rule broken |
|---|---|---|---|
| stop at random, with their notes | 1,000 | 1,000 | 0 |
| stop at random, without notes | 1,000 | 926 | 913, and two values chosen in 5 |
| 12 processes, killed 106 times, that write and then answer | 20 | 20 | 0 |
| the same, killed 1,729 times | 20 | 0 | 0 |
| killed 1,677 times, that answer and then write | 20 | 0 | 4 |

The processes (`paxos-models killed 20`) get a real SIGKILL and keep their notes in an [`Ele.Journal`](../ele), which is proved to hold, after a crash in the middle of a write, what it held before or that and the new entry.

With a model inside (`brief`, five runs of each scene): SmolLM2 360M reaches consensus in all ten. Qwen3 4B as well, and Qwen3 1.7B in nine: in the tenth a value was chosen, and not everybody heard of it.

## A list of values

One value is rarely enough: programs that keep copies of something agree on a list of steps. With `list` in place of `run` the twelve agree on three values, one for each place of a list (Multi-Paxos; `PaxosModels/Log.lean`, `PaxosModels/LogRun.lean`).
The places share the first half of the protocol. One `PREPARE` asks for a promise in all places, a `PROMISE` reports what was accepted in each, and then a proposer needs only an `ACCEPT` for one place after the other. When a value is settled, the
proposer's program tells it `NEXT`.

| Agents in code, 100 orders each | one | late | three | down | restarts | split |
|---|---|---|---|---|---|---|
| turns for a list of three | 109 | 131 | 162 | 65 | 171 | 192 |
| turns for three runs for one value | 144 | 213 | 294 | 84 | 326 | 289 |

All of them end with the same full list. Agents that talk nonsense two times in five never have two values for one place behind the guard (300 runs, and a full list in 158). Without the guard it happened in 60 of 300.

@@RESULTS@@

## What is proved

For any numbers of proposers and acceptors (`PaxosModels/Proof.lean`, `PaxosModels/Progress.lean`; the axioms are Lean's usual three):

| Theorem | It says |
|---|---|
| `agreement` | in a run without a grave fault two values are never chosen, however messages are lost, late or repeated |
| `validity`, `news_true`, `stays` | a chosen value was proposed; an announced one was chosen; a chosen one stays chosen |
| `code_sound` | what the code answers is never a fault |
| `guard_sound`, `guarded_agreement` | behind the guard, agents that say anything at all never have two values chosen |
| `Inv.restart` | all of this also holds if agents stop and begin again with what they had written down |
| `said_right`, `net_agreement` | the network of 41 numbers answers as the protocol does, so it needs no guard |
| `Log.replay_on` | what a run on a list does at one place is a run for one value, so everything above holds for each place |
| `Log.agreement`, `Log.guarded_agreement`, `Log.same_list` | two values are never chosen for one place, with the guard whatever the agents say; and two agents that know a place know the same |
| `Log.code_passes` | what the code for a list answers is never a fault, in any run |
| `exchange_chooses` | a proposer that is not interrupted by others while it talks to a majority gets a value chosen |
| `lucky_chooses`, `runs_unlucky`, `unlucky_lt`, `surely` | with a random wait, the share of picks in which no round is free of interruption is the share for one round to the power *n*, and falls below every bound |

Paxos cannot promise progress without an assumption about time. Here it is the last row's: after a collision each proposer waits a random number of
slots. With three proposers and 20 slots, nobody is first by itself in 590 of 8,000 picks (7.4%) per round.

## How it is told

`paxos-models prompts STYLE` prints the prompt.

| Style | The model gets |
|---|---|
| `rules` | the rules, and its own conversation |
| `count` | and writes its count after each `WAIT` |
| `example` | and an example of a whole conversation |
| `notes`, `plain`, `think` | its notes with every message, and nothing of earlier turns; with `think`, 600 tokens to think first |
| `shown` | notes in which counting and comparing are done (`ENOUGH`, `HIGHER`), and an example of every kind of turn |
| `guarded` | the same, one prompt for all acceptors and one for all proposers, and the guard |
| `brief` | the message and then a note of a few words, such as `Promises: MAJORITY. Value: MANGO.`, an example of every kind of turn, and the guard |
| `brief-unguarded`, `rules-guarded`, `example-guarded` | the same as `brief` without the guard, and as `rules` and `example` with it |
| `brief-role`, `brief-event`, `brief-event-unguarded` | as `brief`, and the model can only write one of the messages on offer: those of its role, or the two that answer the event |

## On Kubernetes

`PaxosCluster` puts each agent in a pod of its own on a local cluster:

| Program | Its row | So it |
|---|---|---|
| `agent i` | `Serve "agent-i"`, `Service "model"` | can be called as itself, and can call the model. It cannot call another agent |
| `carrier` | `Service "agent-1"` to `Service "agent-12"` | brings the messages. It cannot call the model |
| `model` | `Serve "model"` and its weights | is [`lmproof-serve`](../lmproof-cluster), or a pretend model that answers from the text alone (`readAnswer`) |

Two things can go wrong there that cannot in one program:

- **A lost answer.** The carrier asks again, and the agent, which knows the turn's number, repeats its answer and does nothing twice.
- **A lost agent.** An agent's notes are in its memory. A pod that is started anew does not know what was promised, so it takes no part in a run that it did
  not see begin. To the others it is an acceptor that is down. (Notes on a disk are built for processes on one machine, above. For pods, Ele would need a drive that a program may write to.)

`check-cluster.sh` runs this with the pretend model, and again with an acceptor's pod deleted in the middle.

With SmolLM2 360M (Jan 2, 2027, kind on four processors, one run of each scene): consensus in all four, 279 turns in 15 minutes. In the scene with the late proposer
all nine acceptors first got their promise wrong, and nothing was sent. The proposer's timer rang, it tried again with a higher number, and then they
reported the first proposer's value, which stayed chosen.

The model server keeps the keys and values of the last two long prompts, so that the instruction is read once for all agents.

## Running it

```sh
../mlxproof/scripts/build-shim.sh && lake build
.lake/build/bin/paxos-models                                               # the checks that need no model
scripts/fetch.sh Qwen3-4B                                                  # into .lake/models
.lake/build/bin/paxos-models run out.jsonl brief one,late,three,down 5 Qwen3-4B=.lake/models/Qwen3-4B
.lake/build/bin/paxos-models list out.jsonl brief three 5 Qwen3-4B=.lake/models/Qwen3-4B   # a list of three values
.lake/build/bin/paxos-models judge out.jsonl

(cd ../ele && lake build ele-cluster) && (cd ../lmproof-cluster && lake build)   # and on a cluster: kind create cluster --name ele
./check-cluster.sh
MODEL=.lake/models/SmolLM2-360M MEMORY=3072 SEEDS=1 ./check-cluster.sh
```

The scenes: `one` proposer; a second one that comes `late`, after the first has fallen silent; all `three` at once; and one proposer with four acceptors `down`. Also `restarts` and `split`.

## Limits

- Each setting was run once to twenty times, with the likeliest token each time. The numbers show what fails, and are no fine ranking.
- The carrier loses no messages between agents that are up, but it reorders them. The theorems allow for loss and repetition too.
- A list has three places, fixed beforehand. Progress is proved for one value and only tested for a list.
