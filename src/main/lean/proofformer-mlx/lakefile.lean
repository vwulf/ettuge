import Lake
open Lake DSL System

/-! ProofFormer's tensor block on MLX: a `Backend` instance over mlxproof's arrays, checked against the
proved reference. Run `../mlxproof/scripts/build-shim.sh` first.

Like `proofformer-torch`, this package compiles the core ProofFormer modules it needs straight from
`../proofformer`, and never fetches Mathlib. -/

package «proofformer-mlx»

require mlxproof from ".." / "mlxproof"

/-- ProofFormer's core sources, listed by name so the Mathlib proofs are never part of it. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Tensor]
  globs := #[`ProofFormer.Basic, `ProofFormer.Instances, `ProofFormer.Buffer, `ProofFormer.Tensor,
    `ProofFormer.TensorSuite, `ProofFormer.Tape, `ProofFormer.Autodiff].map .one

/-- As in `../mlxproof/lakefile.lean`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "mlxproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib ProofFormerMlx where
  globs := #[.andSubmodules `ProofFormerMlx]

/-- The block on MLX against the reference: ProofFormer's backend suite, random widths, and gradients
against ProofFormer's tape. -/
@[default_target]
lean_exe «proofformer-mlx-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- The commands of the stack's ledger (`../ledger`). -/
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims and mlxproof's, each with its proof or its test. -/
@[default_target]
lean_lib MlxProofLedger
