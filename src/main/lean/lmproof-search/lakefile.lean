import Lake
open Lake DSL System

/-! lmproof-search: finding the passage that answers a question, for a small model to
read. The exact search and the keyword search are Ele's, the two models are lmproof's
and their inner loops are lmproof-kv's. What is here puts them together. -/

package «lmproof-search»

require «lmproof-kv» from ".." / "lmproof-kv"

@[default_target]
lean_lib LMProofSearch where
  globs := #[.andSubmodules `LMProofSearch]

/-- `index` pages, `ask` a question, or answer a file of questions (needs the models,
fetched by `../lmproof/scripts/fetch-minilm.sh`). With no arguments, checks what needs
no model. -/
@[default_target]
lean_exe «lmproof-search» where
  root := `Main

/-- This package's claims, each with its proof or its test. The commands come from
lmproof's `Ledger` library. -/
@[default_target]
lean_lib LMProofSearchLedger
