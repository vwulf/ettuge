# lmproof-kv: a KV cache on an SSD, in parts that can be swapped

A decoder keeps every past token's keys and values, and that cache outgrows memory
before anything else does. This package moves the finished part of it to a file and
loads back only the blocks that a layer needs. The model, its kernels and its
weights are [`lmproof`](../lmproof)'s, unchanged.

It is meant for trying ideas, so each decision is an argument of the decoder:

| Part | Choices so far | Where |
|---|---|---|
| **Model** (`Net`): how a token enters a layer and how it leaves | `plain` (SmolLM2 and the like), `Latent.net` (DeepSeek's latent attention) | `LMProofKv.Decode`, `LMProofKv.Latent` |
| **Policy**: which layers' rows are kept for finished chunks, and which layer reads them | `each` and `perLayer` (the ordinary cache), `lastKV` ([LastKV](https://zefancai.com/en/blog/lastkv/): one layer's rows for all), `shared g` (one per `g` layers) | `LMProofKv.Decode` |
| **Index**: what stays in memory about each block | its box, always; and with `Policy.rounded`, its keys at 4 bits a number | `LMProofKv.Index`, `LMProofKv.Rounded` |
| **Picker**: which blocks to load for a query | `all`, `none`, `first n`, `recent n`, `topBox n`, `topMid n`, `topRow n` (by the rounded keys), any of these joined with `or`; and `exactTop k`, which reads before it decides | `LMProofKv.Index`, `LMProofKv.Rounded` |
| **Store**: where blocks are | `memStore` (arrays), `Disk.store` (a file) | `LMProofKv.Store`; `LMProofKv.Disk`, on `Ele.RandomAccess` |
| **Pool**: which blocks stay in memory | `pooled cap keep S` around any store `S`; `keep` is `lru`, `lfu`, `fifo` or your own | `LMProofKv.Pool`, on `Ele.Cache` |
| **Reading ahead**: what is loaded before it is needed | `inflight` blocks at a time, on other threads; `ahead` layers early | `LMProofKv.Disk`, on `Ele.Ahead`; `Policy.ahead` |

```lean
-- The ordinary cache, and each head's two blocks with the best row by 4-bit keys:
let p := (Policy.perLayer c 32 16).rounded c
let pick := (((Choice.first 1).or (.recent 2)).or (.topRow 2)).picker
-- LastKV, chunks of 32 tokens in blocks of 16 rows, on disk, loading the first
-- block, the last two, and each head's best block by the middle of its box:
let p := Policy.lastKV c 32 16
let pick := (((Choice.first 1).or (.recent 2)).or (.topMid 1)).picker
let disk ← Disk.create "session.kv" (Disk.layoutOf c p weights)
let ((logits, state), disk) ← (prefill c p Disk.store pick weights tokens).run disk
-- The same with 256 blocks kept in memory, 64 read at a time, two layers early:
let p := { p with ahead := 2 }
let disk ← Disk.create "session.kv" (Disk.layoutOf c p weights) (inflight := 64)
let store := pooled 256 Keep.lru Disk.store
let ((logits, state), pool) ← (prefill c p store pick weights tokens).run { inner := disk }
```

The file, the pool and reading ahead are [Ele](../ele)'s: nothing in them is about models.

