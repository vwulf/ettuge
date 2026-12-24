import Lake
open Lake DSL System

/-! jaxproof: ProofFormer's tensor block traced to StableHLO and run on XLA.

Like `proofformer-torch`, this package compiles the core ProofFormer modules it
needs straight from `../proofformer` (`ProofFormerCore`), so it never fetches
Mathlib. Core Lean only. -/

package jaxproof

/-- ProofFormer's core sources, listed by name so the Mathlib proofs are never
part of it. Not a default target: only what this package imports is built. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Tensor]
  globs := #[`ProofFormer.Basic, `ProofFormer.Instances, `ProofFormer.Buffer, `ProofFormer.Tensor,
    `ProofFormer.TensorSuite, `ProofFormer.Tape, `ProofFormer.Autodiff].map .one

@[default_target]
lean_lib JaxProof where
  globs := #[.andSubmodules `JaxProof]

/-- The PJRT shim, built by `scripts/fetch-pjrt.sh` beside the plugin. -/
def shimLinkArgs : Array String :=
  let dir := (__dir__ / ".lake" / "pjrt").toString
  if Platform.isOSX then
    -- The shim's Lean symbols resolve against the executable at load time;
    -- `-u` keeps the one Lean code never calls from being dead-stripped.
    #[s!"-L{dir}", "-ljaxproofpjrt", s!"-Wl,-rpath,{dir}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{dir}", "-ljaxproofpjrt", s!"-Wl,-rpath,{dir}", "-Wl,--allow-shlib-undefined"]

/-- The block traced to StableHLO and run on XLA, against the reference.
Run `scripts/fetch-pjrt.sh` first. -/
@[default_target]
lean_exe «jaxproof-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- The commands of the stack's ledger (`../ledger`). -/
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims, each with its proof or its test. -/
@[default_target]
lean_lib JaxProofLedger
