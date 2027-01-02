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
| SmolLM2 1.7B | 0 | 0 | 0 | 0 | - | PENDING17 |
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

With `brief` the program does most of the protocol, and what is left to the model is to choose the right message and to copy a number and a value into it. A
program that only reads the text does that without a mistake (`readAnswer`). So this shows how little can be left to such a model, and not that it understands Paxos.

## What is proved

For any numbers of proposers and acceptors (`PaxosModels/Proof.lean`, `PaxosModels/Progress.lean`; the axioms are Lean's usual three):

| Theorem | It says |
|---|---|
| `agreement` | in a run without a grave fault two values are never chosen, however messages are lost, late or repeated |
| `validity`, `news_true`, `stays` | a chosen value was proposed; an announced one was chosen; a chosen one stays chosen |
| `code_sound` | what the code answers is never a fault |
| `guard_sound`, `guarded_agreement` | behind the guard, agents that say anything at all never have two values chosen |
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
  not see begin. To the others it is an acceptor that is down. (Keeping the notes on a disk would let it go on; that is not built.)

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
.lake/build/bin/paxos-models judge out.jsonl

(cd ../ele && lake build ele-cluster) && (cd ../lmproof-cluster && lake build)   # and on a cluster: kind create cluster --name ele
./check-cluster.sh
MODEL=.lake/models/SmolLM2-360M MEMORY=3072 SEEDS=1 ./check-cluster.sh
```

The scenes: `one` proposer; a second one that comes `late`, after the first has fallen silent; all `three` at once; and one proposer with four acceptors `down`.

## Limits

- Each setting was run once to twenty times, with the likeliest token each time. The numbers show what fails, and are no fine ranking.
- The carrier loses no messages between agents that are up, but it reorders them. The theorems allow for loss and repetition too.
- One value is agreed on, and not a log of them.
