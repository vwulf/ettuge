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

It runs OLMoE and Mixtral checkpoints from Hugging Face, and Qwen's mixtures, [Qwen3.6 35B](#qwen36-35b) among them, one text at a time: on the CPU in float64, or on a Mac's
GPU in 32-bit floats ([below](#on-the-macs-gpu)). The weights may be as they were published, or 4 bits each: MLX's 4-bit copies are read as
they are, and `quantizeModel` makes one from any of these models.

## The parts

| Part | Where |
|---|---|
| The model, with the experts in memory (`forward`) or asked for (`forwardM`) | `LMProofExperts.Model` |
| Qwen's two kinds of attention, for a text that comes in pieces | `LMProofExperts.Hybrid`, on lmproof's `Qwen35` and `DeltaNet` |
| The proofs | `LMProofExperts.Exact` |
| The model's files as a source of experts | `LMProofExperts.Files`, on `Ele.RandomAccess` and `Ele.Ahead` |
| The pool: `cap` experts, and any rule for what to keep | `Cache.through`, in [Ele](../ele) |
| Matrices as the file has them, 2 bytes a number for OLMoE, or 4 bits | `LMProofExperts.Packed`, `c/experts_math.c` |
| The model on any device: what the loop asks of one, and the CPU as one | `LMProofExperts.Device` |
| Proofs about that | `LMProofExperts.DeviceExact` |
| The Mac's GPU as a device, and its kernels | `LMProofExperts.Gpu` and `GpuHybrid`, on `Ele.Metal` |
| How weights of 4 bits are chosen, and how far that moves them | `LMProof.Quant`, in [lmproof](../lmproof) |
| A copy of a model with 4-bit weights | `LMProofExperts.Convert` |

In each layer the router says which experts the rows need. They are fetched one after another,
each is run once on all rows that want it, and then it may leave. So a long prompt needs no
more memory for experts than one token does. `Plan` says what is fetched before it is asked
for: `window` experts of the present layer, and `guess` of the next one, whose router is asked
about the row before this layer's experts have changed it.

## Weights of 4 bits

The format is that of MLX, Apple's library for its own GPUs, in which most models for Macs are
published. A row of a matrix is cut into groups of 64. Each group has a scale and a bias, and each
weight is a code from 0 to 15, standing for `scale · code + bias`. With the scales that is 4.5
bits a weight.

The files hold three tensors for each matrix. MLX also joins the experts of a layer, so that one
expert is nine reads there. A copy made here keeps each expert together, so it is one read, and
MLX's own programs join such experts when they load them. The number of bits and the groups' size
are taken from the shapes, so files that mix 2, 4 and 8 bits work. MLX's other formats (its `mode`s) and
those of GPTQ or bitsandbytes are refused.

## On the Mac's GPU

```lean
let plan : Plan := { window := 4, reach := 16 }        -- up to 16 layers at once
let gpu ← Gpu.Gpu.open M.config 600                    -- with room for about 600 experts
let D ← gpu.device M.config M.weights 2048             -- texts of up to 2,048 tokens
let (S, reads) ← M.sourceFor plan.inflight (gpu.expert M.config)   -- read an expert, then put it in the GPU's memory
let (text, pool) ← D.generateM M.config S 512 .lru plan [prompt] 48 {}
```

A `Device` keeps a text's rows and KV cache to itself and has six steps: begin a text, take the next tokens, run
a layer's attention and choose its experts, run an expert, end the layer, give the logits. The loop around them is
written once. It gets the chosen experts from the pool or the drive, and hands them over. So the pool is memory of the GPU, which on a Mac is the same memory.

The GPU computes in 32-bit floats and multiplies 4-bit (or 8-bit) weights as the file has them. It does not run weights that
are not in groups: `--quantize` makes a copy that is.

**Many layers at once.** Asked layer by layer, the two sides meet in each one, when the CPU reads which experts were chosen,
and the GPU stands idle. So a device has a seventh step, `sweep`, for a single token: here is a table of the experts that are in
memory, run up to `n` layers. The GPU looks up what it chose and goes on by itself. At the first expert that is not there it
raises a flag, and everything already sent after that does nothing. The CPU then fetches what is missing and finishes that
layer step by step. The next sweep is short, and later ones are longer again. With all experts in
memory a token needs one wait. A piece of a prompt goes layer by layer, since it needs nearly all experts anyway.

Metal is reached from plain C that loads it at run time (`Ele.Metal`), so there is nothing to install but Lean, and the
package builds on Linux too.

* Commands keep their experts until they are done. So besides the pool there can be as many experts as one layer uses:
  8 for a token, and all 64 for a long piece of a prompt.
* OLMoE's experts are places in a few large buffers. With a buffer for each of 1,024 experts, a layer took 14 to 25 ms
  on GitHub's virtual Mac, and with 8 or 64 to a buffer, 2 ms.

## What is proved

Core Lean, no axioms beyond its three, and no law of `Float`.

* **Memory changes no answer** (`forwardM_eq`, `generateM_eq`): for a source that gives the right
  expert for each name, the rows, the KV cache and the text are those of the model with every
  expert in memory. This holds for any pool size, any rule for what to keep, and any guesses.
* **Two runs with different memories write the same text** (`generate_same`).
* **The pool never has more than `cap` experts** (`generateM_eq`). What is on its way comes on
  top: at most `window + 2 * guess`, and the one that is being run.
* **With every expert in memory it is lmproof's layer** (`mixture_eq_layer`), for models that divide the
  chosen weights by their sum, as Mixtral does, and have no expert that every token goes to, as Qwen has.

The same for a device (`LMProofExperts.DeviceExact`):

* **No device can tell how much memory there is** (`Device.generateM_same`, `Device.generate_same`). Up to the pool that is left, the
  loop with a pool *is* the loop that has every expert: the device gets the same calls, with the same arguments, in
  the same order. Asked layer by layer (`reach := 0`), nothing is assumed of the device, not that it is right and not even that it does
  the same twice. So a GPU's rounding cannot make the text depend on the memory.
* **Nor with many layers at once, if `sweep` does what the steps would** (the same theorems, with `Device.Sweeps`): one after
  another, up to the first layer that lacks an expert (`Device.steps`). For the CPU's arithmetic that is proved
  (`cpu_sweeps`). For the GPU it is tested, down to the bit.
* **On lmproof's own arithmetic the loop writes the model's text** (`cpu_generate`). So what a GPU has to get right
  is only the steps.

None of this depends on how the weights are stored, so it holds for 4 bits as well. About those
(`LMProof.Quant`):

* **Packing loses nothing** (`codeAt_pack`): the codes come out of the bytes as they went in.
* **A weight moves by at most one step** (`decode_code`), the size of its group's scale, and by at most half
  of one unless its code was cut off at 15. MLX adjusts the scale so that zero is met, and that is what
  can push the far end of the range past the last code. **Zero stays zero** (`decode_zero`) in a
  group that reaches it from both sides. Both are about exact arithmetic (`Rat`): the program
  runs the same definitions in float32, and then rounds the scales and biases to the 16 bits of the file.

What this does to the text is not proved. It is measured below.

All of it holds for Qwen's models too. What a layer remembers of a text is two arrays to these proofs, whatever is in them.

Tested, not proved (`lmproof-experts-check`, in CI on small random models): that Qwen's two kinds of attention are lmproof's, bit for bit, also
for a text in pieces, and a small Qwen's logits PyTorch's; that the files are such a
source, also with other threads reading; that a prompt fed in pieces or token by token gives
`Moe.logits`; that the C equals its definitions; that the groups are MLX's own, code for code. A file cut short is refused. On a Mac's GPU (`--gpu`, in CI on a Mac), that products are within 3e-7 of the
CPU's and small models' logits within 3e-6 (relative), and that all pools give the same bits, layer by layer or many at once. The format has
no checksums, so a changed number would not be noticed.

## OLMoE-1B-7B

16 layers of 64 experts, 8 of them per layer for each token. An expert is 12.6 MB, all 1,024
are 12.9 GB, and the rest is 1 GB. Against PyTorch in float64, on 64 tokens, with 64 experts in the pool:
the same likeliest tokens, logits within 6e-15 (relative).

The same with 4 bits, for MLX's published copy of OLMoE-1B-7B-0125: logits within 5e-15 of PyTorch on
the widened weights. And in the copy that `--quantize` makes of the original, all 3,154 matrices
have the codes, scales and biases that `mlx.core.quantize` gives.

A prompt of 128 tokens, then 48 more, with `window := 4` and the least recently used expert going
first. Dec 31 2026, a cloud machine with 4 cores, reading past the system's cache.

| Weights | Pool | Experts already there | Read per token | Per token, without waiting | Peak memory |
|---|---|---|---|---|---|
| 16 bits | 64 (0.8 GB) | 0% | 1.61 GB | 620 ms | 2.3 GB |
| | 256 (3.2 GB) | 55% | 0.72 GB | 620 ms | 4.8 GB |
| | 512 (6.4 GB) | 84% | 0.26 GB | 630 ms | 8.2 GB |
| | 768 (9.7 GB) | 95% | 0.08 GB | 630 ms | 11.6 GB |
| 4 bits | 64 (0.2 GB) | 0% | 0.45 GB | 630 ms | 0.9 GB |
| | 128 (0.5 GB) | 35% | 0.30 GB | 640 ms | 1.1 GB |
| | 256 (0.9 GB) | 60% | 0.18 GB | 630 ms | 1.5 GB |
| | 512 (1.8 GB) | 88% | 0.06 GB | 610 ms | 2.5 GB |
| | 768 (2.7 GB) | 95% | 0.02 GB | 610 ms | 3.4 GB |
| | 1,024 (3.6 GB) | 100% | 0 | 600 ms | 4.3 GB |

Every pool wrote the same text, one for each kind of weights. One run each, so differences of a few
percent mean nothing.

* Waiting for the drive depends on the drive. With 16 bits and a pool of 512 it was 51 ms per token in
  the morning and 280 ms two hours later, three times in a row; with 4 bits, minutes after the last of these, 6 ms.
* 4 bits read less than a third of the bytes for the same experts, and the same memory holds 3.5 times as many.
* They do not make the arithmetic faster here: each weight is widened to 8 bytes before it is used.
  A GPU that multiplies 4-bit weights directly would gain there too.
* A token uses 128 experts. A pool smaller than that finds nothing when the least recently used
  goes first, since each layer pushes out what the next token's same layer would want.
* Reading 4 at a time instead of one cut the waiting from 157 to 51 ms per token (16 bits, pool of 512).
* Keeping the most used instead of the last used: 86% instead of 84% (16 bits, pool of 512).
* Guessing 8 of the next layer's experts cut the waiting from 129 to 102 ms (16 bits, pool of 256) and read
  17% more.
* The prompt is the weak spot: 128 tokens touch nearly every expert, so all of them were read (12.4 GB, or
  3.5 GB at 4 bits), whatever the pool.

### On the GPU

MLX's 4-bit copy of OLMoE-1B-7B-0125 against PyTorch in float64, 64 tokens at once, token by token, and token by token with up to
16 layers at once, with 256 experts in the pool: the same likeliest tokens, logits within 1e-6 (relative).

A prompt of 128 tokens, then 100 more, `window := 4`. Dec 31 2026, on a MacBook Air with an M1 and 16 GB, with other
programs running. Two runs each:

| Pool | Layers at once | Experts already there | Tokens per second | GPU, per token | Waiting for experts, per token | Peak memory |
|---|---|---|---|---|---|---|
| 128 (0.5 GB) | up to 16 | 35% | 4.8, 4.7 | 43 ms | 154 ms | 1.3 GB |
| 256 (0.9 GB) | up to 16 | 57% | 6.3, 6.3 | 43 ms | 102 ms | 1.8 GB |
| 512 (1.8 GB) | up to 16 | 85% | 11.2, 11.2 | 37 ms | 44 ms | 2.5 GB |
| | 1 | 85% | 10.9, 11.0 | 38 ms | 44 ms | 2.5 GB |
| 768 (2.7 GB) | up to 16 | 97% | 29.4, 29.0 | 19 ms | 10 ms | 3.4 GB |
| 1,024 (3.6 GB) | up to 16 | 100% | 51.4, 48.2 | 15 ms | 1 ms | 4.3 GB |
| | 1 | 100% | 18.7, 18.0 | 38 ms | 1 ms | 4.3 GB |
| MLX, all in memory | | | 62.1, 59.1 | | | 4.2 GB |

Every run wrote the same text, and so did the CPU in float64.

* With all experts in memory this has four fifths of MLX's speed. The first version, which waited in every layer, had a quarter (14.6).
* What made it faster: one wait for each token instead of 17, and three small kernels that had used one SIMD group each (the
  norm, choosing the experts, adding up what they give). They took a quarter of a layer and are now three to six times faster.
  And from macOS 15 on, the experts' buffers stay within the GPU's reach between commands (a residency set), which took the
  first ten tokens from 0.8 to 0.2 seconds.
* What is left on the GPU is mostly memory. A token reads about 0.66 GB of weights. A kernel that only touches them, without
  multiplying, was no faster than ours on GitHub's virtual Macs, and neither were six other ways to write the product.
* About 4 ms of each token go by outside the GPU, 1.3 of them to write its commands. The CPU and the GPU take turns:
  the next token is prepared only when the last one is known.
* With half of the experts in memory sweeps gain 2 to 3%: nearly every token lacks an expert somewhere.
* The prompt of 128 tokens took 2.9 to 3.7 seconds, 1.4 of them on the GPU, and the rest mostly to read all the experts. MLX took 0.7, with
  the weights read before the clock started.

### What 4 bits cost

The first 512 tokens of 12 texts, 6,132 predictions, with the original and the copy made here:

| Texts | Bits per token, 16-bit weights | 4-bit weights | Likeliest token right, 16 | 4 |
|---|---|---|---|---|
| Lean (Mathlib) | 2.38 | 2.47 | 64.0% | 62.4% |
| Python | 2.01 | 2.07 | 67.0% | 66.1% |
| Encyclopedia | 2.91 | 3.02 | 54.9% | 52.8% |
| Questions and answers | 2.90 | 2.98 | 53.5% | 52.6% |
| All | 2.55 | 2.64 | 59.8% | 58.5% |

So 4 bits cost about 0.09 bits per token here, on every kind of text. This is one small model, and
says nothing about answers to questions.

## Qwen3.6 35B

Qwen3.6-35B-A3B has 40 layers of 256 experts, 10,240 in all, and uses 8 per layer for each token. In MLX's 4-bit copy an expert is 1.8 MB, all
of them are 18.1 GB, and the rest of the text model is 1.4 GB. The files are 20.4 GB, more than the memory of the machines below.

Three of four layers mix their tokens by the gated delta rule, which remembers a text of any length in 2 MB (at 32 bits), and the fourth by gated
attention. Each layer also has an expert that every token goes to. It stays in memory.

Against PyTorch in float64 on the widened weights, 64 tokens, with 64 experts in the pool: the same likeliest tokens, logits
within 4e-15 (relative).

A prompt of 128 tokens, then 48 more, `window := 4`, the least recently used expert going first. Jan 1 2027, on the CPU of a cloud machine with 4 cores
and 15 GB, reading past the system's cache. One run each:

| Pool | Experts already there | Read per token | Waiting for experts, per token | Per token, without waiting | Peak memory |
|---|---|---|---|---|---|
| 512 (0.9 GB) | 52% | 0.27 GB | 62 ms | 1,720 ms | 2.9 GB |
| 1,024 (1.8 GB) | 67% | 0.19 GB | 40 ms | 1,740 ms | 4.0 GB |
| 2,560 (4.5 GB) | 80% | 0.11 GB | 27 ms | 1,760 ms | 7.5 GB |
| 5,120 (9.1 GB) | 93% | 0.04 GB | 11 ms | 1,740 ms | 13.1 GB |

Every pool wrote the same text. Here the arithmetic is the limit, in float64 on one core, and not the drive. The prompt read 9.7 GB, whatever the pool.

The same on the GPU of a MacBook Air (M1, 16 GB, macOS 15.4), 100 tokens after a prompt of 128, `reach := 40`. Firefox and other applications were open,
and about 11 GB had been swapped out, so an idle machine may do better. Against PyTorch the GPU gives the same likeliest tokens, with logits within 1.1e-6 (relative).

| Pool | Reads at once (`window`) | Experts already there | Read per token | Tokens a second | GPU, per token | Waiting for experts, per token | Peak memory |
|---|---|---|---|---|---|---|---|
| 512 (0.9 GB) | 4 | 42% | 0.33 GB | 2.9 | 113 ms | 194 ms | 4.0 GB |
| 2,048 (3.6 GB) | 4 | 80% | 0.11 GB | 4.3, 4.4 | 102 ms | 96 to 99 ms | 5.8 GB |
| 2,048 (3.6 GB) | 8 | 80% | 0.11 GB | 4.7, 4.7 | 99 to 102 ms | 81 to 84 ms | 5.8 GB |

* Two numbers are two runs. All runs wrote the same text, which is not the CPU's run above: that one wrote 48 tokens.
* Guessing 4 or 8 of the next layer's experts did not help (4.7 tokens a second).
* A pool of 4,096 experts (7.2 GB) was stopped after 8 seconds, because the machine was running out of memory. There is no speed for it.
* The prompt took 8.5 to 12.8 seconds, 3.4 of them on the GPU, and read 9.7 GB with the larger pool.
* An expert takes nine reads, because its weights, scales and biases lie in nine places in MLX's file. A file with each expert in one piece has not been tried.

```sh
scripts/fetch-olmoe.sh                              # 13.8 GB, pinned, SHA-256 checked
lake exe lmproof-experts-check --olmoe              # against test/olmoe.safetensors
lake exe lmproof-experts-check --run .lake/olmoe 512 lru 4 0 128 48
lake exe lmproof-experts-check --quantize .lake/olmoe .lake/olmoe-4bit
scripts/fetch-olmoe-mlx4.sh                         # MLX's copy, 3.9 GB, pinned, SHA-256 checked
lake exe lmproof-experts-check --olmoe-mlx4         # against test/olmoe-mlx4.safetensors
scripts/fetch-qwen36-mlx4.sh                        # Qwen3.6 35B, MLX's copy, 20.4 GB, pinned, SHA-256 checked
lake exe lmproof-experts-check --qwen36             # against test/qwen36-mlx4.safetensors
lake exe lmproof-experts-check --run .lake/qwen36-mlx4 2560 lru 4 0 128 48
# On a Mac:
lake exe lmproof-experts-check --gpu-olmoe          # the same on the GPU
lake exe lmproof-experts-check --gpu-run .lake/olmoe-mlx4 512 lru 4 0 16 128 100
lake exe lmproof-experts-check --gpu-qwen36         # Qwen3.6 35B on the GPU
lake exe lmproof-experts-check --gpu-run .lake/qwen36-mlx4 2048 lru 8 0 40 128 100
python scripts/time-mlx.py .lake/olmoe-mlx4 128 100 # MLX, for comparison
```

`scripts/make-olmoe-fixtures.py`, `scripts/make-qwen-fixtures.py` and `scripts/make-mlx-fixtures.py` made the fixtures.

## Not done

* Beginning a token on the GPU before the CPU has seen the last one.
* Prompts as fast as MLX's: the GPU takes twice as long for one.
* Qwen's pictures (the vision tower is not read), and its extra layer for guessing the token after next.
* Reading a prompt in pieces large enough that each expert is read only once: `prefill` takes any
  pieces, but the KV cache and rows of the whole piece have to fit.
