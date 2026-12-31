# lmproof: a small language-model pipeline in Lean

Roadmap 6, pipeline step 1: the pieces every model in the roadmap shares, built
in Lean and checked, starting on CPU.

| Piece | Module | Status |
|---|---|---|
| Byte-level BPE tokenizer | `LMProof.Bpe` | round trip **proved** (`decode_encode`), trained and checked by `lmproof-tok` |
| safetensors read and write | `LMProof.Safetensors` | tested (`lmproof-st`), against files from Python's `safetensors` both ways |
| Weights of 4 bits (or 2, or 8): groups with a scale and a bias, as MLX makes them | `LMProof.Quant` | **proved**: the codes survive packing (`codeAt_pack`); in exact arithmetic a weight moves by at most one step (`decode_code`) and zero stays zero (`decode_zero`). [`lmproof-experts`](../lmproof-experts) runs models with them, and its tests compare the groups with MLX's own |
| A1 decoder: RMSNorm, RoPE, GQA, SwiGLU | `LMProof.Model` | the training gradient is the derivative of the loss, **proved** over ℝ about these definitions ([`lmproof-proofs`](../lmproof-proofs), `lossAndGrad_hasFDerivAt`); tested on Float (`lmproof-model`): gradients vs finite differences, causality, RoPE, RMSNorm, GQA |
| Training on CPU, checkpoint and resume | `LMProof.Train` | tested (`lmproof-train --check`): resume is bit for bit the uninterrupted run |
| Hugging Face `tokenizer.json` (GPT-2-style byte-level BPE) | `LMProof.HfTokenizer` | round trip **proved** (`decode_encode`); ids identical to `tokenizers` on SmolLM2's (`lmproof-hf-tok`) |
| Hugging Face Llama checkpoints (`config.json`, `model.safetensors`) | `LMProof.Hf` | tested (`lmproof-smol`): SmolLM2-135M's logits match PyTorch float64 to 2.6e-13 |
| KV-cache decoding, temperature / top-k / top-p sampling | `LMProof.Decode`, `LMProof.CacheExact` | cache equals recompute bit for bit, **proved** on the code that runs (`prefill_logits`) and tested on the compiled code (`lmproof-decode`, `lmproof-smol`); tested: greedy equals PyTorch's |
| LoRA: adapters, fine-tuning, merge, PEFT's adapter format | `LMProof.Lora` | the adapters' gradient is the derivative of the loss, **proved** over ℝ (`lora_hasFDerivAt`); tested (`lmproof-lora`): gradients vs finite differences; on SmolLM2-135M, loss, logits, gradients and merge match PEFT to 4e-13 |
| The decoder over any tensor backend | `LMProof.Lower` | `Ops m T` with the kernels as the reference instance; `Lower.forward` equals the tape's logits bit for bit (`lmproof-model`). On libtorch: [`lmproof-torch`](../lmproof-torch); on XLA: [`lmproof-jax`](../lmproof-jax); as tileproof kernels: [`lmproof-tile`](../lmproof-tile). Shared check helpers: `LMProof.BackendCheck` |
| Evals: multiple-choice log-likelihoods (`acc`, `acc_norm`) and bits per byte, as lm-evaluation-harness scores them | `LMProof.Eval`, `LMProof.EvalExact` | **proved**: the pick and the accuracy counts (`judge_right`, `runWith_counts`), that sharing the context's cache gives the scores of running each choice in full (`scoreItem_eq`), and that the order of the choices does not matter without a tie (`scoreItem_shuffle`); the scores are tested (`lmproof-eval`): on ARC-Easy, SmolLM2-135M's log-likelihoods match PyTorch float64 to 1e-13, and the same questions are right |
| Mixture of experts (Roadmap 6, A3): top-k router, dispatch and combine, load-balancing loss, Mixtral checkpoints | `LMProof.Moe` | dispatch equals the dense mixture with zeroed experts **proved** (`dispatch_eq_dense`); tested (`lmproof-moe`): bit for bit on Float, and TinyMixtral-4x248M-MoE's routing, logits and loss match PyTorch float64 to 1e-14 |
| Multi-head latent attention (Roadmap 6, A4): DeepSeek-V3's MLA (latent KV, shared RoPE key, YaRN), its MoE routing, DeepSeek checkpoints | `LMProof.Mla`, `LMProof.MlaDecode`, `LMProof.MlaExact` | absorbed attention equals the decompressed attention, **proved** over any commutative semiring (`headAbsorbed_eq`); decoding from the compressed cache equals recomputing bit for bit, **proved** on the code that runs (`prefill_logits`); tested (`lmproof-mla`): the two forms 1.8e-15 apart on Float, and a tiny DeepSeek-V3.1 matches PyTorch float64 to 1e-15 |
| Composition: a fact about each block is a fact about the stack; affine steps in halves or chunks | `LMProof.Compose` | **proved** once, and used by BERT, EGNN and the Evoformer (symmetries at any depth), MoE, MLA, Mamba and Gated DeltaNet (the fast form of the whole network is the plain one) |
| BERT (Roadmap 6, A5): bidirectional encoder, masked-LM head, erf GELU, WordPiece | `LMProof.Bert`, `LMProof.BertLower` | permutation equivariance without positions **proved** for a multi-head layer and any stack of them, over any commutative semiring (`attnLayer_reorder`, `equivariant_encoder`); tested (`lmproof-bert`): on Float to 1e-15, and BERT-Tiny's ids, hidden states and MLM logits match PyTorch float64 to 3e-15 |
| Vision Transformer (Roadmap 6, A6): patch embedding, class token, pre-LN encoder, ImageNet classifier | `LMProof.Vit`, `LMProof.VitLower` | patchify is a bijection onto tokens, **proved** (`unpatchify_patchify`, `patchify_unpatchify`, with the index maps' inverses and ranges); tested (`lmproof-vit`): the convolution's layout, and ViT-Tiny's embeddings, class token and logits match PyTorch float64 to 8e-15 with the same top 5 |
| CLIP (Roadmap 6, A7): image and text towers, the contrastive loss | `LMProof.Clip`, `LMProof.ClipLower` | the loss is symmetric in the two encoders, **proved** (`clipLoss_swap`, for any commuting dot product and addition); tested (`lmproof-clip`): the swap bit for bit on Float, and TinyCLIP's embeddings, logits and loss match PyTorch float64 to 2e-15 (loss 8e-13 relative) |
| Mamba (Roadmap 6, A8): selective state space, causal convolution, constant-state decoding | `LMProof.Mamba` | the parallel (divide and conquer) scan equals the sequential recurrence, **proved** over any commutative semiring (`scanDC_states`, from `comb_assoc`); tested (`lmproof-mamba`): exact on integers, 1e-15 on Float, and Mamba-130M's logits match PyTorch float64 to 1e-14 with both scans, token-by-token decoding bit for bit, 8 greedy tokens the same |
| Gated DeltaNet (Roadmap 6, A9): linear attention by the gated delta rule, in Qwen3.5's hybrid with gated attention | `LMProof.DeltaNet`, `LMProof.Qwen35` | the chunked form equals the recurrent form, **proved** for any lawful action of steps on states (`chunked_eq`; matrices on matrices, which do not commute); tested (`lmproof-deltanet`): exact on integer matrices, and Qwen3.5-0.8B-Base's logits match PyTorch float64 to 5e-15, token-by-token decoding bit for bit, 8 greedy tokens the same; Qwen's tokenizer regex, 28k tokens identical to `tokenizers`; lowered to libtorch, XLA and tileproof (chunked kernels), its first 4 layers within 2.2e-15 of PyTorch on each |
| Diffusion transformer with flow matching (Roadmap 6, A10): Stable Diffusion 3's MMDiT (joint text-image attention, adaLN-Zero), the flow-matching Euler sampler with guidance, the training loss | `LMProof.Dit` | the sampler is the Euler step of the field, and on the straight path it is exact, **proved** over any commutative ring (`euler_on_path`, `sample_exact`, `sample_exact_to_data`: from noise to the data for any schedule); tested (`lmproof-dit`): a random 3-layer SD3 transformer and tiny-sd3-pipe match diffusers float64 to 1e-14 (velocity, 4 guided steps, loss), the schedule to float32; on libtorch, XLA and tileproof (`LMProof.DitLower`) to 1e-14, and trained on libtorch's autograd |
| Fourier neural operator (Roadmap 6, A11): spectral convolution (kept Fourier modes, a complex matrix per mode), lifting and projection MLPs, neuraloperator's FNO | `LMProof.Fno` | discretisation invariance **proved** over any field with a primitive root of unity (`coef_sample`, `spectral_sample`: a spectral layer maps a band-limited function's samples on any fine enough grid to one function's samples); tested (`lmproof-fno`): The Well's trained FNO and a random one match neuraloperator float64 to 2.2e-15, and two grids agree to 3.8e-16; on libtorch (real FFT), XLA and tileproof (`LMProof.FnoLower`) to 2.4e-15 |
| E(n)-equivariant graph network (Roadmap 6, A12): messages from features and squared distances, points moved along differences, virtual nodes (VN-EGNN), owkin's binding-site model | `LMProof.Egnn` | E(n) equivariance **proved** over any field for any orthogonal map and shift, for a VN-EGNN of any depth and any message, weight and update functions (`conv_equivariant`, `run_equivariant`); tested (`lmproof-egnn`): E(3) equivariance in Float to 2.5e-15, and owkin's trained VN-EGNN matches owkin's code float64 to 8.1e-15 |
| Evoformer (Roadmap 6, A13), as ESMFold's folding trunk: residue attention with a pair bias, sequence to pair, triangle multiplicative updates (outgoing, incoming), triangle attention (starting, ending node), transitions | `LMProof.Evoformer` | independence of the residues' order **proved** over any commutative ring for any block of pointwise steps and sums over the residues (`sumL_perm`, `run_perm`); tested (`lmproof-evoformer`): ESMFold's first trunk block matches transformers float64 to 4.4e-15, and relabelling the residues reorders the output to 1.2e-15 |
| TAMEV-Micro: a tiny decision model (pick one of a list of options for a context), MiniLM-L6 with a bilinear pointer head and per-K calibration | `LMProof.Tamev` | option order does not matter, **proved** over any commutative semiring (`decide_reorder`); tested (`lmproof-tamev`): TAMEV-Micro's WordPiece ids, pooled vectors, logits and calibrated probabilities match PyTorch float64 to 3e-15 on 5 decisions with 2 to 6 options, the same choices; reordered options to 2e-16 |
| MiniLM for search: an encoder (a text to a vector), a re-reader (a question and a passage to a score), a reader (how much better the passage's best words answer than none), and BERT's uncased tokenizer for any script | `LMProof.MiniLM`, `LMProof.BertText` | tested (`lmproof-minilm`): ids the same as `tokenizers` on texts in several scripts, vectors to 5e-16 and scores and margins to 2e-14 of PyTorch float64. [`lmproof-search`](../lmproof-search) uses it |
| LastKV: past chunks read from the last layer's keys and values ([Cai et al. 2026](https://zefancai.com/en/blog/lastkv/)), the variant without the learned blend | `LMProof.LastKV`, `LMProof.LastKVExact` | **proved** on the code that runs, bit for bit: with one chunk it is the A1 decoder (`one_chunk`); decoding from the last layer's cache is the chunked forward pass (`prefill_logits`); after `T` tokens the cache holds `C·⌊T/C⌋ + L·(T mod C)` rows, A1's `L·T` (`rows_prefill`). Tested (`lmproof-lastkv`): gradients through the shared history vs finite differences, and a short training run |
| Speculative decoding, greedy: something cheap guesses a few tokens and the model checks them together, for any model with a cache that can be cut back and any way of guessing | `LMProof.Speculative`, `LMProof.SpeculativeExact` | **proved**: the output is that of plain greedy decoding, whatever is guessed (`write_eq`, `generate_eq`); after every round both caches are those of the text so far (`rounds_hold`, `drafted_lawful`); a drafter that agrees is never refused (`accepts_all`). The version that checks in one pass is in [`lmproof-kv`](../lmproof-kv) |
| Speculative decoding with sampling: a guess is kept with probability min(1, p/q), else replaced | `LMProof.Draws`, `LMProof.SpeculativeSampling` | **proved**, in whole-number weights: every output is exactly as likely as when the model draws alone (`replace_mean`, `write_mean`); both caches are right after every round, whatever is drawn (`rounds_hold`) |
| A KV cache on an SSD, for the ordinary cache, LastKV and anything between: block store, bounding-box index, swappable pickers, memory pool, reading ahead | [`lmproof-kv`](../lmproof-kv), a package of its own | **proved**: with every block loaded it is the decoder in memory bit for bit, the exact picker never leaves out a head's best rows, and a pool or reading ahead changes no answer |

Core Lean only: no Mathlib, and no Python at build or check time. The model
trains on ProofFormer's tape (`ProofFormer.AD`), whose modules this package
compiles from `../proofformer` without its Mathlib proofs (as `jaxproof` does).

The mathematics of this package is written out in two papers (drafts): [The Models of lmproof](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf) (the A1 decoder, SmolLM2-135M, KV cache, LoRA; source `src/main/tex/lmproof-paper`) and its companion [The Shared Core of lmproof](https://vwulf.github.io/ettuge/FP/lmproof-core.pdf) (the tokenizer proofs, the kernels, the tape, checkpoints; source `src/main/tex/lmproof-core`).

## Tokenizer

Tokens `0 … 255` are bytes; merge `r` makes token `256 + r` from two older tokens
that stand side by side. `chunks` first cuts the bytes into words (a space starts a
word, punctuation is its own word, non-ASCII bytes stay inside words so UTF-8
characters are never split by the cut), and merges never cross a word.

* `train bytes n` learns up to `n` merges: count adjacent pairs inside words,
  merge the most frequent, ties to the smallest pair, so it is deterministic.
* `encode` runs the "lowest-ranked pair first" BPE loop of `LMProof.BpeCore`, the
  same one the Hugging Face tokenizer below uses, with merge `r` at rank `r`.
  That gives the ids of applying the merges in the order learned, since a pair
  of rank `q` is built from tokens older than `256 + q`; `lmproof-tok` checks
  the two agree on the corpus and on 200 random byte strings.
* `decode` looks each token's bytes up in a table.

`decode_encode : t.decode (t.encode bs) = bs` holds for every tokenizer and every
byte string (axioms: `propext`, `Classical.choice`, `Quot.sound`; the second
enters through `Std.HashMap`, which `encode` uses for the merge ranks). It rests on
`BpeCore.flat_bpe` (a merge is made only if the merged token spells its parts)
and on tokens `0 … 255` spelling their bytes. A `Tokenizer` also carries the
proof that each merge only names tokens that already exist; `Tokenizer.ofMerges?`
checks it when merges are loaded.

`LMProof.BpeCore` holds what the two tokenizers share: `mergePair`, the BPE loop
and its proof, cutting into pieces (`splitLens`) and concatenating encodings
that may fail (`catMap`), with their proofs. Merges save as `merges.txt`, one `a b` pair
of token ids per line.

```
lake build
lake exe lmproof-tok [corpus] [merges] [out]   # default: test/corpus/lean-stack-why.md, 256
```

The default corpus is `test/corpus/lean-stack-why.md`, a frozen copy of the essay of that name (and `test/corpus/madhava-read-the-verse.md` for fine-tuning), so that edits to the live pages cannot move the checks' numbers. On it (33,748 bytes) 256 merges train in about 0.1 s and give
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
no biases, an untied `lm_head`. `Config.params` lists the parameters as a
`Param` (`.proj 0 .q`, `.attnNorm 3`, `.head`, …), named and shaped as
`LlamaForCausalLM` does (`model.layers.0.self_attn.q_proj.weight`, …), so
checkpoints saved here have a public checkpoint's layout; code reaches a weight
by name, `ps[c.index (.proj i .q)]!`.

The arithmetic of each operation is in `LMProof.Kernels` (plain arrays, no
tape), shared with the KV cache. `LMProof.Model` records each kernel on
ProofFormer's tape together with its hand-written vector–Jacobian product,
which sits beside it as a separate function (`rmsnormVjp`, `attentionVjp`, …).
All of it is written for any kind of number. Over the reals,
[`lmproof-proofs`](../lmproof-proofs) proves that each of these products is the
transpose of its operation's derivative and that the gradient `lossAndGrad` returns is
the derivative of the loss. On floats, which are opaque to core Lean, it is tested.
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

## Training

`lake exe lmproof-train` trains a tokenizer (256 merges) on the corpus, holds out
the last tenth, and trains a 158,016-parameter A1 model from scratch: 2 layers,
width 64, 4 query heads on 2 key/value heads of width 16, SwiGLU width 176,
context 32, batch 8. AdamW (β 0.9/0.95, weight decay 0.1 except on norms),
gradient clipping at 1, 20 warm-up steps then cosine decay from 3e-3 to 3e-4.

Batch `t` is drawn from a generator seeded by the step number, so a resume needs
no data-loader state. The checkpoint (`out/checkpoint.safetensors`, every 100
steps and at the end) is one Float64 safetensors file: the weights under their
Hugging Face names, AdamW's moments as `optimizer.m.*` and `optimizer.v.*`, and
the step, model and training settings and the tokenizer's merges as metadata.
`--resume <file>` refuses a checkpoint whose model, settings or tokenizer differ
from the run asked for.

A 600-step run on the default corpus (14,575 training tokens, 1,620 held out),
on one core of the cloud container, at about 0.49 s per step (4 min 52 s):

| step | 0 | 100 | 200 | 300 | 400 | 500 | 600 |
|---|---|---|---|---|---|---|---|
| held-out loss | 6.27 | 4.87 | 4.56 | 4.52 | 4.30 | 4.29 | 4.26 |

Uniform over 512 tokens is 6.24. The training loss ends at 2.85, so the model is
memorising a corpus this small, as expected. Its greedy continuation of "The Lean
stack" is English-shaped but not sense ("… the stack is the seams are allib").

`lmproof-train --check` (CI, about 4 s) trains a smaller model 40 steps straight,
and again 20 steps, saves, loads and trains 20 more: weights, AdamW moments and all
40 losses agree bit for bit. It also checks that held-out loss falls and that
checkpoints for another model, other settings or another tokenizer are refused.

**Against Hugging Face's Llama.** `scripts/llama-numpy.py` is
`LlamaForCausalLM`'s forward pass transcribed in numpy. On the 600-step checkpoint,
`lmproof-train --steps 600 --resume out/checkpoint.safetensors --logits out/logits.safetensors`
and the script agree to 8.9e-15 on 23 tokens (logits up to 9.9). Run by hand;
loading a real public checkpoint and matching PyTorch is pipeline step 2.

## Hugging Face tokenizers (pipeline step 2)

`LMProof.HfTokenizer.load` reads a `tokenizer.json` of the GPT-2 family (a
byte-level BPE vocabulary and ranked merges) and encodes as the `tokenizers`
library does: special tokens are cut out first, then the `Digits` pre-tokenizer
(when the file has it), then GPT-2's pre-split regex
`'s|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+`, written
out by hand, then lowest-rank-first BPE on each piece's bytes. `\p{L}` and `\p{N}`
come from `LMProof.Unicode`, range tables generated from Unicode 15.1 by
`scripts/gen-unicode.py`.

**Proved** (`decode_encode`, axioms `propext`, `Classical.choice`, `Quot.sound`):
whenever `encode` succeeds, `decode` returns the text's UTF-8 bytes, for any
`tokenizer.json`. The pre-tokenizers only choose where to cut, and cutting loses
nothing; a merge is made only if the merged token spells its two parts, checked
against the vocabulary as it runs, so the theorem needs no assumption about the
file. Encoding fails only on a byte the vocabulary lacks (SmolLM2's has 235 of
the 256 single bytes; the missing ones are control bytes).

**Tested**: that the ids are the ones `tokenizers` gives. `scripts/fetch-smollm2.sh`
downloads SmolLM2-135M's `tokenizer.json` (Apache 2.0, pinned revision and
SHA-256), and `lake exe lmproof-hf-tok` compares with `test/smollm2-tokens.json`,
ids recorded from `tokenizers` 0.23.3 for 20 texts: English, contractions,
numbers, whitespace runs, code, Kannada, Devanagari, Tamil, Telugu, Malayalam,
Japanese, emoji, special tokens inside text. All identical, and all decode back.
By hand, on 110 files of this repository (CS essays, Kannada pages, Lean sources;
651,527 tokens), the ids are identical too, encoded in 3.7 s:

```
python3 -I scripts/make-hf-fixtures.py files /tmp/ids.json FILE...
lake exe lmproof-hf-tok .lake/smollm2/tokenizer.json /tmp/ids.json
```

## A public checkpoint: SmolLM2-135M against PyTorch (pipeline step 2)

`LMProof.Hf` reads a `LlamaForCausalLM` `config.json` into a `Config` and its
`model.safetensors` into `Params` (refusing biases, RoPE scaling and other
variants rather than ignoring them). `Config.tied` covers checkpoints whose head
is the embedding table. SmolLM2-135M (HuggingFaceTB, Apache 2.0): 134,515,008
parameters, 30 layers, width 576, 9 query heads on 3 key/value heads of 64,
SwiGLU 1536, vocabulary 49,152, RoPE θ 100,000, BF16 weights.

`scripts/make-hf-fixtures.py logits` records what Hugging Face's own model
computes (transformers 5.27.1, torch 2.16.0) for two prompts into
`test/smollm2-logits.safetensors` (143 KB): logits at the first 256 vocabulary
entries and every position's top 20, every position's log-sum-exp over the whole
vocabulary, and a 24-token greedy continuation. It does so twice: in float32 as
shipped, and in float64 with Hugging Face's float32 casts removed (its RMSNorm,
RoPE cos/sin and eager softmax cast to float32 even in a float64 model; the
script patches the first two and uses SDPA attention).

`lake exe lmproof-smol` (CI, after `scripts/fetch-smollm2.sh` downloads the pinned
revision) runs the model in Lean's Float64:

| Prompt | Tokens | vs PyTorch float64: logits, log-sum-exp | vs PyTorch float32 | argmax |
|---|---|---|---|---|
| "The Lean theorem prover is a programming language and" | 10 | 2.0e-13, 5.7e-14 | 3.3e-5 | same at every position |
| "Kannada is a Dravidian language spoken in" | 11 | 2.6e-13, 8.9e-14 | 1.0e-4 | same at every position |

Logits reach 31 in size, so the float64 agreement is about 1e-14 relative. The
weights load in 2.4 s; a 10-token forward pass takes about 7 s on one core.

## KV-cache decoding and sampling (pipeline step 2)

`LMProof.Decode.Cache.step` feeds one token: it keeps each layer's rotated keys
and values, so a new token costs one row through each layer plus attention over
the cache. It calls the same kernels as `Model.forward` (`LMProof.Kernels`: the
same `rmsnormRows`, `matNT`, `rotate`, `attendHead`, `swigluArr`), one row at a
time, so its logits are **bit for bit** those of recomputing the whole sequence.
`LMProof.CacheExact` proves this for any weights, tokens and sizes (with whole
groups of heads): `prefill_logits`. It needs no law of `Float`, because both
programs do the same operations on the same numbers in the same order. The
tests below check the compiled code. `sample` is greedy at temperature 0, otherwise
softmax at the temperature over the `topK` most likely tokens, cut to the
smallest set reaching `topP`, drawn with a seeded generator.

`lake exe lmproof-decode` (no download, 0.1 s) checks cache against recompute bit
for bit on GQA, MHA and tied MQA models (10 seeds each), and checks sampling:
greedy and top-k 1 give the argmax, seeds repeat, top-k and top-p keep the right
sets, and 40,000 draws at temperature 0.7 land within 1.6 standard errors of every
probability.

On SmolLM2-135M, `lmproof-smol` also checks that the cached prefill equals the
full forward pass bit for bit, and that 24 greedy tokens with the cache are
exactly the tokens PyTorch's greedy decoding produced (in float64 and float32
alike), for both prompts; about 0.7 s a token on one core:

