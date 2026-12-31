import Ledger
import LMProof.Bert
import LMProof.Bpe
import LMProof.BpeCore
import LMProof.CacheExact
import LMProof.Clip
import LMProof.DeltaNet
import LMProof.Dit
import LMProof.Egnn
import LMProof.Eval
import LMProof.EvalExact
import LMProof.Evoformer
import LMProof.Fno
import LMProof.HfTokenizer
import LMProof.LastKVExact
import LMProof.Mamba
import LMProof.MlaExact
import LMProof.Moe
import LMProof.Quant
import LMProof.SpeculativeSampling
import LMProof.Tamev
import LMProof.Vit
import ProofFormer.Tape

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "lmproof, shared core"

claim "The tokenizers' `decode` undoes `encode`" proved
    LMProof.Bpe.decode_encode LMProof.HfTokenizer.decode_encodeChars
claim "Codes of 2, 4 or 8 bits come out of the bytes they were packed into as they went in" proved
    LMProof.Quant.codeAt_pack
claim "In exact arithmetic, rounding a group of weights to a few bits as MLX does moves each by at most one step, by at most half a step unless its code was cut off, and leaves zero where it is when the group reaches zero from both sides" proved
    LMProof.Quant.decode_code LMProof.Quant.decode_zero
claim "Token ids are Hugging Face's" tested exe "lmproof/lmproof-hf-tok"
claim "safetensors files are read and written without loss" tested exe "lmproof/lmproof-st"
claim "A resumed training run is the uninterrupted one, bit for bit" tested exe "lmproof/lmproof-train"
claim "Decoding with the KV cache is the full recomputation, bit for bit" proved
    LMProof.CacheExact.prefill_logits
claim "Greedy speculative decoding writes the tokens of plain greedy decoding, for any model whose cache can be cut back and any way of guessing" proved
    LMProof.Speculative.write_eq LMProof.Speculative.generate_eq
claim "After every round, both models' caches are those of the text so far without its last token" proved
    LMProof.Speculative.rounds_hold LMProof.Speculative.drafted_lawful
claim "The rule for keeping or replacing a guess gives exactly the large model's probabilities, in whole-number weights" proved
    LMProof.Draws.replace_mean
claim "Speculative decoding with sampling gives every output exactly the probability it has when the model draws one token at a time" proved
    LMProof.SpeculativeSampling.write_mean LMProof.SpeculativeSampling.generate_mean
claim "The compiled decoder does what its definitions say" tested
    exe "lmproof/lmproof-decode" exe "lmproof/lmproof-smol"
claim "On floats, the training gradients agree with finite differences" tested
    exe "lmproof/lmproof-model" exe "lmproof/lmproof-lora"

area "lmproof, evals"

claim "The pick is the first best choice, and accuracy counts the right picks" proved
    LMProof.Eval.judge_right LMProof.Eval.runWith_counts
claim "Sharing the context's cache gives the scores of running each choice in full, bit for bit" proved
    LMProof.Eval.scoreItem_eq
claim "The order of the choices does not matter, unless two tie for the first place" proved
    LMProof.Eval.scoreItem_shuffle
claim "The scores behind the picks are the model's log-likelihoods" tested exe "lmproof/lmproof-eval"

area "lmproof, models"

claim "Decoder (SmolLM2-135M): logits are PyTorch's" tested exe "lmproof/lmproof-smol"
claim "LoRA: loss, gradients and merge are PEFT's" tested exe "lmproof/lmproof-lora"
claim "Mixture of experts: dispatch is the dense mixture" proved
    LMProof.Moe.dispatch_eq_dense LMProof.Moe.net_dispatch_eq_dense
claim "Latent attention: the absorbed form is the decompressed one" proved
    LMProof.Mla.headAbsorbed_eq LMProof.Mla.net_absorbed_eq
claim "Latent attention: decoding from latents and shared RoPE keys alone gives the absorbed forward pass bit for bit, MoE layers included" proved
    LMProof.Mla.prefill_logits LMProof.Mla.step_exact LMProof.Moe.dispatch_eq_routed
claim "Latent attention: the cache has the rank plus the RoPE width in numbers per token and layer" proved
    LMProof.Mla.prefill_size
