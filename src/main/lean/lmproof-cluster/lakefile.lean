import Lake
open Lake DSL System

/-! lmproof-cluster: small models sharing a cluster. One program serves SmolLM2 over HTTP, and two others each read a
collection of their own and ask it. Run `../mlxproof/scripts/build-shim.sh` first. Core Lean only. -/

package «lmproof-cluster»

require «retrieval-test» from ".." / "retrieval-test"

/-- As in `../mlxproof/lakefile.lean`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "mlxproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- OpenBLAS, if this machine has it where Debian and Ubuntu put it (`libopenblas0-pthread`). MLX's Linux library has a
slow matrix product of its own. A library that the program itself is linked to comes before it, as with `LD_PRELOAD`, and goes
into the program's container like the others. -/
def blasLinkArgs : Array String := run_io do
  for arch in ["x86_64", "aarch64"] do
    let lib : FilePath := s!"/usr/lib/{arch}-linux-gnu/openblas-pthread/libopenblas.so.0"
    if ← lib.pathExists then return #["-Wl,--no-as-needed", lib.toString]
  return #[]

@[default_target]
lean_lib LMProofCluster where
  globs := #[.andSubmodules `LMProofCluster]

/-- The model server. -/
@[default_target]
lean_exe «lmproof-serve» where
  root := `ServeMain
  moreLinkArgs := blasLinkArgs ++ shimLinkArgs

/-- The programs that ask it. They have no MLX in them. -/
@[default_target]
lean_exe «lmproof-ask» where
  root := `AskMain

/-- This package's claims, each with its test. The commands come from lmproof's `Ledger` library. -/
@[default_target]
lean_lib LMProofClusterLedger
