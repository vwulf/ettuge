# lmproof-mlx: lmproof's models on MLX

Two kinds of models, run by Apple's MLX through [mlxproof](../mlxproof), with every size in the types:

* `LMProofMlx.Model`: Mixtral and OLMoE with weights of 4 or 8 bits. The files and the model are those of
  [lmproof-experts](../lmproof-experts), which reads them.
* `LMProofMlx.Llama`: Llama with the weights as published, such as SmolLM2. The model is [lmproof](../lmproof)'s own.

Attention, the text so far and the loop that writes are the same for both (`LMProofMlx.Net`).

```lean
let ⟨c, M⟩ ← openExperts .gpu .f16 ".lake/olmoe-mlx4"
let ⟨b, N⟩ ← openLlama .gpu .bf16 "smollm2"
let text ← M.generate [prompt] 100
```

A token's whole pass, with the choice of its experts, is one graph. So the CPU does not wait for the GPU between
layers, and it builds the next token's graph while the GPU computes this one's (`write`). The operations are
those of `mlx_lm`, MLX's own Python package for language models.

[retrieval-test](../retrieval-test) is an experiment that runs on the Llama half.

**Several texts in one pass.** `Net.together` takes the next tokens of several texts at once, of each as many as it likes: a piece of a prompt of
one, a single token of another. All rows go through each matrix together, so the weights are read from memory once, and each text then looks at itself only.
No text is padded to the length of another. This is the selective batching of [Orca](https://www.usenix.org/conference/osdi22/presentation/yu).
[lmproof-cluster](../lmproof-cluster) serves several callers with it.

**All experts have to be in memory.** Running a model with only some of them there is what
[lmproof-experts](../lmproof-experts) is for, with kernels of our own, and with a proof that the text does not depend on the memory.

## What is checked

`lmproof-mlx-check` runs small random Mixtrals and OLMoEs, with 4 and 8 bits, on the CPU and on a Mac's GPU. It compares the
logits after every token, with the text fed whole, in pieces and token by token, with `lmproof-experts` in float64, whose loop is
proved to be lmproof's model. In float32 the text they write has to be the same as well, alone and in the same passes as two other texts.

It does the same with small random Llamas, against `LMProof.Decode` in float64. With `--smollm` it compares SmolLM2-135M with
PyTorch in float64: on the CPU in float32 the logits are within 1.1e-5 (relative), and the 48 tokens it writes are the same.

With `--olmoe` it compares MLX's published 4-bit OLMoE with PyTorch in float64, on 64 tokens:

| | Logits, furthest apart (relative) | The same likeliest token |
|---|---|---|
| CPU, float32 | 6.3e-6 | 64 of 64 |
| Mac's GPU, float32 | 2.0e-6 | 64 of 64 |
| Mac's GPU, float16 | 8.3e-2 | 63 of 64 |

MLX runs that file in float16, since its scales are float16, and this is what float16 costs: MLX from Python is just as far off.

## Speed

OLMoE at 4 bits on a MacBook Air (M1, 16 GB, in normal use), all experts in memory, 100 tokens after a prompt of 128. The programs took turns,
four runs each:

| | Tokens a second, median (range) | The prompt |
|---|---|---|
| **This package, float16** | 71 (68 to 72) | 0.7 s |
| The same, waiting for each token before the next one's graph is built | 64 (62 to 64) | 0.7 s |
| MLX from Python (0.33.0), float16, which waits for each token as well | 62 (59 to 64) | 0.7 s |
| This package, float32 | 63 (60 to 64) | 0.9 s |
| This package, float16, waiting in each layer | 21 (21 to 21) | 0.7 s |

So Lean and Python are as fast as each other when they do the same, as they should be, since the work is MLX's, and sending the next graph ahead
gains a tenth. The last row shows what a program loses that asks the GPU in each layer which experts to fetch
next: two thirds.

On GitHub's virtual Macs (M1, 7.5 GB) times vary several-fold, and in float32 the model does not always fit.

```sh
../mlxproof/scripts/build-shim.sh                        # once
lake build && .lake/build/bin/lmproof-mlx-check

(cd ../lmproof-experts && scripts/fetch-olmoe-mlx4.sh)   # 3.9 GB
.lake/build/bin/lmproof-mlx-check --olmoe f32
.lake/build/bin/lmproof-mlx-check --run f16 128 100      # a prompt of 128 tokens, then 100 more
```