> The Lean theorem prover is a programming language and **a tool for the analysis
> of Lean software. It is a powerful tool for the analysis of Lean software. It is a**

> Kannada is a Dravidian language spoken in **the state of Karnataka. It is a member
> of the Dravidian family of languages. It is the official language of**

To continue a prompt of your own (here temperature 0.8, top-k 50, top-p 0.95,
seed 7):

```
lake exe lmproof-smol --generate "The Lean theorem prover" 30 0.8 50 0.95 7
```

> The Lean theorem prover**, which is an extension of the STL prover, can help you to
> verify and test your programs. It was developed by the Lean Programming Team**

A 135M-parameter base model invents freely; the point is that Lean runs it
exactly as PyTorch does.

## LoRA: fine-tuning with merge (pipeline step 3)

`LMProof.Lora` adds low-rank adapters to any of the seven projections
(`q_proj` … `down_proj`): `y = x Wᵀ + (α/r) · (x Aᵀ) Bᵀ`, with `A` uniform in
`±1/√in` and `B = 0` at the start, as PEFT does. The decoder now reads its
weights through `Model.Weights` (`forwardWith`); plain training keeps every
weight a tape variable, and LoRA keeps the base as constants, so the base gets
no gradient and no memory for one. `merge` folds the adapters in,
`W' = W + (α/r) · B A`, and the result is an ordinary checkpoint that `forward`,
the KV cache and `lmproof-train` run as is. Adapters are saved under PEFT's names
(`base_model.model.model.layers.0.self_attn.q_proj.lora_A.weight`) with an
`adapter_config.json`; fine-tuning checkpoints also carry AdamW's moments and
resume exactly; they share one format with whole-model checkpoints
(`Train.saveState` / `loadState`). No adapter dropout.

