# lmproof: a small language-model pipeline in Lean

Roadmap 6, pipeline step 1: the pieces every model in the roadmap shares, built
in Lean and checked, starting on CPU.

| Piece | Module | Status |
|---|---|---|
| Byte-level BPE tokenizer | `LMProof.Bpe` | round trip **proved** (`decode_encode`), trained and checked by `lmproof-tok` |

Core Lean only: no Mathlib, no Python.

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
