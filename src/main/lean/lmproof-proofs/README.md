# lmproof-proofs: the decoder's training gradient is the derivative of its loss

Mathlib proofs about [`lmproof`](../lmproof)'s decoder, whose sources this package
compiles unchanged (`srcDir = "../lmproof"`), so lmproof itself stays core Lean.

lmproof trains on hand-written backward maps. Its kernels, those maps, the tape and
`lossAndGradOf` are written for any kind of number: training runs them on `FloatArray`,
and the theorems here are about the same definitions on `Array ℝ`.

- `Vjp.lean`: each backward map is the transpose of its operation's derivative: the
  linear map, the embedding, RMSNorm, RoPE, causal grouped-query attention, SwiGLU and
  cross-entropy (`matNT_adjoint`, `embed_adjoint`, `rmsnorm_adjoint`, `rotate_adjoint`,
  `attention_adjoint`, `swiglu_adjoint`, `crossEntropy_adjoint`).
- `Decoder.lean`: the whole decoder. `lossAndGrad_hasFDerivAt`: if the parameters depend
  differentiably on anything, the loss's derivative (Mathlib's `HasFDerivAt`) is the
  returned gradient paired with theirs, entry by entry. `lossAndGrad_directional`: the
  slope of the loss along any change of the parameters is its inner product with the
  gradient. Tied and untied heads, any number of layers, any grouping of the key/value
  heads. The wiring is ProofFormer's `backwardOf_sound`.
- `Lora.lean`: `lora_hasFDerivAt`, the same for LoRA's adapters on a frozen base.

What is assumed: RMSNorm's `ε` is positive, the number of query heads is a multiple of
the number of key/value heads, the tokens and targets are below the vocabulary size, and
the arrays have the sizes that the configuration says. The largest score that softmax and
the loss subtract makes no difference over ℝ, so ties need no condition, and SiLU is
smooth, so unlike ProofFormer's ReLU network there are no exceptional points.

What is not covered is rounding: on floats, `lmproof-model` and `lmproof-lora` compare the
gradients with finite differences, and on SmolLM2-135M with PEFT's.

```bash
lake exe cache get   # Mathlib's prebuilt cache
lake build
lake env lean scripts/axioms.lean   # only propext, Classical.choice, Quot.sound
```

CI: `.github/workflows/lmproof-proofs.yml`.
