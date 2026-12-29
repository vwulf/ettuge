# servesim: when does splitting beat chunking?

A language model server reads prompts (prefill) and writes answers (decode). A long prompt
holds up everybody who is waiting for the next token. There are two ways out:

- **chunks**: read the prompt in pieces, each in the same pass as the texts being written;
- **split**: some machines only read, others only write, and the keys and values go over a link.

[`lmproof-kv`](../lmproof-kv) does both with a real model, one prompt and one core. It cannot
say which carries more traffic. This package simulates that: each server is a fiber on
[Ele](../ele)'s virtual clock, a pass sleeps for as long as it would take, and five minutes of
traffic run in a fraction of a second. Core Lean, no download.

```bash
lake exe servesim check                       # against what is known, about 5 s
lake exe servesim sweep                       # every kind of traffic, about 1 min on 4 cores
lake exe servesim sweep extra=10 link=5 machines=16 seconds=3000 seed=12 kinds=documents csv=out.csv
```

## What it shows

Llama 70B on four machines of eight H100s. Each cell asks: how many requests a second can come
while nine in ten get their first token and their later tokens in time? It shows the best of
three splits over the best of five chunk sizes (256 to 4,096).

![The load of the best split over that of the best chunk size](figures/split-or-chunks.svg)

- **A well-chosen chunk size mostly wins, by 10 to 40%.** Every machine can do either job, so
  none stands idle while the other kind has a queue.
- **Splitting wins in a narrow band**: long prompts with nothing in store, and tokens promised
  about as fast as a pass with a small chunk takes. With 22,000 tokens, a first token within 2 s
  and one every 20 to 30 ms, it carries 1.2 to 1.8 times as much (1.16 against 0.65 requests a
  second at 20 ms). With a promise of 50 ms or more, chunks win again.
- **The overhead of a pass moves the band.** Small chunks need many passes. With 10 ms a pass
  instead of 3, splitting also wins for documents (1.2 to 1.4 times) and chat (1.2 times) at
  30 ms. With none it wins nowhere for the two kinds tried, documents and the coding agent with
  nothing in store.
- **A prompt store takes the reason away.** With 95% of a coding agent's prompt in store, little
  is left to read, and chunks win everywhere.
- **The wrong chunk size costs more than the wrong plan.** Documents, first token within 5 s and
  one every 30 ms: chunks of 512 carry 10.0 requests a second, a 3:1 split 8.5, chunks of 2,048
  6.7. The right split matters more still: 1:3 carries 2.8.
- **The link**: at 5 GB/s splitting loses everywhere; 50 and 400 GB/s are nearly the same (tried for the
  same two kinds).
- **More machines help splitting**, because the ratio can be finer. With 16, documents are
  within 4% of chunks or ahead in more than half of the cells, and 22,000 tokens within 2 s reach 1.2 to 2.2 times as much.

Other seeds: at 10 ms a pass, documents at 30 ms stay between 1.2 and 1.6, chat between 1.16 and
1.18. The coding agent with nothing in store needs `seconds=3000`: at one request a second, five
minutes are too few, and the cells at 2 s moved between 0.9 and 1.9. The run with 16 machines was
one seed and five minutes. Differences below about 10% mean little anywhere, since loads are
tried 20% apart.

[`figures`](../figures) draws the picture, in Lean, from four runs:

```bash
for e in 3 10; do
  lake exe servesim sweep extra=$e csv=../figures/data/sweep-${e}ms.csv
  lake exe servesim sweep extra=$e seconds=3000 "kinds=coding agent, n" csv=../figures/data/sweep-${e}ms-long.csv
done
cd ../figures && lake exe figures
```

## Why to believe it, and how far

`servesim check` runs in CI:

- Every request gets exactly its tokens, and no machine holds more than its memory (75 runs).
- One machine with equal prompts waits as an M/D/1 queue does, and every start is the one worked
  out by hand.
- SmolLM2 on a CPU, with the long prompt of `lmproof-kv`. Three speeds are measured (one of them
  from the whole-prompt plan); the rest is predicted. First tokens are within 6% for chunks of 128
  or more and within 15% for 32. The longest wait is within 10% for chunks of 128 or more, and too
  short by a third for 32.
- [TaiChi](https://arxiv.org/abs/2508.01989) (Table 2) compares the two on 32 A100s in another
  simulator. Ours finds the same winner for a tight promise on each token (splitting) and for a
  tight one on the first (chunks). The shares for chunks are close, but the prompt length was
  chosen to make them so. Those for splitting depend on how long the run is.

What is assumed:

- A pass takes as long as its arithmetic or its memory traffic, whichever is longer, once for the
  weights and once for attention, plus a fixed overhead. Half of the advertised arithmetic, 60%
  of the bandwidth and 3 ms are guesses for a good server, not measurements.
- The lengths. Documents are [Mooncake](https://arxiv.org/abs/2407.00079)'s (8,088 in, 229 out,
  almost nothing in store) and answers vary as [ServeGen](https://arxiv.org/abs/2505.09999) found.
  The coding agent's 22,000 is a mean for SWE-bench ([source](https://arxiv.org/abs/2611.10178))
  and its 95% what [TraceLab](https://arxiv.org/abs/2606.30560) saw. Chat and reasoning are
  rounder guesses. Requests come at random, without bursts.
- In favour of splitting: what is in store is there on every machine, so only new rows are sent.
  In favour of both: the router knows each machine's load, and an answer's length is known when
  its memory is set aside.
- "A token every … ms" is a request's average. The longest single wait, which chunks bound and
  splitting almost removes, does not count here.

## Files

| File | What it has |
|---|---|
| `ServeSim/Machine.lean` | how long a pass takes |
| `ServeSim/Traffic.lean` | requests |
| `ServeSim/Cluster.lean` | the servers, the router and the link, as fibers |
| `ServeSim/Report.lean` | which promises were kept |
| `Main.lean` | `check` and `sweep` |
| `ServeSimLedger.lean` | the claims in the [ledger](../ledger) |
