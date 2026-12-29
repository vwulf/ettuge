# Serving a Small Model from Lean

*Dec 29, 2026 · Vishwas*

> The paper is [Serving a Small Language Model from Lean](lmproof-kv-paper.pdf) (PDF, draft), with every theorem and its proof. The code is in [`lmproof-kv`](https://github.com/vwulf/ettuge/tree/539749403e22ed183e0fd1a801e739deefd40308/src/main/lean/lmproof-kv) and [`servesim`](https://github.com/vwulf/ettuge/tree/4d8499e77344b3439d51f3dd63efb5068ba8d1d1/src/main/lean/servesim). Links and numbers on this page are from those two commits. The model underneath is [lmproof](lmproof-paper.pdf)'s.

## Summary {#summary}

A language model writes one token at a time, and a server surrounds it with tricks that make this bearable: it stores past work, moves it to disk, shares it between requests, reads long prompts in pieces, and checks cheap guesses instead of computing slowly.

**The problem.** Every one of these tricks comes with the claim that the output is the same. That is usually shown by comparing some outputs. And each comes with the claim that it is faster, which depends on the text, the model and the machine.

**The approach.** Build the tricks in core Lean, as parts that can be swapped, around a decoder that runs real checkpoints. Prove the first kind of claim about the code that runs. Measure the second kind on SmolLM2.

**The result.** Each trick is proved to change no token, for any weights and any prompt, bit for bit. Not one of these proofs assumes a law of floating-point arithmetic. The measurements say which tricks pay: sharing common beginnings (2.6 to 3.3 times faster), copying guesses from the text itself (up to 3 times) and reading prompts in pieces (the longest wait falls from about 90 seconds to 5). A second model that guesses hardly pays at this size.

## 1. What a decoder remembers {#s1}

For every past token, each layer keeps a *key* and a *value*, two lists of numbers that later tokens look at. This is the KV cache. It saves recomputing the past, and it grows with the text until it outgrows memory.

`lmproof-kv` cuts the finished part of the cache into blocks of 16 tokens and puts them in a file. For each layer of each new token, a *picker* chooses which blocks to load back. The store, the picker, the pool of blocks kept in memory and the reading ahead are all arguments of the decoder:

```lean
-- The ordinary cache, and each head's two blocks with the best row by 4-bit keys:
let p := (Policy.perLayer c 32 16).rounded c
let pick := (((Choice.first 1).or (.recent 2)).or (.topRow 2)).picker
```

**Proved** ([`Exact.lean`](https://github.com/vwulf/ettuge/blob/539749403e22ed183e0fd1a801e739deefd40308/src/main/lean/lmproof-kv/LMProofKv/Exact.lean)): with every block loaded, this is decoding in memory, bit for bit. Where the blocks come from, a file, memory or a pool, changes no answer either.

## 2. Checkpoint: which blocks matter? {#s2}

Loading everything is exact but slow, so the interesting pickers load a few blocks. Whether they load the *right* ones can only be measured. The test hides eight made-up facts in 4,000 tokens of prose and asks for each one. Over four such texts, out of 32 facts:

| What stays in memory about each block | Facts found, 135M | 360M | 1.7B | Blocks loaded |
| --- | --- | --- | --- | --- |
| the full cache | 32 | 32 | 32 | 100% |
| nothing: the first block and the last two | 1 | 1 | 2 | 1% |
| the smallest and largest value of each column, best 8 blocks a head | 16 | 26 | 27 | 13 to 27% |
| the keys rounded to 4 bits, best 2 blocks a head | 32 | 27 | 32 | 4 to 8% |
| the same, best 8 | 32 | 32 | 32 | 13 to 29% |

So a coarse copy of the keys chooses as well as the exact ones, and a few percent of the blocks usually hold the answer. The smallest index, the bounds of each block, picks badly here, although it is the one that comes with a guarantee: a search that uses it to rule blocks out is proved never to miss the best row, in any arithmetic that rounds monotonically. On this model it could rule out nothing, and read every block.

## 3. A long prompt holds everybody up {#s3}

Three texts are being written when a prompt of 4,000 tokens arrives. Read in one pass, it stops the other three for a minute and a half. Read in pieces, with the others written in between, it does not:

![Left: time to the first token of the new text against the longest wait of the others, for each way of reading the prompt. Right: the wait for each token while the prompt is read](chunked-prefill.svg)

Pieces of 128 tokens cut the longest wait from about 90 seconds to 5, and the new text starts about a tenth later. A second process that only reads prompts ends the stall altogether, but then the new text's cache has to travel. Sent while the prompt is still being read, that costs little, as long as the link is faster than the reading.

**Proved**: one pass over many tokens, of one text or several, gives what one token at a time gives.

## 4. Checkpoint: when is it worth splitting? {#s4}

One prompt and one core can't say which way carries more traffic. [`servesim`](https://github.com/vwulf/ettuge/tree/4d8499e77344b3439d51f3dd63efb5068ba8d1d1/src/main/lean/servesim) simulates it: every server is a fiber on [Ele](ele-effects)'s virtual clock, so five minutes of traffic on four machines of eight H100s take a fraction of a second.

![How much load the best split carries against the best size of piece, for each kind of traffic and each promise to the user](split-or-chunks.svg)

Reading in pieces mostly wins, by 10 to 40%, because every machine can do either job. Splitting wins in a narrow band: long prompts with nothing stored, and tokens promised about as fast as a pass takes. The simulator agrees with a queue whose answer is known, and predicts the measured first tokens above within 15%. The speeds of the GPUs in it are guesses for a good server, not measurements.

## 5. Guessing ahead {#s5}

A pass over five tokens costs much less than five passes, because one token mostly waits for memory. So something cheap guesses the next four tokens, and the model checks them in one pass. It keeps the guesses up to the first wrong one.

| Text (SmolLM2-360M, at most 4 guesses) | Guesses from a 135M model | Guesses copied from the text |
| --- | --- | --- |
| a story | 0.75 to 0.79 times the speed | 1.0 to 1.1 |
| a Python file | 1.1 to 1.3 | 1.6 to 1.8 |
| a list to repeat | 1.3 to 1.4 | 2.85 to 3.05 |

Copying costs nothing: find where the last two tokens stood before, and guess what followed them there. The second model costs 0.4 of the large one's pass, so it has to be right nearly always.

**Proved**: the tokens are those of plain decoding, whatever makes the guesses. When tokens are drawn at random, every output keeps *exactly* its probability. For that to be true of a program and not only of a formula, the probabilities are fractions of whole numbers, and a program that draws is a value whose every outcome can be counted.

## 6. Many requests, one memory {#s6}

The last piece is an engine that runs many requests in one bounded memory. Requests that begin alike share the blocks of their beginning, and when the memory is full, the newest request is paused and picked up again later. The ideas are those of vLLM, SGLang and Sarathi-Serve, and most of them are one argument each:

```lean
let cfg : Config Nat FloatArray :=
  { rows := 16, blocks := 256, slots := 4, chunk := 128, rule := .tree }
```

- **Sharing is what counts.** Eight questions about two texts take 13 seconds instead of 35.
- **Finding whole blocks by a hash is nearly as good as a tree** of all beginnings.
- **With too little memory, order matters more than lookup.** First come, first served finds nothing to share, since each text has been pushed out by the time it comes round again. Taking the request with the longest known beginning first finds six tokens in ten.

**Proved** ([`PagedExact.lean`](https://github.com/vwulf/ettuge/blob/539749403e22ed183e0fd1a801e739deefd40308/src/main/lean/lmproof-kv/LMProofKv/PagedExact.lean)): every request gets, token for token, what it would get alone, whatever else runs and however often it was paused, and every request finishes.

## 7. What is proved and what is checked {#s7}

| Property | How it is known |
| --- | --- |
| Blocks in a store, a pool, reading ahead: same output | proved, bit for bit, for any store that returns what was put in |
| One pass over many tokens is one at a time | proved, bit for bit |
| Guessing ahead: same tokens; with sampling, same probabilities | proved, given a fair random generator |
| The engine: same tokens as alone, and all requests finish | proved |
| The file returns what was put in | tested: cut at 60 places and with 60 bytes changed |
| The C loops equal their Lean definitions | tested, bit for bit |
| Which blocks hold a fact; which tricks are faster | measured, on SmolLM2 |
| A GPU | not tried |

The times are from one core of a shared cloud machine, and runs differ by up to a quarter. On a GPU arithmetic is much cheaper compared to memory, so the shape of these trades carries over and the seconds do not. Every theorem depends on at most Lean's three standard axioms.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

The Lean code, its proofs, the measurements and this page were written in sessions with Claude Opus 5.6 (Anthropic) in Claude Code, at the author's direction. Lean's kernel checks the proofs, and continuous integration builds them. Prose and measurements are not machine-checked.

## References {#references}

- Xuewen Yang, [the post on KV caches](https://xuewyang.github.io/posts/kv/) that this work follows for the map of serving systems.
- [HorizonKV](https://github.com/ashhart/HKV): the index of block bounds.
- Kwon et al., [Efficient Memory Management for Large Language Model Serving with PagedAttention](https://arxiv.org/abs/2309.06180) (vLLM).
- Zheng et al., [SGLang: Efficient Execution of Structured Language Model Programs](https://arxiv.org/abs/2312.07104).
- Agrawal et al., [Taming Throughput-Latency Tradeoff in LLM Inference with Sarathi-Serve](https://arxiv.org/abs/2403.02310).
- Leviathan, Kalman and Matias, [Fast Inference from Transformers via Speculative Decoding](https://arxiv.org/abs/2211.17192).
- The [paper](lmproof-kv-paper.pdf) has the full list.
