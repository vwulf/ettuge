import Lake
open Lake DSL System

/-! retrieval-test: does the right passage help a small model? The experiment of `src/main/python/retrieval-test`, in Lean from
the questions to the table, with SmolLM2 on MLX. Run `../mlxproof/scripts/build-shim.sh` first. Core Lean only. -/

package «retrieval-test»

require «lmproof-search» from ".." / "lmproof-search"
require «lmproof-mlx» from ".." / "lmproof-mlx"

/-- As in `../mlxproof/lakefile.lean`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "mlxproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib RetrievalTest where
  globs := #[.andSubmodules `RetrievalTest]

/-- Makes the questions, asks them, and counts the right answers. With no arguments, checks what needs no model. -/
@[default_target]
lean_exe «retrieval-test» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- This package's claims, each with its test. The commands come from lmproof's `Ledger` library. -/
@[default_target]
lean_lib RetrievalTestLedger
