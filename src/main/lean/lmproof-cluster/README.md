# lmproof-cluster: small models that share a cluster

Three programs on a local Kubernetes, each an [Ele](../ele) program that may touch what its type says and nothing else:

| Program | Its row | So it |
|---|---|---|
| `serve` | `Serve "model"`, `Talker "smollm2"` | is the model server: SmolLM2-135M, run from Lean on [MLX](../mlxproof). It is shown its weights, can be called on one port, and can call nobody |
| `ask-wiki` | `Dataset "wiki"`, `Service "model"` | answers questions from 2,067 passages of Wikipedia. It reaches the model and nobody else |
| `ask-site` | `Dataset "site"`, `Service "model"` | the same from this site's pages |

(`Async`, `Console`, a clock, logs and random numbers are left out of the table.)

A question goes through Ele's keyword search, the model reads the best passage, and the answer comes with its source and a
sentence quoted from there ([`EleAi.Lookup`](../ele/EleAi/Lookup.lean)). If no passage fits, the program says so and the model is not asked:

```json
{"by":"site","question":"How many of the 114 printed values does the decoder script match?","answer":"The decoder script matches 111 values, …","source":"pl/katapayadi-phrases.md","quote":"A decoder script, run over all 186 rows, matches 111 of the 114 values the sources print; …"}
{"by":"wiki","question":"How many of the 114 printed values does the decoder script match?","nothing":true}
```

## What was checked

`check.sh` runs all of it on a [kind](https://kind.sigs.k8s.io) cluster, and so does `lmproof-cluster-check.yml` on every change:

- each of the two sees its own collection only, though both lie on one drive;
- their handlers try another service, the node's API server and kubelet, the cluster's own server and its name server, and reach
  none of them, only the model; the model's handlers try the same and reach nobody;
- each answers more of its own questions than the other does;
- when the model's only copy is deleted in the middle, a new one takes over, the calls are tried again, and every answer is the same
  as before.

That last check found a fault. A call made at the wrong moment went to the copy that was gone, and waited a minute for a connection.
Ele's `Http` now gives a server ten seconds to accept one.

What the types and the packet filter prove, and what is trusted, is in [Ele's README](../ele/README.md#on-a-cluster-elekeep-elecluster).

## How good the answers are

All 319 questions of the [retrieval test](../retrieval-test), asked of both programs (on one machine without a cluster, Jan 1, 2027):

| Questions | `ask-wiki`: right, wrong, nothing fits | `ask-site`: right, wrong, nothing fits |
|---|---|---|
| Wikipedia (199) | 73, 63, 63 | 0, 6, 193 |
| this site's pages (60) | 0, 10, 50 | 25, 14, 21 |
| the same 60, reworded | 0, 12, 48 | 4, 17, 39 |

So neither program can answer the other's questions, and it mostly says so. But of its own, the smallest SmolLM2 gets nearly as many wrong as
right: the quote is always in the passage, and the model misreads it. This shows what the cluster does, not a good answerer.
The [360M and 1.7B models](../retrieval-test) read better, and a [second reader](../lmproof-search) catches more of what does not fit. Neither was tried here.

A passage counts as fitting from a keyword score of 12.5. That lies between the scores of a program's own questions and those of the other's, and
was chosen by looking at these same questions, so others may fare worse.

## Running it

On Linux, with Docker, kind and kubectl. `libopenblas0-pthread` (Debian, Ubuntu) makes MLX about ten times as fast there, and is packed into the
server's image if it is installed when this is built.

```sh
../mlxproof/scripts/build-shim.sh && lake build && (cd ../ele && lake build ele-cluster)
(cd ../retrieval-test && scripts/fetch.sh 135M && scripts/fetch.sh questions)      # and its README's `items`
kind create cluster --name ele
PAGES=../retrieval-test/.lake/retrieval/pages ./check.sh
```

Without a cluster, also on a Mac, where the model runs on the GPU:

```sh
B=.lake/build/bin; D=.lake/cluster; M=../retrieval-test/.lake/retrieval
$B/lmproof-ask make-wiki $M/squad.json $D/wiki && $B/lmproof-ask make-site ../../md $D/site
$B/lmproof-serve here $M/135M 8080 &                                               # http://127.0.0.1:8080/v1, for any client
$B/lmproof-ask here $D/wiki 127.0.0.1:8080 "How much windblown dust leaves the Sahara each year?"
```

## Limits

- One machine and a processor, no GPU: kind's nodes are containers, and a Mac's GPU is not seen in them.
- Callers take turns, a token each, so two at once take as long as one after the other. Reading several texts in one step
  ([Ele's batching](../ele/README.md#serving-many-texts-from-one-memory)) is not joined to this server.
- The likeliest token each time: a request for a temperature is refused. A text and its answer may be 2,048 tokens long.
- The server does not ask who is calling. Anything in the cluster that is not held back itself can call it.
- The two programs cannot call each other, and nothing of one caller's text is kept for another, by reading the code. That is not proved.
