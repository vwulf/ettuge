# lmproof: a small language-model pipeline in Lean

Roadmap 6, pipeline step 1: the pieces every model in the roadmap shares, built
in Lean and checked, starting on CPU.

| Piece | Module | Status |
|---|---|---|
| Byte-level BPE tokenizer | `LMProof.Bpe` | round trip **proved** (`decode_encode`), trained and checked by `lmproof-tok` |
| safetensors read and write | `LMProof.Safetensors` | tested (`lmproof-st`), against files from Python's `safetensors` both ways |
| A1 decoder: RMSNorm, RoPE, GQA, SwiGLU | `LMProof.Model` | tested (`lmproof-model`): gradients vs finite differences, causality, RoPE, RMSNorm, GQA |

Core Lean only: no Mathlib, and no Python at build or check time. The model
trains on ProofFormer's tape (`ProofFormer.AD`), whose modules this package
compiles from `../proofformer` without its Mathlib proofs (as `jaxproof` does).

## Tokenizer

Tokens `0 … 255` are bytes; merge `r` makes token `256 + r` from two older tokens
that stand side by side. `chunks` first cuts the bytes into words (a space starts a
word, punctuation is its own word, non-ASCII bytes stay inside words so UTF-8
characters are never split by the cut), and merges never cross a word.

* `train bytes n` learns up to `n` merges: count adjacent pairs inside words,
  merge the most frequent, ties to the smallest pair, so it is deterministic.
* `encode` applies the merges in the order learned. That is the usual
  "lowest-ranked pair first" rule, since a pair of rank `q` is built from tokens
  older than `256 + q`.
* `decode` looks each token's bytes up in a table.

`decode_encode : t.decode (t.encode bs) = bs` holds for every tokenizer and every
byte string (axioms: `propext`, `Quot.sound`). A `Tokenizer` carries the proof
that each merge only names tokens that already exist; `Tokenizer.ofMerges?`
checks it when merges are loaded. Merges save as `merges.txt`, one `a b` pair
of token ids per line.

```
lake build
lake exe lmproof-tok [corpus] [merges] [out]   # default: ../../md/pl/lean-stack-why.md, 256
```

On the default corpus (33,748 bytes) 256 merges train in about 0.1 s and give
2.08 bytes per token. The run checks the round trip on the corpus, on 200 seeded
random byte strings and on Kannada and Japanese text, that training is
deterministic, and that saved merges load back.

Not the same as GPT-2's or Llama's tokenizer: there is no regex pre-split and no
byte-to-character remapping, so their `tokenizer.json` files do not load here.
Loading a public tokenizer is part of pipeline step 2.

## safetensors

The Hugging Face checkpoint format: an 8-byte little-endian header length, a JSON
header naming each tensor's dtype, shape and byte range, then the raw data.
`load` reads `F64`, `F32`, `BF16` and `F16` into Float64 arrays; `save` writes
`F64`, `F32` and `BF16` (BF16 rounds through Float32 to nearest even, as torch
does), with string metadata under `__metadata__`, and pads the header to 8 bytes.
`parse` refuses a header length past the file, a byte range that doesn't match
its shape and dtype, and data with gaps, overlaps or bytes left over.

Tested, not proved: it is byte shuffling and IEEE conversion, which core Lean
treats as opaque. `lake exe lmproof-st`:

1. reads `test/fixture.safetensors`, written by Python `safetensors` 0.8.0 (F64,
   F32, BF16, F16, a scalar, an empty tensor), and compares every value bit for
   bit with `test/fixture.json`;
2. round-trips 900 seeded tensors: F64 bit for bit, F32 and BF16 as rounded;
3. refuses 7 broken files;
4. writes `out/lean.safetensors` for the Python reader:
   `python3 scripts/make-fixture.py out/lean.safetensors out/lean.json` checks
   every value and that BF16 rounding matches `ml_dtypes`. That passes; it is run
   by hand, not in CI. `scripts/make-fixture.py` with no arguments remakes the
   fixture.

## A1 decoder

The Llama-family block (Llama, Mistral, Qwen, SmolLM), sized by `Config`:

```
x = embed(tokens)
repeat nLayers:
  x = x + o_proj(attention(rope(q_proj(n)), rope(k_proj(n)), v_proj(n)))   n = rmsnorm(x)
  x = x + down_proj(silu(gate_proj(n)) ⊙ up_proj(n))                         n = rmsnorm(x)
logits = lm_head(rmsnorm(x))
```

RMSNorm without bias, RoPE in Hugging Face's rotate-half layout, causal
grouped-query attention (`nHeads` query heads over `nKv` key/value heads), SwiGLU,
no biases, an untied `lm_head`. `Config.specs` names and shapes the parameters as
`LlamaForCausalLM` does (`model.layers.0.self_attn.q_proj.weight`, …), so
checkpoints saved here have a public checkpoint's layout.

Each operation is recorded on ProofFormer's tape with a hand-written
vector–Jacobian product. Tested, not proved (floats are opaque to core Lean).
`lake exe lmproof-model` checks, on tiny two-layer models:

| Check | Result |
|---|---|
| every third parameter's gradient vs central differences (step 1e-5, 3 seeds), GQA 4/2 and MHA 4/4 | worst relative error 9.8e-7 (the worst cases are gradients near 1e-5, where the difference itself is noisy) |
| change the last token: earlier logits | unchanged bit for bit, 20 seeds |
| RoPE: q·k at positions (i+s, j+s) vs (i, j) | 5.4e-15 relative |
| RMSNorm: a row scaled by 37.5 | output changes by 6.9e-18 |
| GQA 4/2 vs the same weights copied into MHA 4/4 | logits identical |

`greedyNext` and `generate` decode by recomputing the window; a KV cache is
pipeline step 2.
