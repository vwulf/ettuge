import Lake
open Lake DSL System

/-! lmproof's models as tileproof kernels: the A1 decoder written over
`LMProof.Lower.Ops`, with an instance that launches tileproof's kernels
(`TileProof.Kernels.linear` and `TileProof.Decoder`) in tileproof's Lean
interpreter, checked against lmproof's own kernels.

tileproof and lmproof each compile ProofFormer's core from `../proofformer`, so
the two packages can't be required together (Lake refuses two providers of
`ProofFormer.Basic`). This package requires lmproof and compiles the few
tileproof modules it needs (the IR, its interpreter, the `tile_kernel` DSL, the
launches and the kernels) straight from `../tileproof`, as tileproof itself
compiles jaxproof's `Hlo`. They need only `ProofFormer.Tensor`, which lmproof's
copy provides. Core Lean only. -/

package «lmproof-tile»

require lmproof from ".." / "lmproof"

/-- tileproof's IR, interpreter, DSL, launches and kernels, by name. Not a
default target: only what this package imports is built. -/
lean_lib TileProofCore where
  srcDir := ".." / "tileproof"
  roots := #[`TileProof.Block, `TileProof.Decoder, `TileProof.Examples, `TileProof.Encoder, `TileProof.Ssm, `TileProof.Delta, `TileProof.Dit, `TileProof.Egnn, `TileProof.Evoformer]
  globs := #[`TileProof.IR, `TileProof.Bounds, `TileProof.Interp, `TileProof.DSL,
    `TileProof.Kernels, `TileProof.Block, `TileProof.Decoder, `TileProof.Examples,
    `TileProof.Encoder, `TileProof.Ssm, `TileProof.Delta, `TileProof.Dit, `TileProof.Egnn, `TileProof.Evoformer].map .one

@[default_target]
lean_lib LMProofTile where
  globs := #[.andSubmodules `LMProofTile]

/-- The tile instance against lmproof's kernels: logits and loss of the A1
decoder and of LoRA on small random models. -/
@[default_target]
lean_exe «lmproof-tile-check» where
  root := `Main