claim "BERT without positions: permuting the tokens permutes the output" proved
    LMProof.Bert.equivariant_encoder
claim "ViT: cutting into patches is a bijection" proved
    LMProof.Vit.Grid.unpatchify_patchify LMProof.Vit.Grid.patchify_unpatchify
claim "CLIP: the loss is symmetric in its two towers" proved LMProof.Clip.clipLoss_swap
claim "Mamba: the parallel scan is the recurrence" proved
    LMProof.Mamba.scanDC_states LMProof.Mamba.net_parallel
claim "Gated DeltaNet: the chunked form is the recurrent one" proved
    LMProof.DeltaNet.chunked_eq LMProof.DeltaNet.net_chunked
claim "Flow matching: along the exact field, Euler's method on any schedule returns the data" proved
    LMProof.Dit.sample_exact_to_data
claim "Fourier neural operator: on band-limited functions, the spectral layer does not depend on the grid" proved
    LMProof.Fno.spectral_sample
claim "EGNN: turning and moving the input turns and moves the output" proved LMProof.Egnn.run_equivariant
claim "Evoformer: the order of the residues does not matter" proved LMProof.Evoformer.run_perm
claim "TAMEV-Micro: the order of the options does not matter" proved LMProof.Tamev.decide_reorder
claim "MiniLM for search: token ids in any script are `tokenizers`', vectors, scores and margins are PyTorch's" tested
    exe "lmproof/lmproof-minilm"
claim "LastKV: with one chunk it is the A1 decoder, bit for bit" proved LMProof.LastKVExact.one_chunk
claim "LastKV: decoding from the last layer's cache is the chunked forward pass, bit for bit" proved
    LMProof.LastKVExact.logits_eq LMProof.LastKVExact.prefill_logits
claim "LastKV: after T tokens the cache holds C·⌊T/C⌋ + L·(T mod C) rows" proved LMProof.LastKVExact.rows_prefill
claim "LastKV: gradients through the shared history agree with finite differences, and it trains" tested
    exe "lmproof/lmproof-lastkv"
claim "Those models on real or random weights agree with their Python references" tested
    exe "lmproof/lmproof-moe" exe "lmproof/lmproof-mla" exe "lmproof/lmproof-bert" exe "lmproof/lmproof-vit"
    exe "lmproof/lmproof-clip" exe "lmproof/lmproof-mamba" exe "lmproof/lmproof-deltanet"
    exe "lmproof/lmproof-dit" exe "lmproof/lmproof-fno" exe "lmproof/lmproof-egnn"
    exe "lmproof/lmproof-evoformer" exe "lmproof/lmproof-tamev"
claim "On libtorch, XLA and tileproof the models (all but TAMEV-Micro) compute the same" tested
    exe "lmproof-torch/lmproof-torch-check" exe "lmproof-jax/lmproof-jax-check"
    exe "lmproof-tile/lmproof-tile-check"

paper "lmproof-core"

result "Theorem 2.3" "A merge that spells its parts keeps the bytes" proved LMProof.BpeCore.flat_mergePair
result "Theorem 2.5" "BPE keeps the bytes" proved LMProof.BpeCore.flat_bpe
result "Lemma 2.7" "Cutting loses nothing" proved LMProof.BpeCore.flatten_splitLens
result "Lemma 2.8" "Pieces that spell themselves" proved LMProof.BpeCore.flat_catMap
result "Lemma 2.9" "The same, for an encoder that cannot fail" proved LMProof.BpeCore.flat_flatMap
result "Lemma 3.2" "Cutting into words loses nothing" proved LMProof.Bpe.flatten_chunks
result "Lemma 3.4" "Folding pushes keeps the entries already there" proved LMProof.Bpe.getD_foldl_push
result "Lemma 3.5" "Bytes spell themselves" proved LMProof.Bpe.tableFn_byte LMProof.Bpe.flat_bytes
result "Theorem 3.6" "Round trip" proved LMProof.Bpe.decode_encode
result "Lemma 4.3" "Byte ids" proved LMProof.HfTokenizer.flat_byteIds
result "Lemma 4.4" "A piece" proved LMProof.HfTokenizer.flat_encodePiece
result "Lemma 4.5" "Pre-tokenizing loses nothing" proved LMProof.HfTokenizer.flatten_pretok
result "Lemma 4.6" "UTF-8 of pieces" proved
    LMProof.HfTokenizer.bytesOf_append LMProof.HfTokenizer.flatMap_bytesOf