`lake exe lmproof-lora --check` (CI, 14 s, no download):

| Check | Result |
|---|---|
| Adapter gradients vs fourth-order finite differences (q,v and all seven projections, tied and untied heads, 2 seeds each) | worst 2.6e-9 of the largest gradient entry |
| Fresh adapters (`B = 0`) | logits equal the base model's bit for bit |
| Merged model vs adapters, and the KV cache on the merged weights | 6.0e-14 (relative) |
| 40 adapter steps on a new page, on a base trained 60 steps on another | held-out 6.03 → 5.84; base weights untouched |
| Stop halfway, save, load, resume | adapters, moments and all 40 losses identical bit for bit |
| PEFT adapter directory | reads back bit for bit; a checkpoint for another rank is refused |

**Against PEFT on SmolLM2-135M.** `scripts/make-lora-fixtures.py record` (peft
0.22.0, transformers 5.27.1, torch 2.16.0, float64 with Hugging Face's float32
casts removed) puts a rank-8, α 16 adapter on `q_proj` and `v_proj` (PEFT's
default targets for Llama; 460,800 parameters) with every entry, `B` included,
drawn from `LMProof.Model.Rng` (the script reimplements it, so the adapter is
not stored), runs one 18-token sentence, and records the loss, logits, four of
the 120 gradient tensors entry by entry plus the global gradient norm, and the
logits after `merge_and_unload` (`test/smollm2-lora.safetensors`, 263 KB).
`lake exe lmproof-lora --smol` (CI, 45 s on one core):

| | Lean vs PEFT |
|---|---|
| loss (5.425938) | 7.1e-15 |
| logits with adapters (18 × 467 entries) | 2.5e-13 |
| gradients (4 tensors, entry by entry) | 3.2e-14 of each tensor's largest entry; global norms equal to 7 digits |
| merged model vs `merge_and_unload` | 4.1e-13 |

The other direction also holds: `--smol` writes its adapter to `out/smol-lora/`,
and `scripts/make-lora-fixtures.py read out/smol-lora` loads it with
`PeftModel.from_pretrained`; its logits equal the fixture's bit for bit.

**Fine-tuning the step-1 model.** `lake exe lmproof-lora-demo` loads the model
`lmproof-train` trained (158,016 parameters, 600 steps on `lean-stack-why.md`) and
fine-tunes rank-8 adapters on all seven projections (18,688 parameters, 11.8%) on
another page, `madhava-read-the-verse.md`, for 300 steps:

| | Held-out loss, new page | Held-out loss, base page |
|---|---|---|
| base model | 5.25 | 4.26 |
| LoRA, merged (469 ms a step) | 3.84 | 4.51 |
| full fine-tune, same steps and schedule (477 ms a step) | 2.80 | 4.78 |

At this size LoRA saves memory, not time: each step still runs the whole base
forward and backward. It learns the new page less well than training every
weight, and forgets the old one less. The merged model's logits match the
adapters' to 1.1e-14.

**Fine-tuning SmolLM2-135M on CPU.** `lake exe lmproof-lora-demo --smol-tune 20`
trains PEFT's default adapter (rank 8 on `q_proj`, `v_proj`) on one 49-token
sentence about this package, then merges it and continues the prompt "The
lmproof package" with the KV cache. Twenty steps took 19 minutes on one core
(about 57 s a step, forward and backward); the loss on the sentence fell from
5.61 to 0.77:

> before: The lmproof package **is a package that provides a set of functions for
> the lmtest package.**

> after: The lmproof package **trains, fine-tunes, and serves Llama-style models in
> Lean 4 with no Python: its**

That is memorising one sentence, not learning anything general; it shows the
whole loop (load a public checkpoint, train adapters, merge, decode) running in
Lean on a real model.


## Evals (pipeline step 4)

`LMProof.Eval` computes the two measurements most benchmarks reduce to, as
EleutherAI's lm-evaluation-harness does:

* **Multiple choice**: each choice is a continuation of the context, scored by
  the summed log-probability of its tokens. `acc` counts the questions whose
  best choice is the answer; `acc_norm` divides each score by the choice's
  length in characters first. Tokenized as the harness does:
  `whole = encode (context ++ choice)`, and the continuation is `whole` after
  `|encode context|` tokens.
* **Bits per byte** of a text: the negative log-likelihood of every token after
  the first, in bits, over the text's UTF-8 length.

The context runs through the model once (`Decode.prefill`), and each choice
continues from that KV cache, so a choice costs only its own tokens; questions
are scored in parallel, one task each.

`scripts/make-eval-fixtures.py` takes the first 100 questions of the ARC-Easy
test split (allenai/ai2_arc, CC BY-SA 4.0) in the harness's `arc_easy` format
(`"Question: {q}\nAnswer:"`, choices `" {text}"`) into
`test/evals/arc-easy-100.jsonl`, and records SmolLM2-135M's scores in PyTorch
float64 (Hugging Face's float32 casts removed) into
`test/evals/smollm2-scores.safetensors`. `lake exe lmproof-eval [n]` scores the
first `n` questions in Lean and gates on: every choice's log-likelihood within
1e-9 of PyTorch's, the same questions right and wrong (for both `acc` and
`acc_norm`), and the text's log-likelihood within 1e-9. CI runs the first 20.

**Proved**, for the code that runs:

* `argmax_largest`, `argmax_first`: the pick has the highest score, and ties go
  to the first. So an item counts as right exactly when no choice scores higher
  than its answer and every choice before it scores lower (`judge_right`, and
  `judge_right_norm` for the normalised scores).
* `runWith_counts`: the accuracies are the numbers of items judged right over
  the number of items, and the scores come back in the items' order, though the
  items are scored in parallel.
* `scoreItem_eq` (`LMProof.EvalExact`): sharing the context's KV cache between
  the choices gives, bit for bit, the scores of running each choice in full with
  no cache. It rests on `prefill_logits`. `lmproof-eval` checks that the model
  has the sizes it assumes.
* `scoreItem_shuffle`: shuffling the choices shuffles the scores and picks the
  same choice, unless two tie for the first place. Then the first one is
  picked, so the order does matter.

The first needs the scores to be ranked by `<` (`Ranked`), which fails if one is
NaN. Lean's `Float` has no laws to prove that from, so `lmproof-eval` decides it
for every question it scores, and fails if it does not hold. Not proved: that
the model's log-likelihoods are the right ones. The comparison with PyTorch
tests that.

All 100 questions (399 choices), 12 minutes on the cloud container's 4 cores:

| | Lean | PyTorch float64 |
|---|---|---|
| ARC-Easy acc (100 questions) | 0.58 | 0.58 |
| ARC-Easy acc_norm | 0.52 | 0.52 |
| worst log-likelihood difference | 2.1e-13 | |
| questions judged differently | 0 | |
| bits per byte, 235-byte text | 0.6023 | nll differs by 1.4e-13 |

These are 100 questions, not the full 2,376-question test split, so they are a
check of the harness, not a benchmark score for SmolLM2.

## Mixture of experts (Roadmap 6, A3)

`LMProof.Moe` is a Mixtral-style sparse MoE layer in place of the decoder's MLP:

* **Routing**: the softmax of the router logits over all `E` experts, the top
  `k`, divided by their sum (Hugging Face's `MixtralTopKRouter`).
* **Dispatch and combine** (`dispatch`): each expert in turn gathers the rows
  routed to it, runs its SwiGLU MLP once on all of them, and adds each output
  times its row's weight back into the row (as `MixtralExperts` does with
  `index_add_`).
