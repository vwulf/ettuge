import Lake
open Lake DSL System

/-! paxos-models: a dozen small language models that are told the Paxos protocol in words, and a judge of what they agree on.
Run `../mlxproof/scripts/build-shim.sh` first. Core Lean only. -/

package «paxos-models»

require «lmproof-mlx» from ".." / "lmproof-mlx"

/-- As in `../mlxproof/lakefile.lean`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "mlxproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib PaxosModels where
  globs := #[.andSubmodules `PaxosModels]

/-- Runs the dozen and judges them. With no arguments, checks what needs no model. -/
@[default_target]
lean_exe «paxos-models» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- The same experiment with every agent in a pod of its own. -/
@[default_target]
lean_lib PaxosCluster where
  globs := #[.submodules `PaxosCluster]

/-- The agents and the carrier on a cluster. There is no MLX in it. -/
@[default_target]
lean_exe «paxos-cluster» where
  root := `ClusterMain

/-- This package's claims, each with its test. The commands come from lmproof's `Ledger` library. -/
@[default_target]
lean_lib PaxosModelsLedger