The open chunk stays in memory for every layer. When it fills, its rows are cut into
blocks and appended to the store. For each block the index keeps a **box**: the
smallest and the largest value of every key column. From a box and a query comes an
upper bound on the score of any row in the block. The index and the bound are
[HorizonKV](https://github.com/ashhart/HKV)'s idea (MIT; no code copied). A layer's
query has to exist before its blocks can be picked, so decoding goes layer by layer,
and attention is lmproof's own `attendRow`, over fewer rows.

The next layer's query does not exist yet, so what it will need can only be guessed.
`ahead` guesses that a layer will pick what it picked for the last token. A picker also
tells the store all its picks before it reads the first, so those load side by side.
Both are hints: a store may ignore them, and a wrong one costs a read.

## Latent attention: a smaller row

DeepSeek's multi-head latent attention makes all heads' keys and values from one short row
per token. `LMProof.MlaDecode` decodes from those rows alone, and `Latent.net` puts them on
the disk:

```lean
let N := Latent.net c weights        -- weights by Hugging Face name
let p := Policy.each c.nLayers 32 16
let disk ← Disk.create "session.kv" (Latent.layoutOf c p weights)
let ((logits, state), disk) ← (N.prefill p Disk.store Choice.all.picker tokens).run disk
```

A stored key row is the token's compressed row, and there are no value rows: values come
from the latent of the weighted sum, after attention. For DeepSeek-V3's shape that is 576
numbers per token and layer. Every head's keys and values would be 40,960, 71 times as many,
so a block of 16 rows is 74 kB here instead of 5.2 MB. Both are counted at 64 bits from the published
configuration; that model was not run.

The pickers need no change. A picker sees `nHeads` queries, folded through `W_UK`, over one
key row that all heads share, and the dot product it ranks by is the one attention uses.
The heads share the index as well: `Latent.rounded` keeps one 4-bit copy of each row. How well
pickers choose here is **not measured**: the only checkpoint in the tests has random weights.

## What is proved

Core Lean, no axioms beyond its three.

* **Loading every block is decoding in memory, bit for bit** (`prefill_perLayer`,
  `prefill_lastKV`), for any store that returns what was appended, and any weights,
  tokens, chunk and block size. With lmproof's theorems, the logits are then those of
  the whole forward pass (`prefill_perLayer_logits`, `prefill_lastKV_logits`).
* **The same for any decoder** (`Net.prefill_all`) whose rows are as wide as it says: loading
  every block is its ordinary cache in memory. For latent attention that gives the whole
  absorbed forward pass, bit for bit (`Latent.prefill_all_logits`).
* **A box's bound holds** (`score_le_bound`): no row of the block scores above it.
* **`exactTop k` never drops a true top match** (`exactTop_sound`): a row in a block
  that was not loaded is matched or beaten by `k` rows that were, for every head.
* **The index is right** (`Net.prefill_index`): after any prompt, with any policy and any
  picker that only reads, it has the box of every stored block, and its rounded keys if
  the policy keeps them. That `topRow` picks *well* is measured, not proved.
* **Where the blocks come from changes no answer** (`Net.prefill_same`): two lawful stores,
  the same `Choice` or `exactTop`, and any two values of `ahead` give the same logits
  and the same state, bit for bit.
* **One pass over many tokens is one token at a time** (`Batch.forward_exact`), for texts
  mixed in any way, bit for bit; and speculative decoding on top of it is greedy decoding
  (`Batch.generate_eq`, [below](#guessing-ahead-speculative-decoding)), or with sampling gives
  every output the same probability (`Batch.sample_mean`).
* **A pool over a lawful store is a lawful store** (`pooled_lawful`), whatever its size
  and its rule for what to keep. So all of the above holds with a pool. It never has
  more than `cap` blocks (`pooled_size`).

The two theorems about scores need the order of numbers, and hold in any arithmetic
that rounds monotonically: they use no associativity. IEEE arithmetic without NaNs is
such an arithmetic, but Lean's `Float` is opaque, so for `Float` that step is an
argument plus a test. It depends on adding the terms in the same order as the score
does. The usual way to write the bound, positive part and negative part summed apart,
fell below a score in 2,144 of 19,200 random `Float` blocks (by rounding only); the
one here in none.

What is *not* true is that a fixed number of blocks chosen by their bounds holds the
best row: a wide box can outrank it. `LMProofKv.Examples` has a case.

## What is tested

`lake exe lmproof-kv-check` (27 s; the last row needs `../lmproof/scripts/fetch-tinydeepseek.sh`, 20 MB):

| Check | Result |
|---|---|
| every block loaded, on disk and in arrays, against `Decode.prefill` and `LastKV.prefill`: 3 models, 3 seeds, 6 chunk and block sizes | equal, bit for bit |
| `exactTop 1` and `exactTop 4` against a scan of all rows, 160 heads each | none missed; it read 76% and 91% of the blocks |
| `topBox 2` on the same heads | 48 and 90 of 160 miss one of the best rows |
| resuming: the file whole, cut at 60 places, and with one byte changed at 60 places | starts at the last good chunk; same logits, bit for bit, with picks by box and by rounded keys |
| a block damaged while the store is open | the read fails |
| a pool of 0 to 100 blocks with each rule, 0 to 64 reads ahead, 0 to 3 layers early, 4 pickers, on disk: 600 runs | equal the store in memory, bit for bit |
| a damaged block that was read ahead | the read that asks for it fails |
| the checksum, the conversion of numbers and the decoder's inner loops, which run as C | equal their Lean definitions, bit for bit |
| three texts cut into pieces at random, several in one pass, on 4 models | the logits of one token at a time, bit for bit |
| speculative decoding on 4 models, with drafting models good and bad, `lookup` and nonsense, 0 to 9 guesses a round: 640 runs | the tokens of greedy decoding; both caches as one token at a time leaves them, bit for bit |
| speculative decoding with sampling, all draws of six tiny models counted out: 36 cases | every output has exactly the probability it has when the model draws alone |
| the same with the real weights and the generator, 2 × 20,000 runs | the counts fit the exact probabilities (chi-square) |
| a cache handed over as bytes, in pieces of 1, 7 and 64 rows | equal, and so are the logits after it, bit for bit |
| the paged engine on 4 models: every lookup and order, 7 sizes of block and memory, requests that come meanwhile: 336 runs of 8 requests, with 2,539 pauses | the tokens of greedy decoding, each time |
| writing to shared blocks, copying them and attention over them, which run as C | equal their Lean definitions, bit for bit |
| finding the `n` largest in one pass | the same as sorting, also among equals |
| rounding the keys and scoring them, which run as C, also with NaNs, infinities and too few bytes | equal their Lean definitions, bit for bit; no entry off by more than half a step |
| another prompt; another model | keeps the chunks they share; refused |
| latent attention, every block loaded, against the absorbed forward pass: 12 random models, dense and MoE, 4 chunk and block sizes, on disk | equal, bit for bit; the file has the compressed rows and nothing else |
| latent attention with 4 pickers, pools and reading ahead, on disk: 72 runs | equal the store in memory, bit for bit |
| latent attention resumed from 30 cuts and 30 changed bytes | starts at the last good chunk; same logits, bit for bit |
| yujiepan/deepseek-v3.1-tiny-random (random weights), 40 tokens on disk | equal the absorbed forward pass, bit for bit; 370 kB, against 820 kB with every head's keys and values |

## Pickers on a real model

`lake exe lmproof-kv-check --smol PICKER 384` runs SmolLM2-135M (fetched by
`../lmproof/scripts/fetch-smollm2.sh`) over the start of `lean-stack-why.md`, with
the ordinary per-layer policy, chunks of 32 and blocks of 16. The loss is over the last
256 tokens, and "agrees" is how often the most likely next token is the one that the
full cache gives:

| Picker | Blocks read | Loss | Agrees |
|---|---|---|---|
| all | 100% | 3.58 | 256 of 256 |
| none (only the open chunk) | 0% | 4.73 | 131 |
| ends: the first block and the last two | 20% | 3.86 | 206 |
| the first block and the last eight | 59% | 3.75 | 233 |
| ends, and each head's best block by its bound (`topBox 1`) | 25% | 3.78 | 216 |
| ends, and each head's best by its middle (`topMid 1`) | 27% | 3.69 | 227 |
| ends, and both | 30% | 3.66 | 233 |
| ends, and each head's best by 4-bit keys (`topRow 1`) | 24% | 3.72 | 221 |
| ends, and `topRow 2` | 37% | 3.63 | 241 |
| ends, and `exactTop 1` | 100% | 3.58 | 256 |

This is one page and a short context (at most 24 blocks per layer), so it shows that
the parts work on a real model, not which picker is best. For recall over long
contexts see the next section. Two things stand out all the same.

**Choosing by content beats taking the most recent.** "Ends, and both" reads half as many blocks as "the last eight" does, for a lower loss.

**The exact guarantee prunes nothing here.** With blocks of 16, `exactTop 1` read
every block: over 64 columns the box is so wide that no bound falls below the best
score. Smaller blocks have tighter boxes and a larger index (a run of 200 tokens,
counted over the last 72):

| Rows per block | Blocks read by `exactTop 1` | Index in memory, against the file |
|---|---|---|
| 16 | 100% (the run above) | 1/16 |
| 8 | 99% | 1/8 |
| 4 | 86% | 1/4 |
| 2 | 34% | 1/2 |

So boxes over raw key columns are not enough for a search that is both exact and
cheap. HorizonKV uses the bound to rank blocks and loads a fixed number of them.

For the first table the boxes took 2.2 MB in memory, for 35 MB on disk, and the 4-bit keys
1.2 MB more. On this short page the 4-bit keys are no better than the boxes. With 1,024
tokens of the same text they are, over the last 896:

| Picker | Blocks read | Loss |
|---|---|---|
| all | 100% | 3.41 |
| ends, and `topBox 1` and `topMid 1` | 16% | 3.70 |
| ends, and `topRow 1` | 11% | 3.60 |
| ends, and `topRow 2` | 19% | 3.49 |

## How long decoding waits for the disk

`lmproof-kv-replay` makes the store calls of a recorded run again, with a wait in place
of the model's arithmetic, so the same picks can be timed for a model of any speed:

```
gunzip -c traces/smollm2-ends-box1-mid1-1024.txt.gz > run.trace
# or record it again: lmproof-kv-check --smol ends+box1+mid1 1024 16 run.trace   (2 minutes)
lmproof-kv-replay run.trace compute=667 inflight=128 ahead=2 cap=512
```

The trace is SmolLM2-135M with the picker "ends, and both", 1,024 tokens. Over the last
192, a token reads 193 of up to 1,860 stored blocks, of 49 kB each (9.5 MB). An 8B
model's block with 8-bit numbers would be about 33 kB. Times are the median of three
runs, in ms per token:

| | MacBook Air, 20 ms model | MacBook Air, 5 ms | Cloud, 20 ms | Cloud, 5 ms |
|---|---|---|---|---|
| one block at a time | 50.1 | 35.5 | 38.9 | 23.1 |
| a layer's blocks side by side | 33.5 | 18.1 | 32.6 | 17.1 |
| and two layers early | 26.0 | 11.4 | 26.9 | 11.1 |
| and 256 blocks (13 MB) in memory | 25.2 | 9.7 | 25.4 | 9.5 |
| and 512 blocks (25 MB) in memory | 22.7 | 7.5 | 22.8 | 7.3 |

**Reading blocks as they are asked for is too slow.** On the laptop a 20 ms model then
takes two and a half times as long. With everything on, and a quarter of the 94 MB file
in memory, the disk adds 13% to a 20 ms token and 50% to a 5 ms one.

**The pool does most of it, once it holds one token's picks.** Layers read in a circle,
so a pool that keeps the last used and is smaller than one round has just dropped
whatever comes next: 128 blocks answered 0% of the reads, 192 answered 35%, 256 81% and
512 93%. Keeping the most used instead got 26% out of 128 blocks, but less than the last
used at 256 (40%).

**Then reading ahead has little left to do.** Of a layer's picks, 77% are what it picked
for the last token, and those are in the pool already. At 256 blocks and 20 ms the plain
pool took 27.1 ms on the laptop and the one with reading ahead 25.2; in the cloud, 25.0
and 25.4. A guess about the *new* picks is
what is missing.

**Picking has to come first.** Loading all blocks, 1,830 a token, adds 277 ms one at a
time and 88 ms with reading ahead on the laptop, and 163 and 53 ms in the cloud.

The laptop is an M1 with 16 GB, its own SSD and `F_NOCACHE`: 450 MB/s for one 53 kB
read at a time and 2.5 GB/s for sixteen. During the replay the drive showed 229 to 265
MB/s, so the reads were not answered from memory. Another program used about one of its
eight cores throughout. The cloud container has four cores and a virtual disk: 700 MB/s
and 2.2 GB/s. Its reads go past Linux's cache (`O_DIRECT`), but the host may have one of
its own.

The file is small, so a longer context could find less of what it needs in a pool of the
same share. The replay loads a block into memory and stops there: it does not copy it to
a GPU. With the file in the system's cache, the same reads one at a time add 4 ms a
token on either machine: that is the checksum, the copying and the bookkeeping.

**Picking by 4-bit keys costs a little more reading here.** The same replay of a run with
`topRow 2` (`--smol ends+row2 1024`), next to "ends, and both", both on the cloud machine
in a later session, one run each:

| 20 ms model | Ends, and both | `topRow 2` |
|---|---|---|
| blocks a token | 186 | 216 |
| picked for the last token too | 77% | 69% |
| one block at a time | 37.9 ms | 41.1 ms |
| side by side and two layers early | 26.8 | 31.0 |
| and 512 blocks in memory | 22.4 | 24.3 |

**The picking itself is not in these times.** `lmproof-kv-check --pick 250` times it alone,
for as many blocks as 4,000 tokens fill in each of 30 layers. On one core of that machine
`topRow 2` takes 8.5 to 10 ms a token, nearly all of it to compare the query with every
rounded row, in C. By boxes, in Lean, it takes 27 to 36 ms. The time grows with the length
of the text: 2.2 ms at 1,000 tokens. It was 21 ms at first. Half of that went to sorting all
blocks to find two, where one pass will do. Sharing a layer's work between 2 or 4 tasks
gained nothing, since one layer takes only 0.3 ms.

## Recall: which pickers find a hidden fact

`lmproof-kv-recall SEED` hides eight made-up facts ("Captain Marlow was born in Lima.")
in 4,000 tokens of prose, one in each eighth, and asks SmolLM2-135M for each: once in
the fact's own words, once reworded. An answer counts if every token of it is the
model's most likely next one. These are four texts, so 32 facts. The text was read with
the full cache, and only the question used the picker. "Ends" is the first block and
the last two, and all pickers below load those too.

| Picker | Same words | Reworded | Blocks loaded | Index, against a cache of 8-bit numbers |
|---|---|---|---|---|
| the full cache | 32 of 32 | 11 of 32 | 100% | |
| ends alone | 1 | 1 | 1% | |
| the last eight | 2 | 2 | 4% | |
| boxes: each head's best by bound and by middle | 4 | 2 | 4% | 1/16 |
| boxes: best two of each | 10 | 3 | 6% | 1/16 |
| boxes: best 8 by middle | 16 | 7 | 13% | 1/16 |
| boxes: best 16 by middle | 24 | 9 | 23% | 1/16 |
| **each head's two blocks with the best row** (reads everything to choose) | 32 | 12 | 4% | |
| the same, keys rounded to 4 bits (`topRow 2`) | 32 | 11 | 4% | 1/4 |
| the same, 2 bits | 26 | 8 | 7% | 1/8 |
| the same, 1 bit | 7 | 4 | 7% | 1/16 |
| ends and the fact's own blocks | 30 | 16 | 2% | |

**Few blocks are enough.** With a perfect choice, 4% of the blocks answer as many
questions as the whole cache does.

**Boxes choose the wrong ones.** A box spans 16 rows, and the rotation that encodes
position turns every key by a different angle, which is a likely reason why the boxes
are wide (it was not tested apart). Loading six times as many blocks still finds only
three facts in four.

**Coarse copies of the keys choose well.** Keys rounded to 4 bits pick as well as exact
ones. With its steps, that index is 28% of a cache of 8-bit numbers (36 bytes for each 64
keys, and nothing for the values), over four times what boxes of 8-bit numbers would
take. An index as small as those, at 1 bit, does no better than they do.

It also holds when the picker is used for the whole text, not only for the question
(`stream=PICKER`):

| Picker, for text and question | Same words | Reworded | Blocks loaded |
|---|---|---|---|
| each head's two best, 4-bit keys | 32 of 32 | 10 of 32 | 4% |
| boxes: best 8 by middle | 16 | 7 | 13% |
| boxes: best two by bound and by middle | 8 | 2 | 6% |

What this does not show: one model (larger ones follow), made-up facts, four overlapping stretches of
the same two essays, and differences of a few facts are within chance. The reworded
questions are hard for this model even with its full cache. The 4-bit rows are the
store's own index (`LMProofKv.Rounded`); 1 and 2 bits are simulated with rounded floats
in `Recall.lean`. It saves reads, not arithmetic, since every query is still compared with
every rounded key.

### Larger models

`scripts/recall.py` is the same test in PyTorch with 32-bit floats, for models that do not
fit in memory as Lean's 64-bit ones. It takes its texts and questions from
`lmproof-kv-recall SEED text=FILE`. It is also a check on the Lean side: for SmolLM2-135M,
with nine pickers and all four texts, the two find the same number of facts. In every
other respect the setting is the one above: 32 facts, about 4,000 tokens, the full cache
for the text and the picker for the question. Each cell has the facts found when asked in
the same words, those found when asked reworded, and the share of blocks loaded:

| Picker | 135M (9 heads) | 360M (15 heads) | 1.7B (32 heads) |
|---|---|---|---|
| the full cache | 32, 11 | 32, 19 | 32, 23 |
| ends alone | 1, 1 (1%) | 1, 2 (1%) | 2, 0 (1%) |
| boxes: best two by bound and by middle | 10, 3 (6%) | 14, 4 (7%) | 20, 14 (13%) |
| boxes: best 8 by middle | 16, 7 (13%) | 26, 11 (16%) | 27, 18 (27%) |
| boxes: best 16 by middle | 24, 9 (23%) | 31, 12 (29%) | 32, 25 (45%) |
| exact keys, best 2 | 32, 12 (4%) | 27, 8 (4%) | 32, 17 (7%) |
| 4-bit keys, best 1 | 28, 9 (2%) | 15, 4 (2%) | 31, 15 (3%) |
| 4-bit keys, best 2 (`topRow 2`) | 32, 11 (4%) | 27, 9 (5%) | 32, 17 (8%) |
| 4-bit keys, best 4 | 32, 11 (7%) | 31, 12 (9%) | 32, 21 (15%) |
| 4-bit keys, best 8 | 32, 11 (13%) | 32, 14 (18%) | 32, 22 (29%) |

**4 bits are still enough.** They find as many facts as exact keys do, within two, on all
three models.

**Two blocks a head are not always.** The 360M model misses 5 of 32 with them, and needs
four to eight. The larger models answer more of the reworded questions, so those now show
a loss too: with two blocks a head, 17 where the full cache has 23.

**Boxes need several times the reading for the same facts**, and catch up once they may
load a third to a half of the blocks.

**More heads load more.** The heads of a layer choose different blocks, and a block has the
rows of all heads. So the 1.7B model loads 8% where the small one loads 4%.

**Loading each head's rows apart does not help.** With `+apart` the script stores a block in
one part per key head, and a head sees only the parts that it, or a query head that shares
its keys, picked. The share loaded falls, but so do the facts found (4-bit keys):

| Blocks a head | 135M, whole | 135M, apart | 360M, whole | 360M, apart | 1.7B, whole | 1.7B, apart |
|---|---|---|---|---|---|---|
| 1 | 28, 9 (2.0%) | 27, 9 (1.6%) | 15, 4 (2.4%) | 12, 3 (1.5%) | 31, 15 (2.7%) | 21, 5 (1.3%) |
| 2 | 32, 11 (3.9%) | 30, 10 (2.3%) | 27, 9 (4.7%) | 22, 5 (2.2%) | 32, 17 (7.6%) | 24, 9 (1.6%) |
| 4 | 32, 11 (7.3%) | 32, 11 (3.8%) | 31, 12 (8.7%) | 26, 7 (3.6%) | 32, 21 (15.1%) | 27, 10 (2.4%) |
| 8 | 32, 11 (13.3%) | 32, 11 (6.7%) | 32, 14 (17.8%) | 29, 10 (6.5%) | 32, 22 (29.1%) | 32, 11 (3.8%) |
| 16 | | 32, 11 (12.2%) | | 32, 13 (12.3%) | | 32, 15 (6.9%) |

For the same share loaded, whole blocks find about as many facts, and more of the reworded
ones on the 1.7B model: 15 from 2.7%, where parts need 6.9%. So the blocks that other heads
picked are of use to a head. Parts would also be many more and smaller reads. The store
keeps whole blocks.

These are base models of one family. `stream=`, the picker used for the whole text, was
not run on the two larger ones. Revisions: 360M `f8027fd0eaee`, 1.7B `effd688a1292`.

## A long prompt among other streams

`LMProofKv.Batch` runs one pass of the model over many tokens: the next token of several
texts, a piece of a prompt, or both. `lmproof-kv-serve` uses it for the case that makes
servers split reading from writing. Three texts are being written, one token each per pass,
when a prompt of 4,000 tokens arrives. SmolLM2-135M, 64-bit floats, one core of the cloud
machine. Where runs differed, the table has the smallest and the largest:

| The prompt is read | First token of the new text | Longest wait of a stream | Median wait meanwhile | Runs |
|---|---|---|---|---|
| in one pass | 89 to 95 s | 89 to 95 s | (one wait) | 2 |
| 512 tokens, then a pass for the streams | 92 to 95 s | 16 to 17 s | 13 s | 2 |
| 128, then a pass for the streams | 102 to 103 s | 5.0 s | 3.2 to 3.3 s | 2 |
| 32, then a pass for the streams | 128 to 147 s | 1.7 to 2.4 s | 1.0 to 1.2 s | 4 |
| 512 in the same pass as the streams | 94 to 96 s | 17 to 18 s | 11 s | 2 |
| 128 in the same pass | 98 s | 4.8 to 4.9 s | 2.9 to 3.0 s | 2 |
| 32 in the same pass | 117 to 134 s | 1.4 to 2.2 s | 0.9 to 1.1 s | 4 |

Before the prompt arrives a stream waits 0.13 to 0.16 s for a token. Every plan wrote the
same tokens, and ended the prompt with the same logits bit for bit.

![Left: time to first token against the longest wait, for each plan. Right: the wait for each token while the prompt is read](figures/chunked-prefill.svg)

[`figures`](../figures) draws it, in Lean, from two files that `times=FILE` wrote.

**The stall is as long as the prompt, and chunks cut it.** Chunks of 128 make the longest
wait about 18 times shorter, and the first token about a tenth later. Chunks of 32 make it
40 to 60 times shorter, for a first token that comes a quarter to a half later. Even then a
stream runs at about an eighth of its speed until the prompt is read.

**A fixed chunk is not a fixed wait.** Each chunk attends to everything read before it, so
the waits grow about threefold from the first chunk to the last. A limit on the wait
needs chunks that shrink as the prompt goes by, or a limit that knows the prompt's length.

**One token waits for memory, many wait for arithmetic**, also on a CPU
(`lmproof-kv-serve --rates`):

| Tokens in a pass | 1 | 2 | 4 | 6 | 12 | 24 | 48 | 192 |
|---|---|---|---|---|---|---|---|---|
| ms a pass | 89 | 107 | 122 | 129 | 190 | 306 | 564 | 2,262 |
| ms a token | 89 | 53 | 31 | 21 | 16 | 13 | 12 | 12 |

A pass reads 1 GB of weights whatever it does with them. The same multiplications for one
row take 25 ms with 226 MB of weights from memory and 6 ms with weights that stay in the
cache; for six rows, 33 and 13 ms. So six streams cost less than one and a half times what
one does, and small chunks are dear because each pass reads the weights again. Sharing the
pass saves one of those readings: for chunks of 32 the median first token came at 122 s
instead of 133 s. For larger chunks the difference is within the noise.

What this does not show: a GPU does far more arithmetic for each byte it reads, so there a
prompt of this length stalls streams for much less time than 700 of their tokens, as it does
here. The shape of the trade carries over, the numbers do not. One prompt arrives, not a
stream of them, and the machine is shared, which shows in the runs of 32.

### Reading in another process

`split:N:R` gives the prompt to a second process, `N` tokens in a pass. That process says
the first token as soon as it has it, and sends the keys and values over a pipe held to `R`
MB/s (`LMProofKv.Handoff`). The new text joins the others when all of it has arrived. The
cache is 92 kB a token at 64 bits, 369 MB for the prompt.

How fast should the link be? The speed that counts is the one at which sending a prompt's
cache takes as long as computing it. For a 70B Llama and 8,192 tokens the
[Mooncake paper](https://usenix.org/system/files/fast25-qin.pdf) (section 2.2) puts it at
6 GB/s on eight A800s and 19 GB/s on eight H800s, so one 400 Gbps link needs 12% to 38% of the time that the
prompt does. Here it is about 5 MB/s. 40 MB/s then stands for a fast link (13% of the
reading time), 10 MB/s for a slow one (about half), and 3 MB/s cannot keep up.

Measured in one session, whose machine was faster than the one above, so the plans in one
process were run again. Two to four runs each, smallest and largest:

| Plan | First token | Second token after another | Longest wait of a stream |
|---|---|---|---|
| one process, whole prompt | 67 to 75 s | 0.2 to 0.3 s | 67 to 75 s |
| one process, 128 in each pass | 74 to 77 s | 0.2 s | 3.8 to 4.7 s |
| one process, 32 in each pass | 92 to 95 s | 0.2 s | 1.2 to 1.4 s |
| two, whole prompt, then 40 MB/s | 66 to 77 s | 9.4 to 9.6 s | 0.19 to 0.25 s |
| two, whole prompt, then 10 MB/s | 71 to 75 s | 37 s | 0.24 to 0.26 s |
| two, 512 in a pass, sent meanwhile at 40 MB/s | 77 to 90 s | 1.3 s | 0.20 to 0.25 s |
| two, the same at 10 MB/s | 67 to 84 s | 4.0 to 4.2 s | 0.19 to 0.25 s |
| two, the same at 3 MB/s | 72 to 74 s | 53 to 55 s | 0.25 to 0.27 s |

All plans wrote the same tokens and the same logits after the prompt, bit for bit.

**Splitting ends the stall.** No stream waits longer than 0.27 s, where chunks of 32 in one
process still make them wait more than a second. While the prompt is read, a stream gets a
token every 0.09 to 0.13 s, against 0.08 to 0.11 s before. Part of that is their own texts,
which grow by 700 to 1,100 tokens meanwhile. The longest waits come after the new text has
joined, and its 4,000 rows are read again in each pass.

**The cost moves to the second token**, which has to wait for the cache. Sent afterwards,
that takes the whole transfer: 37 s on the slow link.

**Sending while reading hides the link, if it is faster than the reading.** Only the last
piece is left to wait for: at 10 MB/s the 37 s become 4 s. At 3 MB/s the pieces queue up and
nothing is hidden for long.

What this does not show:

* **Two processes use two cores.** For this one prompt, a second server that simply answered
  it alone would do as well, with nothing to send. Splitting pays when many prompts keep
  arriving, which needs a simulation of traffic.
* **The processes share a machine**, so its memory bandwidth too. First tokens of the same
  plan differ by up to 25% between runs. Differences among the split plans' first tokens are
  within that.
* **The link is a pipe with a speed limit**: no delay of its own, no other traffic, no loss.

## Guessing ahead: speculative decoding

A pass over one token mostly waits for memory, so a pass over five costs much less than five
passes. Speculative decoding uses that. Something cheap guesses the next few tokens, and the
large model checks all of them in one pass. It keeps the guesses up to the first that is not
its own choice, and writes its own choice there.

```lean
let M := onePass c weights                       -- the large model
let M' := onePass c' weights'                    -- a small one that guesses
write M argmax (drafted M' argmax) (Cache.empty c) (M'.add (Cache.empty c')) 4 prompt 64
write M argmax (lookup 2) (Cache.empty c) (fun _ => ()) 4 prompt 64    -- no second model
```

The large model, what guesses (`Drafter`) and the number of guesses are arguments.
`drafted` guesses with a second model. `lookup m` finds the last place where the text's final
`m` tokens stood before, and copies what came after them. The loop is
`LMProof.Speculative`, for any model; `LMProofKv.Speculative` runs it on `Batch.forward`.

**Proved**, about the code that runs, for any weights and any drafter:

* The tokens are those of `LMProof.Decode.generate`, greedy, also with stop tokens
  (`generate_eq`). It rests on `forward_exact`: one pass over many tokens, of one text or
  several, gives the logits and the caches of one token at a time, bit for bit.
* After every round both models' caches are the ones that reading the text so far, without its
  last token, would leave (`caches_right`).
* A model that drafts for itself has every guess accepted (`same_model_accepts`).

**Why the caches need a theorem of their own.** The author of
[the post this follows](https://xuewyang.github.io/posts/kv/) first forgot that the
drafting model never reads its own last guess, so that its cache was one token short whenever
all guesses were right. The output stayed right, because the large model corrects everything.
`lmproof-kv-check` makes that mistake on purpose: four small models that draft for themselves
still write the right tokens, but only 825 of their 1,698 guesses are right, not all of them.

`lmproof-kv-speculate` measures it: SmolLM2-360M writes 64 tokens after each of three prompts,
on one core of the cloud machine. `story` is the start of a tale, `code` a Python file to go on
with, and `edit` a list to be repeated. Times are ms a token without reading the prompt, from
two runs. Each way wrote the same tokens as writing one at a time.

| Text | Guesses from | At most | Passes of the large model | Guesses right | ms a token | Speedup |
|---|---|---|---|---|---|---|
| story | nothing | 0 | 64 | | 197, 212 | 1 |
| | SmolLM2-135M | 2 | 33 | 31 of 66 | 224, 225 | 0.88, 0.94 |
| | SmolLM2-135M | 4 | 29 | 35 of 114 | 263, 268 | 0.75, 0.79 |
| | `lookup 2` | 4 | 64 | 0 of 4 | 196, 191 | 1.01, 1.11 |
| code | nothing | 0 | 64 | | 195, 203 | 1 |
| | SmolLM2-135M | 2 | 23 | 41 of 44 | 171, 169 | 1.14, 1.20 |
| | SmolLM2-135M | 4 | 15 | 49 of 58 | 178, 152 | 1.10, 1.34 |
| | `lookup 2` | 4 | 29 | 35 of 63 | 122, 112 | 1.60, 1.81 |
| edit | nothing | 0 | 64 | | 204, 187 | 1 |
| | SmolLM2-135M | 2 | 22 | 42 of 44 | 165, 148 | 1.24, 1.26 |
| | SmolLM2-135M | 4 | 14 | 50 of 53 | 142, 143 | 1.44, 1.31 |
| | `lookup 2` | 4 | 14 | 50 of 55 | 67, 66 | 3.05, 2.85 |

Differences of about a tenth are noise: on `story`, `lookup` guessed almost nothing and still
came out 1 to 11% faster.

* **The second model hardly pays here.** One of its passes costs about 0.4 of the large
  model's, so nearly every guess has to be right. On code and on the list they were, and it
  gained up to 1.4 times. On the tale half or fewer were, and writing got slower.
* **Copying from the text costs nothing**, so it does not lose when it finds nothing, and
  gains up to 3 times when the text repeats itself.
* **More guesses are not better.** Six at a time (one run, not in the table) was slower
  than four wherever there was something to guess, except for one that was level. The C code
  takes six rows at once, so a seventh token (six guesses and the last token) also makes the
  pass itself jump, from about 300 to about 430 ms.

What this does not show: one text at a time, three short prompts. When many
texts share a pass, it is no longer memory that it waits for, and the gain shrinks. A drafting
model that is a far smaller part of the large one, as is usual, would cost less.

### With sampling

When tokens are drawn at random, a guess cannot be compared with *the* right token. Instead,
let `p` be the large model's probability of the guessed token and `q` the one it was guessed
with. The guess is kept with probability `min(1, p/q)`. If it is refused, the token is
drawn from what the large model gives more of than the guesser did.

```lean
let w := weights { temperature := 0.7, topP := 0.9 }
(write M w (drafted M' w) (Cache.empty c) (M'.add (Cache.empty c')) 4 prompt 64).run ⟨seed⟩
(write M w (certain 4 (lookup 2)) (Cache.empty c) (fun _ => (none, ())) 4 prompt 64).run ⟨seed⟩
```

**Proved**, about the code that runs, for any weights and any drafter
(`LMProof.SpeculativeSampling`, `LMProofKv.SpeculativeSampling`):

* **Every output is exactly as likely as when the model draws one token at a time**
  (`sample_mean`), also with stop tokens. At temperature 0 it is `generate`'s
  output for certain (`sample_greedy`).
* Whatever is drawn, both caches are right after every round (`sample_caches`), and a
  model that drafts for itself has every guess kept (`sample_accepts`).

Three things make "exactly" true of a program, not only of a formula:

* `weights` turns the logits into whole numbers, the largest near 2⁴⁰, and probabilities are
  their fractions. All rounding happens there, and it is the same with and without guesses.
* A program that draws is a value (`LMProof.Draws.Rand`): it asks for whole numbers below a
  bound. `run` answers from a generator, `mean` averages over all answers.
* A drafter does not draw. It gives its distribution and the loop draws from it, so it
  cannot claim other odds than it used.

What is assumed is that the generator's numbers are equally likely and independent.

**A mistake that is easy to make** is to draw the replacement from all of the large model's
distribution. The text still looks fine, but the odds are wrong. The check counts out
all draws and sees it on two of its six tiny models.

Measured as above, with at most 4 guesses. Every row is two texts of 64 tokens. The text
differs from row to row, since tokens are drawn, so small differences mean little.

| Text | Temperature | SmolLM2-135M: guesses kept | Speedup | `lookup 2`: guesses kept | Speedup |
|---|---|---|---|---|---|
| story | 0.7 | 75 of 197 | 0.80 | 1 of 36 | 0.96 |
| story | 1 | 79 of 192 | 0.82 | 1 of 8 | 0.98 |
| code | 0.7 | 93 of 136 | 1.16 | 22 of 110 | 1.08 |
| code | 1 | 82 of 174 | 0.98 | 8 of 60 | 1.09 |
| edit | 0.7 | 98 of 119 | 1.24 | 62 of 88 | 1.67 |
| edit | 1 | 86 of 156 | 0.90 | 58 of 76 | 1.69 |

Chance makes a text harder to guess, so there is less to gain than with greedy decoding,
and less at a higher temperature. Here the second model needs about 7 of 10 guesses kept to pay.


## Many requests, one memory: a paged engine

The cache of `Batch` has arrays for each text, so two texts that begin alike store their
beginning twice, and nothing bounds the whole. `LMProofKv.Paged` keeps the keys and values of
all texts in one memory, cut into blocks of a few tokens. A text has a table of its blocks, and
attention follows the table. [`Ele.Batching`](../ele) decides which request runs, which blocks
it gets, and who is paused when there are none left.

```lean
let cfg : Config Nat FloatArray := { rows := 16, blocks := 256, slots := 4, chunk := 128, rule := .tree }
let st ← submit cfg (Paged.start c cfg) (Ask.request { prompt, limit := 64 })
let st := steps cfg (Paged.model c weights 16) 1000 st      -- or `step`, one pass at a time
```

**Proved**, about the code that runs, for any weights, requests, lookup, order and size of memory:

* **Every request gets, token for token, what `LMProof.Decode.generate` writes for it alone**,
  greedy, also with stop tokens, whatever else runs and however often it was paused
  (`engine_exact`).
* **All requests are finished**, once each (`engine_done`).

As before, no law of `Float` is assumed, and the C is tested against the definitions, not proved.

### Where the known systems fit

Each idea is one part here, and most are an argument, so that they run in the same engine on the
same requests. No code was copied. The ideas are as described in
[Xuewen Yang's post](https://xuewyang.github.io/posts/kv/) and the papers.

| Idea | Known from | Here |
|---|---|---|
| the batch changes at every pass | Orca | `step` |
| keys and values in blocks, a table for each text | vLLM | `Paged`, `Ele.Blocks` |
| whole blocks found by a hash of all tokens up to their end | vLLM | `rule := .blocks` |
| beginnings of any length found in a tree | SGLang | `rule := .tree` |
| the longest known beginning goes first | SGLang | `order := .longestKnown` |
| out of blocks: pause the newest text, and read it again later | vLLM | `fill` |
| a long prompt read in pieces beside the texts being written | Sarathi-Serve | `chunk` |
| another machine reads the prompts | DistServe, Mooncake | not joined to this engine; [above](#reading-in-another-process) for one text |

### Measured

`lmproof-kv-engine`: SmolLM2-135M on one core of the cloud machine, blocks of 16 tokens, up to 128
tokens of prompts in a pass. Before that, a decoder that reads one token at a time with other C code
writes each answer alone, and the tokens must be the same. They were, in every row below.
Times are from two runs.

**Eight questions, two texts.** Four questions about each of two texts of 400 tokens; 16 tokens
written for each; four run at once.

| Blocks in memory | Lookup | Passes | Tokens read | Found in blocks | Pauses | Blocks copied | Seconds | First token, mean s |
|---|---|---|---|---|---|---|---|---|
| 256 | `off` | 47 | 3416 | 0 | 0 | 0 | 34.2, 35.5 | 18.8, 18.7 |
| 256 | `blocks` | 38 | 1064 | 2352 | 0 | 0 | 13.3, 13.3 | 9.3, 9.4 |
| 256 | `tree` | 38 | 1052 | 2364 | 0 | 4 | 13.2, 13.3 | 9.3, 9.6 |
| 64 | `off` | 79 | 3416 | 0 | 0 | 0 | 36.2, 38.3 | 19.8, 20.9 |
| 64 | `blocks` | 38 | 1064 | 2352 | 0 | 0 | 12.5, 11.6 | 9.0, 8.6 |
| 64 | `tree` | 38 | 1052 | 2364 | 0 | 4 | 12.3, 11.6 | 8.8, 8.6 |

**Too little memory.** Four questions about each of two texts of 60 tokens; 48 tokens written for
each; all eight may run at once. That takes up to 64 blocks without sharing. With 20, texts have to be paused.

| Blocks in memory | Lookup | Passes | Tokens read | Found in blocks | Pauses | Blocks copied | Seconds | First token, mean s |
|---|---|---|---|---|---|---|---|---|
| 128 | `off` | 52 | 952 | 0 | 0 | 0 | 13.3, 12.7 | 3.2, 3.5 |
| 128 | `blocks` | 50 | 643 | 309 | 0 | 0 | 11.8, 9.9 | 2.2, 2.2 |
| 128 | `tree` | 49 | 620 | 332 | 0 | 2 | 11.7, 10.7 | 2.2, 2.2 |
| 20 | `off` | 151 | 1390 | 0 | 5 | 0 | 19.9, 22.6 | 7.1, 7.8 |
| 20 | `blocks` | 122 | 837 | 896 | 9 | 0 | 13.9, 16.0 | 1.9, 2.0 |
| 20 | `tree` | 122 | 725 | 1008 | 9 | 8 | 12.9, 15.3 | 1.7, 1.7 |

**Who goes first.** Three questions about each of four texts of 300 tokens, coming in turns; one
runs at a time, and the 32 blocks have room for one text.

| Lookup | Order | Tokens read | Found in blocks | Blocks given up | Seconds | First token, mean s |
|---|---|---|---|---|---|---|
| `blocks` | `arrival` | 3768 | 0 | 197 | 38.6, 38.2 | 20.3, 20.2 |
| `blocks` | `longestKnown` | 1464 | 2304 | 53 | 17.5, 18.0 | 10.4, 10.4 |
| `tree` | `arrival` | 3768 | 0 | 208 | 43.2, 39.0 | 22.7, 20.9 |
| `tree` | `longestKnown` | 1352 | 2416 | 64 | 14.9, 16.8 | 8.7, 9.7 |

* **Sharing beginnings is what counts**: 2.6 to 3.3 times faster on the first requests, and the output is
  the same.
* **Whole blocks are nearly as good as a tree.** The tree also finds the last few tokens, less than a
  block for each request, and pays with a copy of that block. It gains more where
  texts are short or paused.
* **With too little memory, order matters more than the lookup.** First come, first served finds
  nothing at all: by the time a text comes round again, three others have pushed it out. The longest
  known beginning first finds six tokens of ten. The price is that an unusual request can wait long.
* **A pause costs little when beginnings are kept**: the text finds most of its own blocks again, unless
  they had to go.
* **Following the table costs nothing measurable.** Attention over 2,000 tokens takes 0.57 ms a query
  row for all nine heads whether the blocks are scattered or in one piece.

Carry over the counts, not the seconds: on a GPU, reading prompts is much cheaper compared to
writing, so sharing saves less time there.

```sh
lake exe lmproof-kv-engine                                                      # 2 minutes, one more for the reference
lake exe lmproof-kv-engine docs=2 questions=4 shared=60 limit=48 slots=8 blocks=128,20
lake exe lmproof-kv-engine docs=4 questions=3 shared=300 limit=4 slots=1 blocks=32 orders=arrival,longest rules=blocks,tree
```


## Not done

* **Latent attention with a trained model.** Which blocks its queries need, and how well
  the pickers find them, needs a small trained checkpoint. `LMProofKv.Batch` and the handoff are the
  plain decoder's only.
* **A GPU path**, and timing beyond 1,024 tokens.
* **An exact search from rounded keys.** `exactTop` still goes by the boxes. A rounded row
  gives a bound too, which may be tighter. That is not worked out here.
* **Smaller boxes.** They are kept as 64-bit floats, so they take more memory than the
  rounded keys do, and they stay when only the rounded keys are used.
* **Guessing new picks**, for instance from the query of the layer before.
* **Smaller blocks.** Rows are stored as 64-bit floats, exactly. HorizonKV stores
  8-bit integers.
* **Many prompts at once, with another process that reads them**: when splitting pays.
* **The engine's blocks on the store.** They are in memory, and a paused text is read again
  rather than kept on the disk.
* **Drawing at random, and guessing ahead, in the engine.** A request's `pick` may depend on how many
  tokens it has written, so it can have its own random numbers, but nothing here tests that. A
  pass takes one new token of each text.
* **Requests over a network.** `step` is a function; a server around it is not written.
* **The file as a lawful store** is tested, not proved, and so are the threads that read
  ahead. The checks pass on Linux and on macOS 15; CI runs Linux only.

## Files

`c/kv_math.c` has the matrix product, the attention of one token and the joining of rows.
`LMProofKv.Fast` defines them as lmproof's functions, which the proofs are about, and the C
adds up every sum in the same order. It makes a token of SmolLM2 take 0.1 s instead of 0.8.

`c/kv_batch.c` has the loops of `LMProofKv.Batch`, over weights and keys stored eight rows
interleaved, with a copy for each width of vector on x86 (GCC only). Those of `LMProofKv.Paged` are the
same ones, following a table.

`c/kv_record.c` has the checksum and the conversion of numbers, because Lean's loops over
bytes took longer than the disk. The format is described at the top of `LMProofKv/Disk.lean`: a
header and fixed-size records with checksums, never rewritten, synced once per chunk.
