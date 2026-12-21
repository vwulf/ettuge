# lmproof: a small language-model pipeline in Lean

Roadmap 6, pipeline step 1: the pieces every model in the roadmap shares, built
in Lean and checked, starting on CPU.

| Piece | Module | Status |
|---|---|---|
| Byte-level BPE tokenizer | `LMProof.Bpe` | round trip **proved** (`decode_encode`), trained and checked by `lmproof-tok` |
| safetensors read and write | `LMProof.Safetensors` | tested (`lmproof-st`), against files from Python's `safetensors` both ways |

Core Lean only: no Mathlib, and no Python at build or check time.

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
