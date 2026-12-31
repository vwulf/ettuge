# lmproof-experts: a mixture of experts larger than memory

A mixture-of-experts model keeps most of its weights in experts, and each token uses only a
few of them. Here the experts stay on the SSD, in the files that the model came in. When a
token needs one it is read, and a pool keeps as many as there is room for. The text is the same,
bit for bit, however large the pool is, and that is proved.

```lean
let M ← Model.open "path/to/OLMoE" (uncached := true)   -- reads all but the experts
let plan : Plan := { window := 4 }                       -- up to 4 reads at a time
let (S, reads) ← M.source plan.inflight
-- 512 experts in memory, the least recently used goes first:
let (text, pool) ← generateM S 512 .lru plan M.config M.weights [prompt] 48 {}
```

It runs OLMoE and Mixtral checkpoints from Hugging Face, on the CPU, in float64, one text at a
time.

## The parts

| Part | Where |
|---|---|
| The model, with the experts in memory (`forward`) or asked for (`forwardM`) | `LMProofExperts.Model` |
| The proofs | `LMProofExperts.Exact` |
| The model's files as a source of experts | `LMProofExperts.Files`, on `Ele.RandomAccess` and `Ele.Ahead` |
| The pool: `cap` experts, and any rule for what to keep | `Cache.through`, in [Ele](../ele) |
| Matrices as the file has them, 2 bytes a number for OLMoE | `LMProofExperts.Packed`, `c/experts_math.c` |

In each layer the router says which experts the rows need. They are fetched one after another,
each is run once on all rows that want it, and then it may leave. So a long prompt needs no
more memory for experts than one token does. `Plan` says what is fetched before it is asked
for: `window` experts of the present layer, and `guess` of the next one, whose router is asked
about the row before this layer's experts have changed it.

## What is proved

Core Lean, no axioms beyond its three, and no law of `Float`.

* **Memory changes no answer** (`forwardM_eq`, `generateM_eq`): for a source that gives the right
  expert for each name, the rows, the KV cache and the text are those of the model with every
  expert in memory. This holds for any pool size, any rule for what to keep, and any guesses.
* **Two runs with different memories write the same text** (`generate_same`).
* **The pool never has more than `cap` experts** (`generateM_eq`). What is on its way comes on
  top: at most `window + 2 * guess`, and the one that is being run.
* **With every expert in memory it is lmproof's layer** (`mixture_eq_layer`), for models that divide the
  chosen weights by their sum, as Mixtral does.

Tested, not proved (`lmproof-experts-check`, in CI on small random models): that the files are such a
source, also with other threads reading; that a prompt fed in pieces or token by token gives
`Moe.logits`; that the C equals its definitions. A file cut short is refused. The format has
no checksums, so a changed number would not be noticed.

## OLMoE-1B-7B

16 layers of 64 experts, 8 of them per layer for each token. An expert is 12.6 MB, all 1,024
are 12.9 GB, and the rest is 1 GB. Against PyTorch in float64, on 64 tokens, with 64 experts in the pool:
the same likeliest tokens, logits within 6e-15 (relative).

A prompt of 128 tokens, then 48 more, with `window := 4` and the least recently used expert going
first. Dec 31 2026, a cloud machine with 4 cores, reading past the system's cache:

| Pool | Experts already there | Read per token | Waiting for the drive | Per token | Peak memory |
|---|---|---|---|---|---|
| 64 (0.8 GB) | 0% | 1.61 GB | 320 ms | 942 ms | 2.3 GB |
| 128 (1.6 GB) | 34% | 1.06 GB | 262 ms | 876 ms | 3.1 GB |
| 256 (3.2 GB) | 55% | 0.72 GB | 129 ms | 750 ms | 4.8 GB |
| 512 (6.4 GB) | 84% | 0.26 GB | 51 ms | 679 ms | 8.2 GB |
| 768 (9.7 GB) | 95% | 0.08 GB | 18 ms | 650 ms | 11.6 GB |

All of them wrote the same text. One run each, so differences of a few percent mean nothing.

* A token uses 128 experts. A pool smaller than that finds nothing when the least recently used
  goes first, since each layer pushes out what the next token's same layer would want.
* Reading 4 at a time instead of one cut the waiting from 157 to 51 ms per token (pool of 512).
* Keeping the most used instead of the last used: 86% instead of 84% (pool of 512).
* Guessing 8 of the next layer's experts cut the waiting from 129 to 102 ms (pool of 256) and read
  17% more.
* The prompt is the weak spot: 128 tokens touch nearly every expert, so all 12.4 GB were read,
  whatever the pool.

The arithmetic here takes about 630 ms per token on one core, so the drive matters less than it
would with a GPU.

```sh
scripts/fetch-olmoe.sh                              # 13.8 GB, pinned, SHA-256 checked
lake exe lmproof-experts-check --olmoe              # against test/olmoe.safetensors
lake exe lmproof-experts-check --run 512 lru 4 0 128 48
```

`scripts/make-olmoe-fixtures.py` made the fixture.

## Not done

* The Mac's GPU, and weights of 4 bits. Both are needed before a model that is really larger
  than the machine is worth running.
* Qwen's mixtures of experts, which mix two kinds of attention.
* Reading a prompt in pieces large enough that each expert is read only once: `prefill` takes any
  pieces, but the KV cache and rows of the whole piece have to fit.
