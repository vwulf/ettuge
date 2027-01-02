# paxos-models: small language models that are told Paxos in words

Twelve agents have to agree on one value. Each agent is a small language model that was told the [Paxos](https://lamport.azurewebsites.net/pubs/paxos-simple.pdf)
protocol in its prompt: three propose, nine accept, and five acceptors are a majority. A carrier brings the messages one at a time in a random
order, and a judge written in Lean checks every answer. The protocol, the judge and the proofs are in the same package, so what is counted as a
mistake is what the theorems need not to happen.

## What came out

ROWS

Three things decide whether a model gets there:

1. **Memory and counting.** With the rules alone, models forget what they promised and count promises wrongly. If the agent's own program keeps notes,
   the model has one decision to make per message.
2. **Clear words.** Qwen3 4B, with notes and time to think, gets 43 of 45 single turns right, and 30 without the time to think.
3. **A guard for safety.** The program holds back an answer that breaks a promise. Then two values are never chosen, whatever the model says. That is proved
   (`guarded_agreement`), and the model decides only whether there is progress.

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

CLUSTER

The model server keeps the keys and values of the last two long prompts, so that the instruction is read once for all agents.

## Running it

```sh
../mlxproof/scripts/build-shim.sh && lake build
.lake/build/bin/paxos-models                                               # the checks that need no model
scripts/fetch.sh Qwen3-4B                                                  # into .lake/models
.lake/build/bin/paxos-models run out.jsonl guarded one,late,three,down 5 Qwen3-4B=.lake/models/Qwen3-4B
.lake/build/bin/paxos-models judge out.jsonl

(cd ../ele && lake build ele-cluster) && (cd ../lmproof-cluster && lake build)   # and on a cluster: kind create cluster --name ele
./check-cluster.sh
MODEL=.lake/models/SmolLM2-1.7B SCENES=one SEEDS=1 ./check-cluster.sh
```

The scenes: `one` proposer; a second one that comes `late`, after the first has fallen silent; all `three` at once; and one proposer with four acceptors `down`.

## Limits

- Each setting was run a few times to twenty times, with the likeliest token each time. The numbers show what fails, and are no fine ranking.
- The carrier loses no messages between agents that are up, but it reorders them. The theorems allow for loss and repetition too.
- One value is agreed on, and not a log of them.
