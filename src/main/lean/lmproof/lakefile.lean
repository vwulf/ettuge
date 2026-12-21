import Lake
open Lake DSL System

/-! lmproof: a small language-model pipeline in Lean (Roadmap 6, pipeline step 1):
a byte-level BPE tokenizer, safetensors I/O, and a tiny Llama-style decoder
trained from scratch on CPU with checkpoint and resume.

Core Lean only. -/

package lmproof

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