* **Load-balancing loss** (`auxLoss`): Switch Transformer's
  `E · Σₑ fₑ · Pₑ`, over the router logits of every layer, as Mixtral computes it.

`dispatch_eq_dense` proves that dispatch then combine equals the dense mixture,
every expert on every row weighted by its routing weight or `0`, for any row
type with an addition whose unit is the zero vector, any scalar action with
`0 • v = 0`, and any expert that works row by row. Standard axioms only (pinned
with `#guard_msgs`). On `Float`, `0 · y` can be `-0` or `NaN`, so there the
equality is tested: `lmproof-moe` compares the two on 40 random layers (2 to 8
experts, top 1 to 4), bit for bit.

The checkpoint is [TinyMixtral-4x248M-MoE](https://huggingface.co/Isotonic/TinyMixtral-4x248M-MoE)
(Apache 2.0; 12 layers, 4 experts, top 2, 2.8 GB of float32), fetched at a
pinned revision by `scripts/fetch-tinymixtral.sh`. `scripts/make-moe-fixtures.py`
records Hugging Face's `MixtralForCausalLM` in float64 into
`test/tinymixtral.safetensors`, with its float32 casts in RMSNorm, RoPE and the
router's softmax removed and the experts run eagerly. Results (12 tokens):

| Check | vs PyTorch float64 |
| --- | --- |
| router logits, every layer | 2.5e-15 relative |
| experts chosen, every row of every layer | the same |
| routing weights | 6.3e-15 |
| logits (466 vocabulary entries), log-sum-exp | 2.7e-15 relative, 1.6e-14 |
| load-balancing loss (2.362618) | equal; 5.9e-8 from Hugging Face's own float32 value |
| greedy continuation, whole sequence recomputed | the same 12 tokens (CI checks the first 4) |

A forward pass over 12 tokens takes about 20 s on one core.

The MoE layer is also an operation of `LMProof.Lower.Ops` (`moe`): a `Net`
with a `MoeSpec` (`Net.mixtral` builds one from Hugging Face names) runs its
MLPs through it, and `Lower.forwardRouted` returns every layer's router
logits too. On the reference instance it is `Moe.layer`, and `lmproof-moe`
checks `forwardRouted` equals `Moe.logits` bit for bit. On the three backends:

| Backend | How the layer runs | 4 small Mixtrals vs `Moe.logits` (logits, router logits) |
| --- | --- | --- |
| [libtorch](../lmproof-torch) | as Hugging Face: `softmax`, `topk`, renormalise, then per expert `index_select`, SwiGLU, `index_add` | 5.8e-15, 1.6e-15 |
| [XLA](../lmproof-jax) | one dense program: the top-k mask from rank comparisons, every expert on every row, weighted (`Moe.layerDense`) | 1.9e-15, 7.1e-16 |
| [tile kernels](../lmproof-tile) | router and experts as `Kernels.linear` and `Decoder.swiglu` launches on each expert's rows; routing and `Moe.dispatch` on the host | 2.6e-15, 1.2e-15 |

On libtorch, TinyMixtral-4x248M-MoE's 12 tokens match PyTorch's recorded
float64 values (router logits 4.4e-16, logits 1.0e-15, log-sum-exp 1.1e-14)
in 0.24 s, and 12 greedy tokens are the same (3 s). That check needs ~12 GB and
runs only where the checkpoint is fetched, not in CI. Gradients and training
for MoE come next; `Jax.grad` panics through an MoE layer rather than give a
wrong gradient.

## Multi-head latent attention (Roadmap 6, A4)

`LMProof.Mla` is DeepSeek's multi-head latent attention, in a DeepSeek-V3
decoder. Keys and values come from a small per-token latent
`cⱼ = RMSNorm(W_DKV hⱼ)` (`kv_lora_rank` wide): `kⱼ = [W_UK cⱼ, krⱼ]` and
`vⱼ = W_UV cⱼ` per head, where `krⱼ` is one RoPE key shared by all heads. A
cache need only hold `cⱼ` and `krⱼ`.

**Absorption, proved.** Since `q · (W_UK c) = (qᵀ W_UK) · c` and
`W_UV (Σ pⱼ cⱼ) = Σ pⱼ (W_UV cⱼ)`, a head can fold `W_UK` into its query,
attend over the latents and apply `W_UV` once, never forming keys or values.
`headAbsorbed_eq` proves the two forms of one head equal. It holds for any
query, latents and RoPE keys, any map from scores to weights (softmax, masked
or not), and over any `Lean.Grind.CommSemiring`. It is core Lean, using
`grind`'s ring normaliser, with the axioms pinned by `#guard_msgs`. `Float` is
not a semiring, so on `Float` the two forms are tested.

**The decoder** follows Hugging Face's `DeepseekV3ForCausalLM`:
- an optional query rank (`q_a_proj`, RMSNorm, `q_b_proj`);
- RoPE on interleaved pairs, with YaRN's blended frequencies and attention
  factor;
- softmax scale `1/√(nope + rope) · mscale²`;
- dense SwiGLU layers first, then DeepSeek's MoE. Its router takes sigmoid
  scores and adds a correction bias for choosing only. It keeps the best
  `topk_group` of `n_group` groups by their top-two sum and takes the top `k`
  experts in them. Their unbiased scores are renormalised and scaled. Shared
  experts are added, and `Moe.dispatch` combines.

`attendExpanded` is the attention as Hugging Face computes it, and
`attendAbsorbed` is the absorbed form.

The checkpoint is [yujiepan/deepseek-v3.1-tiny-random](https://huggingface.co/yujiepan/deepseek-v3.1-tiny-random)
at revision `d3186cb`. It has 2 layers, hidden size 8, 4 heads, query rank 32,
latent rank 384, and 32 experts with the top 8 chosen in 4 of 8 groups.
`scripts/fetch-tinydeepseek.sh` fetches it (9.9 MB, SHA-256 checked).
**Its weights are random.** No trained MLA model this small exists in the
stock Hugging Face format, so this checks the architecture, not a trained
model. (yujiepan/deepseek-v3-tiny-random was tried first, but its router bias
is all NaN.) `scripts/make-mla-fixtures.py` records Hugging Face's float64 run
in `test/tinydeepseek.safetensors`. It patches RMSNorm, YaRN and the router,
which Hugging Face keeps in float32, and uses SDPA attention.

| Check (`lmproof-mla`) | Result |
| --- | --- |
| absorbed = expanded head, 200 random integer heads (exact arithmetic) | equal |
| absorbed vs expanded, 12 random MLA models (with and without a query rank, YaRN, interleave; dense and MoE layers) | 1.8e-15 relative |
| DeepSeek routing: `k` distinct experts in at most `topk_group` groups, weights summing to the routed scale | true |
| tiny DeepSeek-V3.1 vs PyTorch float64: router logits, experts, weights | 1.1e-15 relative, the same, 1.7e-16 |
| logits (323 entries) and log-sum-exp, expanded / absorbed | 7.1e-16 / 8.9e-16 relative, 1.6e-14 |
| compressed cache vs the absorbed forward pass, 12 random models and the checkpoint | equal, bit for bit |
| greedy from the compressed cache, 12 tokens | the same as PyTorch (smallest top-two gap 1.3e-6) |

A forward pass takes 0.14 s. Mutations of the YaRN scale, the RoPE layout and
the router bias each make the checkpoint check fail. The random weights are
small, so the failures show up near 1e-3, not near 1.

**Decoding from the compressed cache** (`LMProof.MlaDecode`). For each past token a layer
keeps one row, `[cⱼ, krⱼ]`, and nothing else: no head's key or value is formed, for the
cache or for a step. `prefill_logits` (`LMProof.MlaExact`) proves that this gives the rows
of the absorbed `logits` on the whole sequence bit for bit, for any configuration, weights
and tokens. That includes the MoE layers, where the forward pass runs each expert once on
all the rows routed to it: `Moe.dispatch_eq_routed` shows, with no law of arithmetic, that
a row's output depends on that row alone. `prefill_size` gives the size:

| Numbers per token and layer | Compressed | Every head's key and value | Ratio |
| --- | --- | --- | --- |
| the tiny checkpoint (rank 384, RoPE 192; 4 heads) | 576 | 1,280 | 2.2 |
| DeepSeek-V3's shape (rank 512, RoPE 64; 128 heads, keys 128 + 64, values 128) | 576 | 40,960 | 71 |

The second row is arithmetic on the published configuration; that model was not run.
[`lmproof-kv`](../lmproof-kv) can keep these rows on an SSD.

**On the three frameworks.** In its absorbed form, MLA is causal attention with
a single key/value head over the latents. Keys are `[cⱼ, krⱼ]`, values are
`cⱼ`, and each head's query is `[qnₕ W_UKₕ, qrₕ]`. So a backend needs no MLA
kernel. `LMProof.MlaLower` writes the DeepSeek-V3 decoder once
(`Lower.forwardMla`). It uses `Ops` plus `MlaOps`: column slices, joins,
transposes, RoPE from given tables, attention with its own key and value
widths, and DeepSeek's MoE. `W_UKₕ` and `W_UVₕ` are slices of
`kv_b_proj`'s transpose, taken inside the program. On the reference instance,
it is 1.8e-15 from `Mla.logits`.

| Backend | MoE routing | random MLA models vs `Mla.logits` | tiny DeepSeek-V3.1 vs PyTorch (router, logits, greedy) |
| --- | --- | --- | --- |
| [libtorch](../lmproof-torch) | as Hugging Face (`sigmoid`, group `topk`, `scatter` mask, `topk`, `gather`) | 2.2e-15 | 1.2e-15, 6.4e-16; 12 tokens the same |
| [XLA](../lmproof-jax) | one dense program, every choice a rank from `compare` and `reduce` | 2.9e-15 | 1.8e-15, 1.1e-15; 12 tokens the same |
| [tile kernels](../lmproof-tile) | host (`routeDs`), experts as launches | 1.5e-15 | 1.3e-15, 5.7e-16; 2 tokens the same (interpreter: 2.6 min) |

Next come MLA gradients (XLA panics through `MlaOps` rather than return a wrong
gradient). The frameworks still recompute the whole sequence for each token.

## What the architectures' proofs share

`LMProof.Compose` proves once what several of the sections below need.

- **Stacks.** What every block preserves, the stack preserves (`stack_rel`). So if
  every block commutes with a change of its input, the stack does (`stack_commutes`:
  BERT's reordering, the EGNN's rotations and shifts), and blocks that compute the same
  can be swapped for each other (`stack_swap`: the Evoformer's residue order, and the
  fast forms of MoE and MLA for a whole network, `Moe.net_dispatch_eq_dense` and
  `Mla.net_absorbed_eq`).
- **Affine steps.** Steps `h ↦ A h + B` compose associatively, so the recurrence can be
  computed in halves (`scanDC`) or chunks (`chunked`), for steps that need not commute.
  Mamba's numbers and Gated DeltaNet's matrices are instances, and `scanNet_eq` carries
  either schedule to a network of any depth (`Mamba.net_parallel`,
  `DeltaNet.net_chunked`).

The Fourier neural operator's property does not pass to a stack this way: the
nonlinearity between two spectral layers makes frequencies that the grid cannot hold.
ViT's, CLIP's and the DiT's are about the input, the loss and the sampler, not the blocks.

## BERT (Roadmap 6, A5)

`LMProof.Bert` is BERT as Hugging Face's `BertForMaskedLM` computes it. The
word, position and token-type embeddings are summed and LayerNormed. Each layer
is post-LN: bidirectional multi-head attention with biases, then a GELU MLP.
The masked-LM head is a dense layer, GELU and LayerNorm, then the tied word
embeddings plus a bias. `Vocab.encode` is the uncased WordPiece tokenizer for
ASCII text. It refuses other text; `BertText.encode` reads any, with Unicode
tables for the accents, capitals and punctuation.

**Permutation equivariance, proved.** Without position embeddings an encoder
cannot see token order. `attnLayer_reorder` proves this for one multi-head
attention layer followed by any per-row map (projections, residuals,
LayerNorm, MLP): reordering the tokens by any permutation reorders the output
the same way. It holds over any `Lean.Grind.CommSemiring`, with any score map
and normaliser, and the key lemma is that a sum ignores order (`sumL_perm`).
`equivariant_encoder` extends it to a per-row embedding followed by any stack
of such layers. ProofFormer proves the single-head case for its own block with
Mathlib (`Block.run_perm`); this version is multi-head, in core Lean, and has
`#guard_msgs`-pinned axioms (`propext`, `Quot.sound`).

**erf.** Lean's core has no `erf`. `Bert.erf` uses the Maclaurin series below
`|x| = 1.5` and the continued fraction for `erfc` above it, and is within
5.6e-16 of PyTorch's on `[-8, 8]`. GELU's far negative tail uses `erfc`
directly. PyTorch's GELU cancels there, so it is compared relative to `max(1, |x|)`.

The checkpoint is [BERT-Tiny](https://huggingface.co/google/bert_uncased_L-2_H-128_A-2),
Google's 2-layer, 128-wide, 2-head uncased BERT, at revision `30b0a37`
(Apache 2.0, trained, 17.6 MB). `scripts/fetch-berttiny.sh` fetches it, and
`scripts/make-bert-fixtures.py` records Hugging Face's float64 run in
`test/berttiny.safetensors`. BERT has no float32 casts in Hugging Face, so
nothing is patched.

| Check (`lmproof-bert`) | Result |
| --- | --- |
| reordered layer = reordered output, 100 random integer layers and permutations | equal |
| erf, GELU vs PyTorch on 4001 points | 5.6e-16, 4.3e-16 |
| BERT-Tiny without positions, 8 random sequences and permutations | 1.0e-15 relative (with positions: at least 0.36 apart) |
| WordPiece ids, prompt and 4 sentences | the same as `BertTokenizer` |
| hidden states, logits (377 entries), log-sum-exp, 9 tokens | 1.2e-15, 2.6e-15 relative, 4.6e-14 |
| "The capital of France is [MASK]." top 5 | france, spain, germany, algeria, canada (the same) |

A forward pass takes 0.4 s.

**On the three frameworks.** An encoder needs four operations the decoder
did not: a bias row, LayerNorm, the erf GELU and attention with no mask.
`LMProof.BertLower` names them (`class EncOps`) and writes
`Lower.forwardBert` once against `Ops` and `EncOps`; over the reference
instance it equals `Bert.mlmLogits` bit for bit (checked in `lmproof-bert`).
libtorch has all four (`add`, `layer_norm`, `gelu`, `softmax`). XLA's `erf`
comes from CHLO. tileproof's IR has neither `erf` nor a select, so its new
`Encoder.gelu` kernel runs both of `Bert.erf`'s formulas (the series and the
continued fraction, as loops) on every entry and blends them with 0/1 masks
made of `relu` and `min`. LayerNorm is tileproof's example kernel
`Examples.layerNorm`, and unmasked attention is `Decoder.causalAttention`
with an all-zero mask.

| Backend | 6 random encoders vs `Bert.mlmLogits` | BERT-Tiny vs PyTorch (logits, log-sum-exp, top 5 at [MASK]) |
| --- | --- | --- |
| libtorch | 2.3e-15 | 1.2e-15, 2.5e-14, the same |
| XLA (CPU) | 3.3e-15 | 1.5e-15, 2.8e-14, the same |
| tileproof (interpreter) | 3.8e-15 | 1.8e-15, 3.9e-14, the same (11 s) |

The BERT ops are forward only: XLA panics through them rather than return a
wrong gradient.

## Vision Transformer (Roadmap 6, A6)

`LMProof.Vit` is ViT as Hugging Face's `ViTForImageClassification` computes
it. An image of `C × (Gh·p) × (Gw·p)` pixels becomes `Gh·Gw` tokens of
`C·p·p` numbers each; the patch embedding (a `p × p` convolution with stride
`p`) is then one linear map per token. A class token goes first, position
embeddings are added, and a pre-LN encoder of BERT's pieces follows
(LayerNorm, attention over every token, residual; LayerNorm, GELU MLP,
residual). The class token's final state, LayerNormed, is classified.

**Patchify is a bijection, proved.** `Grid.toPatch` sends pixel
`(c·H + y)·W + x` to token `(y/p)·Gw + x/p` and feature
`(c·p + y%p)·p + x%p`; `Grid.ofPatch` sends a (token, feature) pair back.
`ofPatch_toPatch` and `toPatch_ofPatch` prove each undoes the other (for
`p, Gw > 0`), `toPatch_lt` and `ofPatch_lt` that both stay in range, and on
arrays `unpatchify_patchify` and `patchify_unpatchify` follow. Core Lean,
`Nat` division lemmas only; the axioms are pinned with `#guard_msgs`.

The checkpoint is [ViT-Tiny](https://huggingface.co/WinKawaks/vit-tiny-patch16-224)
(`WinKawaks/vit-tiny-patch16-224`, revision `77d1485`, Apache 2.0: timm's
ViT-Ti/16, ImageNet-21k then ImageNet-1k, 12 layers, 192 wide, 3 heads,
22.9 MB). The test photo is a puppy (picsum.photos id 237, Unsplash licence),
from the copy transformers' own tests use. `scripts/fetch-vittiny.sh` fetches
both; `scripts/make-vit-fixtures.py` resizes the photo as
`ViTImageProcessor` does and stores its 8-bit pixels (so Lean needs no JPEG
decoder) with Hugging Face's float64 run in `test/vittiny.safetensors`.
Hugging Face's eager ViT attention takes its softmax in float32, so the
fixture uses SDPA.

| Check (`lmproof-vit`) | Result |
| --- | --- |
| `patchify` vs the convolution's layout as six loops; both round trips, 200 random grids | equal, exact |
| embeddings (class token and three patches) | 5.7e-16 relative |
| final class-token state, all 1000 logits | 7.5e-15, 4.5e-15 relative |
| top 5 | flat-coated retriever, Labrador retriever, kelpie, groenendael, curly-coated retriever (the same) |

A forward pass of the 197 tokens takes 19 s on one core.

**On the three frameworks.** `LMProof.VitLower` writes `Lower.forwardVit`
once against `Ops`, `EncOps` and `VitOps` (stack rows, view as another
shape). Patchify is a gather: seen as rows of `p` pixels, each token is
`C·p` rows of the image (`patchRows`, checked equal to `Grid.patchify`), so it
is `Ops.embed`, and so are the class token's place, the positions and the
class-token rows at the end. Over the reference instance it is `Vit.logits`
bit for bit.

| Backend | 6 random models vs `Vit.logits` | ViT-Tiny vs PyTorch (logits, top 5) |
| --- | --- | --- |
| libtorch | 8.8e-16 | 1.2e-15, the same |
| XLA (CPU) | 1.4e-15 | 4.3e-15, the same |
| tileproof (interpreter) | 8.4e-16 | 3.9e-15, the same (18 min, so run by hand) |
## CLIP (Roadmap 6, A7)
`LMProof.Clip` is CLIP as Hugging Face's `CLIPModel` computes it. The image
tower is a ViT (patches by `Vit.Grid.patchify`, no patch bias, a LayerNorm
before the encoder); the text tower is a causal pre-LN encoder whose output
at the end-of-text token is the caption's embedding. Both are projected
without bias and normalised; the logits are `exp(logit_scale)` times the
dot products, and the loss is the mean of the cross-entropy over captions and
over pictures.
**The loss is symmetric in the two encoders, proved.** `clipLoss_swap`: with
the towers' roles swapped, the similarity matrix is the transpose
(`sim_swap`), so the two cross-entropies trade places and the sum is the
same. It holds for any dot product and addition that commute, with any
cross-entropy. IEEE addition and multiplication commute, so on `Float` the
swap is exact, and `lmproof-clip` checks it bit for bit.
The checkpoint is [TinyCLIP](https://huggingface.co/wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M)
(`wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M`, revision `a2a8c6e`, MIT:
Microsoft's TinyCLIP, distilled from OpenAI's CLIP; a 10-layer image tower
and a 3-layer text tower, 256 wide, 93.8 MB). The two pictures are the puppy
and a car (Apache 2.0) from transformers' test fixtures.
`scripts/make-clip-fixtures.py` resizes and crops them as
`CLIPImageProcessor` does, stores the 8-bit pixels and the captions' token
ids, and records Hugging Face's float64 run (SDPA: the eager attention takes
its softmax in float32). CLIP's tokenizer (lower-cased BPE with an
end-of-word marker) is not ported yet, so the ids come from Hugging Face.
`LMProof.Safetensors` now reads `I64` tensors, which CLIP checkpoints carry
for their position ids.
| Check (`lmproof-clip`) | Result |
| --- | --- |
| the swap on 100 random batches: similarity matrix transposed, loss | the same, bit for bit |
| image embeddings (2 pictures), text embeddings (3 captions) | 1.9e-15, 1.7e-15 relative |
| logits, 3 captions × 2 pictures | 1.9e-15 relative |
| contrastive loss on the two pairs | 1.7e-3, 7.6e-13 relative |
| each picture's best caption | "a photo of a dog" for the puppy, "a photo of a car" for the car |
Both towers take 50 s on one core.

**On the three frameworks.** `LMProof.ClipLower` writes both towers once
against `Ops`, `EncOps` and `VitOps`: the image tower is `forwardVit`'s path
without the patch bias and with the LayerNorm before the encoder, the text
tower's attention is `Ops.attention` (the decoder's causal attention), and
its pooling is a gather of each caption's end-of-text row. The logits and the
loss stay on the host. No new operations or kernels. Over the reference
instance both towers equal `Clip`'s bit for bit.

| Backend | 6 random models: image, text embeddings | TinyCLIP vs PyTorch (image, text, logits, loss) |
| --- | --- | --- |
| libtorch | 6.1e-16, 9.8e-16 | 1.1e-15, 7.8e-16, 8.5e-16, 2.4e-13; captions right |
| XLA (CPU) | 5.1e-16, 6.1e-16 | 9.7e-16, 9.7e-16, 4.2e-16, 7.6e-13; captions right |
| tileproof (interpreter) | 6.2e-16, 5.9e-16 | 7.7e-16, 1.3e-15, 1.1e-15, 7.6e-13; captions right (about 40 min, so run by hand) |
## Mamba (Roadmap 6, A8)
`LMProof.Mamba` is Mamba as Hugging Face's `MambaForCausalLM` computes it:
RMSNorm, the mixer and a residual per layer, with no attention. The mixer
splits each token into `x` and a gate `z`, runs a causal depthwise
convolution and SiLU over `x`, makes an input-dependent step size `Δ` and
`B`, `C` from it, and runs for every channel and state the recurrence
`h_t = exp(Δ_t A) h_{t−1} + Δ_t B_t x_t`, read out by `C_t` plus a skip `D x_t`,
gated by `SiLU(z)`.
**The parallel scan equals the recurrence, proved.** A step `h ↦ a·h + b`
is the pair `(a, b)`; two steps compose to `(a₁a₂, a₂b₁ + b₂)`, which is
associative (`Compose.comb_assoc`). `scanDC` scans each half of the sequence on its
own and composes the left half's total onto the right half's prefixes, the
shape of a parallel scan on hardware. `scanDC_states` proves its states are
exactly the step-by-step recurrence's (`seqScan`), over any commutative
semiring, in core Lean.
`stepDecode` runs the model one token at a time, keeping only each layer's
last three convolution inputs and its `1536 × 16` state: Mamba's
constant-memory decoding, the counterpart of a KV cache that does not grow.
The checkpoint is [Mamba-130M](https://huggingface.co/state-spaces/mamba-130m-hf)
(`state-spaces/mamba-130m-hf`, revision `1e76775`, Apache 2.0 as
`state-spaces/mamba-130m`: 24 layers, 768 wide, state 16, trained on the
Pile, 517 MB). Its GPT-NeoX tokenizer loads through `HfTokenizer` unchanged.
Hugging Face's Mamba casts to float32 even in a float64 model (`.float()` in
the scan, RMSNorm, `residual_in_fp32`), so `scripts/make-mamba-fixtures.py`
keeps float64 through all three for a true float64 reference.
| Check (`lmproof-mamba`) | Result |
| --- | --- |
| parallel scan vs recurrence, 300 random recurrences | equal on integers; 1.1e-15 relative on Float |
| prompt ids (GPT-NeoX BPE) | the same as Hugging Face's |
| logits at 366 entries, log-sum-exp, 7 tokens | 1.2e-14 relative, 4.9e-13 |
| the same with the parallel scan | 1.4e-14 |
| token by token with the constant-size state | the whole-sequence logits, bit for bit |
| 8 greedy tokens | " a good example of a theorem that is" (the same) |
A forward pass of 7 tokens takes 4.5 s on one core.

### Mamba on the three frameworks

`LMProof.MambaLower` writes `Mamba.logits` once over `Ops`, `EncOps.bias`,
`MlaOps.narrow` and `MambaOps` (`conv`, `silu`, `softplus`, `scan`); the
reference instance is `Mamba.logits` bit for bit (`lmproof-mamba`). Each
backend picks its own scan order, which only moves the rounding:

| Backend | The scan | 6 random models | Mamba-130M vs PyTorch float64 |
| --- | --- | --- | --- |
| libtorch | log-depth doubling over the whole `n × di × N` state | 1.2e-15 | 4.5e-15 |
| XLA | the same, traced to StableHLO | 1.3e-15 | 6.5e-15 |
| tileproof | chunked (`TileProof.Ssm`: local scans, totals, fix-up) | 1.0e-15 | 5.0e-15 (about 2 min) |

## Gated DeltaNet (Roadmap 6, A9)

Linear attention keeps a `dk × dv` state per head instead of a cache that
grows. The gated delta rule updates it per token,
`S_t = (I − β k kᵀ) · e^g S_{t−1} + β k vᵀ`, and reads it out with the
query, `o_t = S_tᵀ q`: the state decays by `e^g` and moves its prediction for
`k` a fraction `β` of the way to `v`.

**The chunked form equals the recurrent form, proved.** A step is affine in
the state, `S ↦ A S + B`, but `A` is a matrix, so steps do not commute as
Mamba's scalars do. `LMProof.DeltaNet` proves the result for any `R` acting
on `M` with the laws of a module (`Lawful`). Steps compose associatively
(`comb_assoc`). `chunked` cuts the sequence into chunks: each chunk's prefix
maps and total use only that chunk's steps, and only the totals pass from
chunk to chunk. `chunked_eq` proves its states are exactly the recurrence's.
Core Lean; the axioms are `propext` and `Quot.sound`.

`LMProof.Qwen35` is Qwen3.5's text model as Hugging Face's
`Qwen3_5ForCausalLM` computes it. Three of every four layers are Gated
DeltaNet:

- a causal convolution and SiLU over `q, k, v`, and L2-normalised heads;
- `β = σ(b)` and `g = −exp(A_log) · softplus(a + dt_bias)`;
- per-head RMSNorm gated by `SiLU(z)`.

The fourth is attention with RMSNorm on each query and key head, RoPE on a
quarter of each head, and an output gate `σ(gate)`. `stepDecode` runs the
model one token at a time. Each DeltaNet layer keeps a constant-size state
(its convolution window and one matrix per head); each attention layer keeps
a KV cache.

The checkpoint is [Qwen3.5-0.8B-Base](https://huggingface.co/Qwen/Qwen3.5-0.8B-Base)
(revision `dc7cdfe`, Apache 2.0): 24 layers, 1024 wide, 1.7 GB of bfloat16.
Only the text model is read, not the vision tower. In float64 it takes about
9 GB here.

Qwen's tokenizer uses a different pre-tokenizer regex from GPT-2's.
`HfTokenizer` now has it (`qwenLens`: letters with marks, one digit at a
time, newlines kept with punctuation) and picks it from `tokenizer.json`.
`LMProof.Unicode` gains the mark table. The round-trip theorem is unchanged.

Hugging Face's code casts to float32 in its norms, rotary tables and both
delta-rule implementations. `scripts/make-qwen35-fixtures.py` patches those
casts out, so the reference is true float64.

| Check (`lmproof-deltanet`, `lmproof-hf-tok`) | Result |
| --- | --- |
| chunked vs recurrent, 200 random sequences of matrix steps | equal on integers; 3.7e-16 relative on Float |
| the rule, one head: chunked (dense steps) vs token by token (rank-one updates) | 1.7e-15 |
| Qwen's tokenizer: 20 texts and the two corpus files (28,457 tokens) | ids identical to `tokenizers` 0.23.3 |
| Qwen3.5-0.8B-Base, 5 tokens: logits at 338 entries, log-sum-exp | 4.5e-15 relative, 2.5e-14 |
| layer 0 with the chunked rule (chunks of 3) | 7.3e-16 |
| token by token, constant-size DeltaNet states and KV caches | the whole-sequence logits, bit for bit |
| 8 greedy tokens | " a powerful tool for verifying the correctness of" (the same) |

A forward pass of 5 tokens takes 18 s on one core; the 13 decoding steps take 48 s.

### Gated DeltaNet on the three frameworks

`LMProof.Qwen35Lower` writes `Qwen35.logits` once over `Ops`, `MlaOps`
(`narrow`, `concat`, `ropeWith`), `VitOps.view`, `MambaOps` (`conv`, `silu`)
and `DeltaOps` (`l2norm`, `sigmoidMul`, and `delta`, the rule on every value
head). `qwenWeights` prepares the weights on the host (`1 + w` for the shifted
norms, a zero convolution bias). The reference instance is `Qwen35.logits`
bit for bit, on random models and on the whole Qwen3.5-0.8B-Base
(`lmproof-deltanet`).

A backend groups the rule's steps as it likes; only the rounding moves.
libtorch and XLA compose the steps as affine maps by a log-depth doubling
scan (regrouping by `comb_assoc`). tileproof runs `DeltaNet.chunked`'s
shape: each chunk from zero with its prefix maps, the totals in order, then a
fix-up.

The whole model in float64 does not fit twice in memory, so the backends check
its first 4 layers (3 Gated DeltaNet, 1 gated attention), then the final norm
and the head, against PyTorch float64 on the same truncated model
(`test/qwen35-4layers.safetensors`, `make-qwen35-fixtures.py prefix`).
`Safetensors.load` can decode only the tensors it is asked for.

| Backend | The rule | 6 random models | Qwen3.5-0.8B-Base, 4 layers, vs PyTorch float64 |
| --- | --- | --- | --- |
| lmproof (reference instance) | token by token | bit for bit | 3.4e-15 |
| libtorch | doubling scan of affine steps, batched `matmul` | 8.5e-15 | 1.3e-15 |
| XLA | the same, traced to StableHLO | 2.6e-15 | 1.9e-15 |
| tileproof | chunked (`TileProof.Delta`: chunks from zero, carry, fix-up) | 1.7e-14 | 2.2e-15 (about 5 min) |

## Diffusion transformer with flow matching (Roadmap 6, A10)

Flow matching joins a data point `x₀` to noise `ε` by the straight path
`x_σ = (1 − σ) x₀ + σ ε`, whose velocity is `ε − x₀` all along it. A model
learns that velocity (the loss `‖v(x_σ, σ) − (ε − x₀)‖²`, `fmLoss`), and
sampling runs the learned field from noise at `σ = 1` to `σ = 0` with Euler
steps `x ← x + (σ' − σ) v(x, σ)`, diffusers' `FlowMatchEulerDiscreteScheduler`.

**The sampler step is the Euler step of the field, proved exact on the
path.** `Dit.sample` is written once, generic in the state and the field, and
the Float sampler is that same function. Over any commutative ring, one Euler
step along the exact velocity lands on the path between any two noise levels
(`euler_on_path`). So for any schedule the sampler ends on the path
(`sample_exact`), and from pure noise it reaches `x₀` itself
(`sample_exact_to_data`). Euler's method makes no error on a straight line;
a learned field is only as good as its fit. Core Lean (`grind`).

`Dit.forward` is diffusers' `SD3Transformer2DModel`, the multimodal DiT of
Stable Diffusion 3:

- `p × p` patches embedded linearly, plus 2-D sine-cosine position
  embeddings cropped from the centre of a larger table;
- a conditioning vector from the timestep's sinusoidal embedding and the
  pooled text embedding, each through an MLP;
- blocks that run image and text tokens with their own weights through one
  joint attention;
- adaLN-Zero: unweighted LayerNorms shifted and scaled, and residual branches
  gated, by linear maps of `SiLU(c)`; the last block reads the text but does
  not update it;
- an adaptive LayerNorm, a linear map, and patches back to a latent.

`guided` is classifier-free guidance, `v_u + g (v_c − v_u)`. `schedule`
reproduces the scheduler's noise levels, including its quirk of shifting the
lowest level twice.

No small trained SD3 transformer is published in diffusers' format. The
checkpoint is the transformer of
[hf-internal-testing/tiny-sd3-pipe](https://huggingface.co/hf-internal-testing/tiny-sd3-pipe)
(revision `309fbef`), the random-weight pipeline diffusers tests its SD3 code
against. It has one layer, which is the last, context-free kind. So
`scripts/make-dit-fixtures.py` also saves a 3-layer random model
(`test/sd3-random.safetensors`, 140 KB, patch 2) that has two full joint
blocks. diffusers computes the timestep embedding in float32; the fixture
script patches it to float64.

| Check (`lmproof-dit`) | Result |
| --- | --- |
| the schedule, 4 steps, shift 3 | diffusers' float32 sigmas to 2.2e-8 |
| the sampler along the exact field, 1 to 8 steps | `x₀` to 2.2e-16 (exact over rings) |
| random 3-layer SD3 transformer: velocity, 4 guided Euler steps, loss at σ = 0.3 | 8.5e-16, 8.2e-15, 7.3e-16 relative |
| tiny-sd3-pipe's transformer: the same | 4.4e-16, 5.3e-16, 6.4e-16 |

### DiT on the three frameworks

`LMProof.DitLower` writes `Dit.forward` and `Dit.guided` once over `Ops`,
`EncOps` (`bias`, `attentionBi`), `MlaOps` (`narrow`, `transpose`),
`VitOps`, `MambaOps.silu`, and three more operations, `DitOps`: `modulate`
(adaLN), `gated` (the gated residual) and `geluTanh`. Patches, the position
crop and the two halves of the joint attention are gathers and views. The
timestep's embedding is made on the host, and the sampler stays there:
`Dit.sampleM`, the sampler with the backend's field in `IO`, is `Dit.sample`
when the field is pure (`sampleM_pure`). The reference instance is
`Dit.forward` bit for bit (`lmproof-dit`).

| Backend | `DitOps` | random 3-layer SD3: velocity, 4 guided steps, loss | tiny-sd3-pipe: the same |
| --- | --- | --- | --- |
| lmproof (reference instance) | `Dit.modulate`, `Dit.gated` | bit for bit | bit for bit |
| libtorch | `layer_norm` with no weights, broadcasts, `gelu(approximate="tanh")` | 8.5e-16, 6.6e-15, 2.9e-16 | 3.5e-16, 3.3e-16, 6.4e-16 |
| XLA | `reduce`, `rsqrt`, StableHLO's `tanh` | 8.5e-16, 6.9e-15, 2.9e-16 | 4.4e-16, 4.0e-16, 6.4e-16 |
| tileproof | `TileProof.Dit.modulate`, `Ssm.addMulRow`, `TileProof.Dit.geluTanh` | 8.5e-16, 7.8e-15, 5.8e-16 | 4.4e-16, 4.0e-16, 6.4e-16 (2.3 s for both) |

All against diffusers float64, relative.

**Training the field, on libtorch's autograd** (`lmproof-torch-check`). The
lowering keeps torch's graph, so `backward` on the flow-matching loss gives
every weight's gradient. On the random 3-layer model at the usual scale (the
fixture's weights over 4), 4 latents at noise levels 0.2 to 0.8: the
gradient matches 5-point finite differences of the Lean `Dit.forward` to
8.8e-12 (24 weights over every kind of tensor, relative to the largest), and
100 steps of SGD take the loss from 1.03 to 0.30. This checks training on one
framework; lmproof has no gradient of its own for the DiT (no VJPs written,
unlike A1).

Not done yet: a VAE to turn latents into pixels, and gradients on XLA and
tileproof.

## Fourier neural operator (Roadmap 6, A11)

A Fourier neural operator maps a function to a function. A pointwise MLP
lifts the input channels to `width`. Then come blocks of a **spectral
convolution**: transform to Fourier space, keep only the lowest modes,
multiply each kept mode by its own `width × width` complex matrix, and
transform back. Each block adds a pointwise linear skip, with GELU between
blocks. A pointwise MLP projects to the output channels. `Fno.forward` is
neuraloperator 0.3.0's `FNO` in 2-D, the version The Well trained with:
`rfftn` and `irfftn` with `norm="forward"`, the row frequencies
`−m₁/2 … m₁/2 − 1` and the column frequencies `0 … m₂/2` kept, and the spectral
bias added after the inverse. The transforms are written as sums over the grid
for the kept modes only, columns then rows, so the cost is the grid times the
modes. There is no FFT.

**Discretisation invariance is proved.** `norm="forward"` makes the
coefficients the function's own, not the grid's. Over any field with a
primitive `N`-th root of unity `ω` (in ℂ, `ω = e^{2πi/N}`), the `N` samples of
`Σ_{k<K} c_k ω^{kn}` have coefficients `c_k` for every `N ≥ K`
(`coef_sample`). It follows from the roots-of-unity sum `geom_root` with
exchanged finite sums. So a spectral layer maps the samples of a band-limited
function on any fine enough grid to the samples of one function, the one with
coefficients `w_k c_k` (`spectral_sample`). The layer is an operator on
functions, not on grids. The proof is core Lean with `grind` over
`Lean.Grind.Field`. Its axioms are `propext`, `Classical.choice` and
`Quot.sound`. It is stated in one dimension with nonnegative frequencies; the
2-D layer is that one applied along each axis.

The checkpoint is
[polymathic-ai/FNO-turbulent_radiative_layer_2D](https://huggingface.co/polymathic-ai/FNO-turbulent_radiative_layer_2D)
(revision `49357c8`). It is trained on The Well's 2-D turbulent radiative
layer: 16 input channels (4 time steps of 4 fields), 4 outputs, 4 blocks of
128 channels, 16 × 16 modes. The model card gives no licence. It was trained
on 128 × 384 grids; the check runs it on 32 × 48, which an FNO allows, on
random inputs, as The Well's data files are gigabytes of HDF5.
`scripts/make-fno-fixtures.py` also saves a small random FNO
(`test/fno-random.safetensors`, 80 KB). neuraloperator builds the spectral
output in complex64 whatever the input dtype, so the script makes it
complex128.

| Check (`lmproof-fno`) | Result |
| --- | --- |
| a random FNO (3 blocks of 8 channels, 6 × 6 modes), 16 × 20 grid | 1.3e-15 relative |
| The Well's FNO, 32 × 48 grid | 2.2e-15 relative; 15 s |
| a band-limited function's spectral convolution on 16 × 20 and on 32 × 40, at the shared points | 3.8e-16 relative |

### FNO on the three frameworks

`LMProof.FnoLower` writes `Fno.forward` once over `Ops` (`linear`, `add`),
`EncOps` (`bias`, `gelu`), `MlaOps.transpose`, and one more operation,
`FnoOps.spectral`. Activations are points × channels, so every 1 × 1
convolution is a `linear`. `fnoWeights` prepares the weights on the host: the
1 × 1 weights as matrices, and the spectral bias split by block. The
reference instance is `Fno.forward` bit for bit (`lmproof-fno`).

| Backend | The spectral convolution | random FNO, 16 × 20 | The Well's FNO, 32 × 48 |
| --- | --- | --- | --- |
| lmproof (reference instance) | sums over the grid for the kept modes | bit for bit | bit for bit |
| libtorch | `rfftn`, `index_select` and `narrow` of the kept modes, `einsum`, `irfftn` | 9.4e-16 | 1.9e-15 |
| XLA | `dot_general`s with the DFT's matrices for the kept modes, the contraction batched over modes | 1.2e-15 | 2.4e-15 |
| tileproof | `Examples.matmul` with the same matrices, one product per mode | 1.3e-15 | 2.0e-15 (15 min, `LMPROOF_TILE_FNO=1`; CI runs the random one) |

All against neuraloperator float64, relative. libtorch uses a real FFT. XLA
and tileproof use the DFT as matrices; StableHLO's `fft` would need complex
types, which the tracer does not have yet.

## E(n)-equivariant graph network (Roadmap 6, A12)

An EGNN passes messages over a graph of points, each with features and a
position. A message depends on the two features and the squared distance
between the points. Each point moves along its differences to its
neighbours, each weighted by a function of the message. The features update
from the messages. A VN-EGNN adds a few **virtual nodes** with positions of
their own. Each layer passes messages atoms → atoms, atoms → virtual nodes,
then virtual nodes → atoms. `Egnn.forward` is owkin's VN-EGNN as
`torch_geometric` runs it: a graph-wide LayerNorm of the features at each end
of the edges, the distance (not squared) into the message MLP, `CoorsNorm` (the
unit direction times a learnt scale), mean aggregation and a residual.

**E(n) equivariance is proved.** Over any field, take any orthogonal `Q`
(`QᵀQ = 1`, so rotations and reflections) and any shift `t`. Moving every
input point by `x ↦ Q x + t` leaves every message unchanged and moves every
output point by the same map (`conv_equivariant`). This holds whatever the
message, weight and update functions are, provided they see the positions
only through squared distances. The orthogonal map keeps lengths
(`sqNorm_act`) and commutes with the weighted sums (`act_sum`). So a
VN-EGNN of any depth is equivariant (`run_equivariant`): rotate, reflect or
shift a protein and the features stay put while the virtual nodes move with
it. The proof is core Lean with `grind` over `Lean.Grind.Field`. Its axioms
are `propext`, `Classical.choice` and `Quot.sound`. The proof does not cover
Float rounding. The square root, `max(‖v‖, ε)` and the LayerNorm sit inside
the functions, so the proof covers them as they are.

The checkpoint is
[owkin/apholo8-egnn](https://huggingface.co/owkin/apholo8-egnn) (revision
`aebac72`, MIT). It is trained on scPDB and CryptoBench to find protein binding
sites: 5 layers, 100 features, 8 virtual nodes that end on the pockets.
Its input is a residue's Cα position (divided by 5, as owkin's predictor
does) plus 2581 features: ESM-2 3B's 2560 and a one-hot residue type.
The check runs it on a made-up protein of 32 residues: a noisy α-helix,
random residue types and random stand-ins for the ESM-2 embeddings, which
would need a 3B-parameter model. The graph has each residue's 10 nearest
residues within 10 Å, and joins all residues both ways to 8 virtual nodes
on a Fibonacci sphere. `scripts/make-egnn-fixtures.py` runs owkin's own
`VNEGNN` (from [owkin/apholo-egnn](https://github.com/owkin/apholo-egnn) at
`f668b79`) in float64 on it.

| Check (`lmproof-egnn`) | Result |
| --- | --- |
| per-residue binding-site logits, vs owkin's code | 2.3e-15 relative |
| virtual-node positions | 2.1e-15 relative |
| virtual-node features | 4.0e-15 relative |
| virtual-node confidence logits | 8.1e-15 relative; the forward takes 0.8 s |
| E(3) equivariance in Float: positions reflected, rotated and shifted; logits and features unchanged, virtual nodes moved | 2.5e-15 relative at worst |

### VN-EGNN on the three frameworks

`LMProof.EgnnLower` writes `Egnn.forward` once over `Ops` (`embed` gathers the
rows at each end of the edges, `linear`, `add`, `scale`), `EncOps.bias`,
`MlaOps.concat`, `MambaOps.silu`, and four more operations, `EgnnOps`: the
graph-wide LayerNorm, row lengths, `CoorsNorm` times the position weight,
and the mean over each destination's incoming edges. The reference instance
is `Egnn.forward` bit for bit (`lmproof-egnn`).

| Backend | The mean over edges | worst of the four outputs |
| --- | --- | --- |
| lmproof (reference instance) | sums in edge order, then `/ deg` | bit for bit |
| libtorch | `index_add`, divided by the counts | 3.6e-15 |
| XLA | `dot_general` with an `Nd × E` matrix of `1/deg` (`Lower.meanMatrix`) | 9.1e-14 |
| tileproof | `Examples.matmul` with the same matrix; `Egnn.graphNorm`, `rowNorm` and `coors` are new kernels | 9.5e-14 (14 s) |

All against owkin's code in float64, relative, on the made-up protein. XLA
and tileproof are 25 times further off than libtorch, but well inside the
1e-12 bound. The `1/deg` weights are not the cause: the reference instance
with the same weights stays at 8e-15. I have not found the cause yet.
## Evoformer (Roadmap 6, A13)
AlphaFold 2's Evoformer keeps two states: one for each residue and a **pair
representation** for each pair of residues. A block lets each state update
the other. In the pair state it passes information around triangles of
residues. A triangle multiplicative update combines the edges `ik` and `jk`
(outgoing) or `ki` and `kj` (incoming) into `ij`. Triangle attention lets
`ij` attend over the `ik` with a bias from `jk` (around the starting node),
or over the `kj` (around the ending node). ESMFold runs the block on one
sequence instead of an alignment. The MSA stack becomes attention over the
residues with a bias from the pair state, and the outer product mean becomes
`SequenceToPair`. `Evoformer.block` is transformers'
`EsmFoldTriangularSelfAttentionBlock` with no mask.
**Order independence is proved.** Every step of the block is pointwise in a
residue or a pair, except for sums over all residues `k`: attention's
numerators and normalisers, and the triangle products. Over any commutative
ring, a sum over a list does not depend on the list's order (`sumL_perm`, by
induction on `List.Perm`). So a block built from such steps (`Stage`: any
pointwise functions of the state and of sums over the residues) gives every
residue and pair the same state whatever order the residues are listed in
(`run_perm`). In other words, the block is equivariant under relabelling
the residues. The proof is core Lean with `grind`. Its axioms are `propext`,
`Classical.choice` and `Quot.sound`. The link from the Float block to
`Stage` is by construction, not proved. The Float softmax also subtracts the
maximum, which is likewise a function of the whole list. `lmproof-evoformer`
checks the relabelling numerically with ESMFold's weights.
The checkpoint is the first of the 48 blocks of
[biohub/esmfold_v1](https://huggingface.co/biohub/esmfold_v1)'s trunk
(formerly facebook/esmfold_v1, revision `75a3841`, MIT): 1024-wide residue
states with 32 heads, and 128-wide pair states with 4 heads, 57 MB. The
checkpoint is one 8.4 GB PyTorch zip, so `scripts/fetch-esmfold.sh` downloads
only that block's byte ranges. They are listed in
`scripts/esmfold-block0.ranges`, and the script writes them after the header
`scripts/esmfold-block0.json` as a safetensors file, SHA-256 checked. The
ranges came from the zip's central directory and `data.pkl`, read once with a
restricted unpickler. `scripts/make-evoformer-fixtures.py` runs transformers'
block in float64 on random states for 10 residues.
| Check (`lmproof-evoformer`) | Result |
| --- | --- |
| ESMFold's first trunk block, 10 residues, vs transformers float64 | residue state 2.0e-15, pair state 4.4e-15 relative; 0.8 s |
| the block on residues listed in another order vs the reordered output | 3.1e-16, 1.2e-15 relative |

### The Evoformer block on the three frameworks

`LMProof.EvoformerLower` writes `Evoformer.block` once over `Ops` (`linear`,
`add`, `scale`, and `embed` to reorder rows: the transposed pair state, and
the two residues of each pair), `EncOps` (`bias`, `layerNorm`),
`MlaOps.narrow` and `concat`, `DeltaOps.sigmoidMul` for every gate, and four
more operations, `EvoOps`: an entrywise product, ReLU, attention with a
per-head bias shared by groups of rows, and the triangle product.
`evoWeights` splits the residue attention's fused projection into `q`, `k`
and `v` on the host. The reference instance is `Evoformer.block` bit for
bit (`lmproof-evoformer`).

| Backend | Attention and the triangle products | residue state | pair state |
| --- | --- | --- | --- |
| lmproof (reference instance) | loops | bit for bit | bit for bit |
| libtorch | `matmul` batched over groups and heads; a batched `matmul` over the channels | 7.6e-17 | 5.8e-16 |
| XLA | `dot_general`s batched the same way | 6.1e-16 | 2.8e-15 |
| tileproof | `Decoder.causalAttention` per group and head, the bias as its mask; `Examples.matmul` per channel; the new `Evoformer.mulMat` | 1.1e-15 | 2.3e-15 (11 s) |

All against transformers in float64, relative, on 10 residues.

## TAMEV-Micro: a tiny decision model

[TAMEV-Micro](https://huggingface.co/Tamkimd/tamev-micro-minilm) (Apache 2.0,
22.8M parameters) picks one of a list of options for a context, with
calibrated probabilities: which queue handles a ticket, yes or no, a rating
from 1 to 5. The options are an argument of each call, not classes in the
weights. It is the smallest open model of this kind we found, and it runs
on one CPU core.

`LMProof.Tamev` is the computation of the model's `modeling_tamev.py`:

* the context (the state, a newline and the question) and each option are
  tokenized alone (uncased WordPiece, at most 128 and 48 tokens), run
  through the encoder alone and mean-pooled over their tokens;
* the encoder is MiniLM-L6 (a 6-layer, 384-wide, 12-head BERT, the backbone
  of sentence-transformers' all-MiniLM-L6-v2), so it is `Bert.encode` with the
  checkpoint's `encoder.` names;
* option `i` scores `(W_q c) · (W_k oᵢ) / √64` (the pointer head, new), the
  probabilities are `softmax(scores / T)` with the checkpoint's `T = 1.66`,
  and `predict_decision`'s calibration raises them to the power `δ_K` for `K`
  options (from `config.json`) and renormalises.

**Option order, proved.** Each option is scored on its own and both
normalisations divide by a sum, so reordering the options by any permutation
reorders the probabilities the same way: `decide_reorder`, over any
commutative semiring and any score, exponential, inverse and calibration
maps, from BERT's `sumL_perm` and `layer_reorder`. The model card's "0.0
drift under option permutation" is this property measured.

`scripts/fetch-tamev.sh` fetches the checkpoint (revision `c1b9567`, 91 MB of
float32), its `tokenizer.json` and the backbone's config. The model's own
code is not run: `scripts/make-tamev-fixtures.py` rebuilds the computation
from transformers' stock `BertModel` and records it in float64 in
`test/tamev.safetensors`. That rebuild was checked once against the authors'
ONNX export (`model.onnx`, same revision): logits within 1.4e-6 and
probabilities within 2.5e-7, float32 rounding.

| Check (`lmproof-tamev`) | Result |
| --- | --- |
| decision on reordered options = the decision reordered, 200 random integer cases | equal |
| WordPiece ids of 5 contexts and 20 options (`tokenizer.json`'s vocabulary) | the same as `tokenizers` |
| pooled vectors, logits, probabilities and calibrated probabilities, 5 decisions with 2 to 6 options | 3.3e-15, 2.4e-15, 5.9e-16 relative |
| the chosen option | the same in all 5 |
| options reversed and rotated, on Float | probabilities reordered to 1.7e-16 |

A decision takes about 5 s in Lean on one core (each of its texts is a
separate encoder pass). The model's choices are its own: on the model card's
own example (a Visa card rejected in Tokyo, four service queues) it picks
`file_fraud_dispute` at 88%, and PyTorch and the ONNX export agree.

## LastKV: one layer of cache for past chunks

[LastKV](https://zefancai.com/en/blog/lastkv/) (Cai et al., "Last Layer KV
Cache is All You Need", 2026; [code](https://github.com/Zefan-Cai/LastKV), MIT)
changes only where attention looks for the past. The sequence is cut into chunks
of `C` tokens. Inside a chunk every layer uses its own keys and values, causally,
as A1 does; for earlier chunks every layer reads the keys and values that the
**last** layer computed for them:

```
A[c, ℓ] = Attn(Q[c, ℓ], [K[<c, L]; K[c, ℓ]], [V[<c, L]; V[c, ℓ]])
```

`LMProof.LastKV` is the paper's `reusekv` variant without its blend (the paper
also mixes chunk `c - 1`'s own keys with the last layer's through a learned gate
per key/value head). So a LastKV model has exactly A1's parameters and
checkpoints. Chunks run one after another on the tape, and the gradient of a later
chunk's loss flows back through the shared keys and values into earlier chunks
(`attentionPrefixRows` and its VJP, `cat`). `Cache.step` decodes one token,
keeping the last layer's rows for finished chunks and every layer's for the
current one.

`LMProof.LastKVExact` proves three things about these definitions at `Float`, bit
for bit, with no law of `Float` used (like `LMProof.CacheExact`, whose row lemmas
it reuses):

* `one_chunk`: when `C ≥ n`, `LastKV.logits` is `Model.logits`.
* `prefill_logits`: the logits that `LastKV.prefill` gives after token `r` are
  row `r` of `LastKV.logits` on the whole sequence, for any chunk size.
* `rows_prefill`: after `T` tokens the cache holds `C·⌊T/C⌋ + L·(T mod C)` key
  rows (and as many value rows). A1's holds `L·T`.

`lake exe lmproof-lastkv` (no download, 6 s) checks one chunk against A1 and that
with several chunks the first chunk's rows still equal A1's; every gradient
against a five-point stencil with three chunks over 8 tokens (1.5e-11 of the
largest entry; cutting the gradient into the history makes it 3.1, so the check
sees it); decoding against the forward pass bit for bit for chunk sizes 1 to 16
on GQA, MHA and tied MQA models; the cache's size for every `T`; and that 40
training steps lower the held-out loss (5.77 → 4.82).

`lake exe lmproof-lastkv --train 600` trains three 158k-parameter models (2
layers, d 64) on the frozen `lean-stack-why.md` corpus with windows of 32 tokens,
600 steps each, and prints the held-out loss for each quarter of the window:

| Model | 0–7 | 8–15 | 16–23 | 24–31 | mean |
|---|---|---|---|---|---|
| A1 on the whole window | 4.27 | 4.35 | 4.08 | 4.22 | 4.23 |
| LastKV, chunks of 8 | 4.16 | 4.26 | 3.95 | 4.04 | 4.10 |
| A1 on 8 tokens at a time (no history) | 4.22 | 4.36 | 4.09 | 4.23 | 4.23 |
| A1's trained weights run as LastKV | 4.27 | 4.56 | 4.23 | 4.49 | 4.39 |

One run of each, on a corpus small enough that every model overfits (training
loss about 2.5 to 2.8). It shows that LastKV trains and that the code is right;
it says nothing about whether LastKV is better. Its first chunk is computed
exactly as A1's is, yet its loss there is 0.11 lower too, so the differences are
of the size that training noise makes; and A1 does no better than the model that
sees only 8 tokens, so at this scale the longer context is not used. What it
does show is the paper's point that LastKV has to be trained in: A1's weights run
as LastKV lose 0.2 to 0.3 on every chunk after the first. A LastKV step took 1.13
times as long as an A1 step (330 s against 293 s for 600 steps). The cache after
32 tokens holds 32 rows per sequence instead of 64.

