import Lake
open Lake DSL System

/-! lmproof's 4-bit mixture-of-experts models on MLX: the model of `lmproof-experts` as one graph of MLX's
operations, checked against that package's own arithmetic. Run `../mlxproof/scripts/build-shim.sh`
first. Core Lean only. -/

package «lmproof-mlx»

require mlxproof from ".." / "mlxproof"
require «lmproof-experts» from ".." / "lmproof-experts"

/-- As in `../mlxproof/lakefile.lean`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "mlxproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib LMProofMlx where
  globs := #[.andSubmodules `LMProofMlx]

/-- Small random models on MLX against `lmproof-experts`; `--olmoe` compares OLMoE with PyTorch, and `--run`
times it. -/
@[default_target]
lean_exe «lmproof-mlx-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- The claims of mlxproof, proofformer-mlx and this package, each with its test. The commands come from
lmproof's `Ledger` library. -/
@[default_target]
lean_lib MlxProofLedger
