import Lake
open Lake DSL System

/-! lmproof: a small language-model pipeline in Lean (Roadmap 6, pipeline step 1):
a byte-level BPE tokenizer, safetensors I/O, and a tiny Llama-style decoder
trained from scratch on CPU with checkpoint and resume.

The model trains on ProofFormer's tape (`ProofFormer.AD`), compiled from
`../proofformer` without its Mathlib proofs. Core Lean only. -/

package lmproof

/-- ProofFormer's core sources (its tape autodiff), listed by name so its Mathlib
proofs are never built; the same arrangement as `jaxproof`. Not a default target:
only what this package imports is built. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Autodiff]
  globs := #[`ProofFormer.Basic, `ProofFormer.Instances, `ProofFormer.Buffer, `ProofFormer.Tensor,
    `ProofFormer.Tape, `ProofFormer.Autodiff].map .one

@[default_target]
lean_lib LMProof where
  globs := #[.andSubmodules `LMProof]

/-- Trains the tokenizer on a corpus and checks the round trip on it, on random
bytes and on non-ASCII text. -/
@[default_target]
lean_exe «lmproof-tok» where
  root := `TokMain

/-- Reads a fixture written by Python's safetensors, round-trips seeded tensors,
refuses broken files, and writes a file for the Python reader to check. -/
@[default_target]
lean_exe «lmproof-st» where
  root := `StMain

/-- The A1 decoder's gradients against finite differences, causality, RoPE's
relative-position property and RMSNorm's scale invariance. -/
@[default_target]
lean_exe «lmproof-model» where
  root := `ModelMain

/-- Trains a tiny A1 decoder from scratch on CPU with checkpoints; `--check`
runs the resume and loss checks CI uses. -/
@[default_target]
lean_exe «lmproof-train» where
  root := `TrainMain

/-- Loads a Hugging Face tokenizer.json (SmolLM2's by default, from
`scripts/fetch-smollm2.sh`) and matches ids recorded from `tokenizers`. -/
@[default_target]
lean_exe «lmproof-hf-tok» where
  root := `HfTokMain

/-- SmolLM2-135M in Lean against PyTorch's logits (run `scripts/fetch-smollm2.sh`
first). -/
@[default_target]
lean_exe «lmproof-smol» where
  root := `SmolMain

/-- KV-cache decoding against full recomputation (bit for bit) and sampling
checks, on small random models. -/
@[default_target]
lean_exe «lmproof-decode» where
  root := `DecodeMain

/-- LoRA checks: adapter gradients, merge, fine-tuning and resume (`--check`),
and `--smol` against Hugging Face PEFT on SmolLM2-135M. -/
@[default_target]
lean_exe «lmproof-lora» where
  root := `LoraMain

/-- LoRA demos: fine-tune `lmproof-train`'s model on a new page, or SmolLM2-135M
on one sentence (`--smol-tune`), and merge. -/
@[default_target]
lean_exe «lmproof-lora-demo» where
  root := `LoraDemoMain

/-- A3, mixture of experts: dispatch against the dense mixture on random
layers, routing, and TinyMixtral-4x248M-MoE against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-moe» where
  root := `MoeMain

/-- A4, multi-head latent attention: absorbed against expanded attention, DeepSeek
routing, and a tiny DeepSeek-V3 against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-mla» where
  root := `MlaMain

/-- Evals: ARC-Easy log-likelihoods, acc and acc_norm, and bits per byte for
SmolLM2-135M, against PyTorch. -/
@[default_target]
lean_exe «lmproof-eval» where
  root := `EvalMain

/-- A5, BERT: permutation equivariance on integers and Float, erf, and BERT-Tiny's
WordPiece ids, hidden states and masked-LM logits against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-bert» where
  root := `BertMain

/-- TAMEV-Micro, a tiny decision model: option order on integers, then the
checkpoint's ids, pooled vectors, logits and calibrated probabilities against
PyTorch, and reordered options on Float, when fetched. -/
@[default_target]
lean_exe «lmproof-tamev» where
  root := `TamevMain

/-- MiniLM for search, the encoder and the re-reader: token ids in several scripts,
vectors and scores against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-minilm» where
  root := `MiniLMMain

/-- The Vision Transformer (A6): patchify against the convolution's layout and
both round trips, then ViT-Tiny's embeddings, class token and logits against
PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-vit» where
  root := `VitMain

/-- CLIP (A7): the swap on Float bit for bit, then TinyCLIP's embeddings,
logits and contrastive loss against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-clip» where
  root := `ClipMain

/-- Mamba (A8): the parallel scan against the recurrence (integers exactly,
Float to rounding), then Mamba-130M's logits, both scans, constant-state
decoding and greedy tokens against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-mamba» where
  root := `MambaMain

/-- Gated DeltaNet (A9): the chunked form against the recurrence, and
Qwen3.5-0.8B-Base against PyTorch when fetched. -/
@[default_target]
lean_exe «lmproof-deltanet» where
  root := `DeltaNetMain

/-- Stable Diffusion 3's transformer and the flow-matching sampler (A10) against diffusers. -/
@[default_target]
lean_exe «lmproof-dit» where
  root := `DitMain

/-- The Fourier neural operator (A11) against neuraloperator. -/
@[default_target]
lean_exe «lmproof-fno» where
  root := `FnoMain

/-- owkin's VN-EGNN (A12) against owkin's code, and E(3) equivariance. -/
@[default_target]
lean_exe «lmproof-egnn» where
  root := `EgnnMain

/-- One Evoformer-style block (A13), ESMFold's, against transformers. -/
@[default_target]
lean_exe «lmproof-evoformer» where
  root := `EvoformerMain

/-- LastKV: past chunks read from the last layer's keys and values. One chunk
against A1, gradients, decoding against the chunked forward pass, the cache's
size, and a short training run; `--train` compares it with A1. -/
@[default_target]
lean_exe «lmproof-lastkv» where
  root := `LastKVMain

/-- The commands of the stack's ledger (`../ledger`). -/
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims, each with its proof or its test. -/
@[default_target]
lean_lib LMProofLedger