result "Lemma 4.7" "A segment" proved LMProof.HfTokenizer.flat_encodeSegment
result "Theorem 4.8" "Round trip" proved
    LMProof.HfTokenizer.decode_encodeChars LMProof.HfTokenizer.decode_encode
result "Proposition 5.1" "Row locality" proved
    LMProof.CacheExact.matNT_row LMProof.CacheExact.rmsnorm_row LMProof.CacheExact.embed_row
    LMProof.CacheExact.rotate_row LMProof.CacheExact.tables_row LMProof.CacheExact.attention_row
result "Theorem 6.3" "The backward pass does the chain rule" proved ProofFormer.AD.backwardOf_sound
result "Theorem 9.1" "What every block preserves, the stack preserves" proved
    LMProof.Compose.stack_rel LMProof.Compose.stack_commutes LMProof.Compose.stack_swap
result "Theorem 9.2" "A recurrence in pieces" proved
    LMProof.Compose.scanDC_states LMProof.Compose.chunked_eq LMProof.Compose.scanNet_eq

paper "lmproof-paper"

result "Proposition 2.20" "Resume is exact" argued "`lmproof-train --check` tests it bit for bit."
result "Theorem 4.2" "The cache is the recomputation" proved
    LMProof.CacheExact.step_exact LMProof.CacheExact.logits_eq LMProof.CacheExact.prefill_logits
result "Theorem 4.5" "LastKV's cache" proved
    LMProof.LastKVExact.one_chunk LMProof.LastKVExact.prefill_logits LMProof.LastKVExact.rows_prefill
result "Theorem 6.2" "The pick" proved LMProof.Eval.argmax_picks LMProof.Eval.judge_right
result "Theorem 6.3" "The count" proved LMProof.Eval.runWith_counts
result "Theorem 6.4" "The shortcut is exact" proved LMProof.Eval.scoreItem_eq
result "Theorem 6.5" "The order of the choices" proved LMProof.Eval.scoreItem_shuffle
result "Theorem 9.1" "Dispatch then combine equals the dense mixture" proved
    LMProof.Moe.dispatch_eq_dense LMProof.Moe.net_dispatch_eq_dense
result "Theorem 10.1" "Absorption" proved
    LMProof.Mla.headAbsorbed_eq LMProof.Mla.net_absorbed_eq
result "Theorem 10.2" "The compressed cache" proved LMProof.Mla.prefill_logits LMProof.Mla.prefill_size
result "Theorem 11.1" "Permutation equivariance" proved
    LMProof.Bert.attnLayer_reorder LMProof.Bert.equivariant_encoder
result "Theorem 12.1" "Patchify is a bijection" proved
    LMProof.Vit.Grid.unpatchify_patchify LMProof.Vit.Grid.patchify_unpatchify
result "Theorem 13.1" "The loss is symmetric in the towers" proved LMProof.Clip.clipLoss_swap
result "Theorem 14.1" "The parallel scan equals the recurrence" proved
    LMProof.Mamba.scanDC_states LMProof.Mamba.net_parallel
result "Theorem 15.1" "The chunked form equals the recurrent form" proved
    LMProof.DeltaNet.chunked_eq LMProof.DeltaNet.net_chunked
result "Theorem 16.1" "Euler is exact on the path" proved
    LMProof.Dit.euler_on_path LMProof.Dit.sample_exact_to_data
result "Theorem 17.1" "Discretisation invariance" proved LMProof.Fno.coef_sample LMProof.Fno.spectral_sample
result "Theorem 18.1" "E(n) equivariance" proved LMProof.Egnn.conv_equivariant LMProof.Egnn.run_equivariant
result "Theorem 19.1" "Residue-order independence" proved LMProof.Evoformer.run_perm
result "Theorem 20.2" "Option order does not matter" proved LMProof.Tamev.decide_reorder
