# lmproof-mlx: 4-bit mixture-of-experts models on MLX

Mixtral and OLMoE with weights of 4 or 8 bits, run by Apple's MLX through [mlxproof](../mlxproof). The files and the
model are those of [lmproof-experts](../lmproof-experts), which reads them; what is new is the model as MLX's
operations, `LMProofMlx.Model`, with every size in the types.

```lean
let ⟨c, M⟩ ← Model.open .gpu .f16 ".lake/olmoe-mlx4"
let text ← M.generate [prompt] 100
```

A token's whole pass, with the choice of its experts, is one graph. So the CPU does not wait for the GPU between
layers, and it builds the next token's graph while the GPU computes this one's (`write`). The operations are
those of `mlx_lm`, MLX's own Python package for language models.

**All experts have to be in memory.** Running a model with only some of them there is what
[lmproof-experts](../lmproof-experts) is for, with kernels of our own, and with a proof that the text does not depend on the memory.

## What is checked

`lmproof-mlx-check` runs small random Mixtrals and OLMoEs, with 4 and 8 bits, on the CPU and on a Mac's GPU. It compares the
logits after every token, with the text fed whole, in pieces and token by token, with `lmproof-experts` in float64, whose loop is
proved to be lmproof's model. In float32 the text they write has to be the same as well.

With `--olmoe` it compares MLX's published 4-bit OLMoE with PyTorch in float64, on 64 tokens:

| | Logits, furthest apart (relative) | The same likeliest token |
|---|---|---|
| CPU, float32 | 6.3e-6 | 64 of 64 |
| Mac's GPU, float32 | 2.0e-6 | 64 of 64 |
| Mac's GPU, float16 | 8.3e-2 | 63 of 64 |

MLX runs that file in float16, since its scales are float16, and this is what float16 costs: MLX from Python is just as far off.

## Speed

OLMoE at 4 bits, all experts in memory, 100 tokens after a prompt of 128, on GitHub's virtual Macs (M1, 7.5 GB). The
programs took turns. The first tokens after a prompt are slow and vary a lot, so the speed after the first ten is given too, from one Mac and four rounds:

| Tokens a second, in float16 | All 100, median (range) | After the first ten, median (range) |
|---|---|---|
| This package | 36 (19 to 51) | 55 (49 to 58) |
| MLX from Python | 28 (10 to 50) | 50 (46 to 54) |
| This package, waiting in each layer | 14 (2 to 26) | 26 (25 to 32) |

So Lean and Python are about as fast as each other, as they should be, since the work is MLX's. The last row shows what a program loses
that asks the GPU in each layer which experts to fetch next: half. In float32 one run wrote 48 a second after the first ten, but the
model does not always fit a Mac with 7.5 GB in float32: another run there wrote one a second.

```sh
../mlxproof/scripts/build-shim.sh                        # once
lake build && .lake/build/bin/lmproof-mlx-check

(cd ../lmproof-experts && scripts/fetch-olmoe-mlx4.sh)   # 3.9 GB
.lake/build/bin/lmproof-mlx-check --olmoe f32
.lake/build/bin/lmproof-mlx-check --run f16 128 100      # a prompt of 128 tokens, then 100 more
```
