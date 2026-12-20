import Lake
open Lake DSL System

/-! A Lean binding to libtorch through tch-rs's C shim (roadmap phase T4).
Run `scripts/build-shim.sh` once first: it fetches libtorch and the shim and
builds `.lake/shim/libtorchproof`, which every executable links against. -/

package torchproof

/-- Link flags for the shim, and an rpath so executables find it (and, through
it, libtorch) without `LD_LIBRARY_PATH`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".lake" / "shim").toString
  if Platform.isOSX then
    -- The shim's Lean symbols resolve against the executable at load time;
    -- `-u` keeps the one Lean code never calls from being dead-stripped.
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib TorchProof where
  precompileModules := true
  moreLinkArgs := shimLinkArgs

/-- Regenerates `TorchProof/Ops.lean` and `ffi/ops.cpp` from tch's
`torch_api_generated.cpp`. Needs no libtorch. -/
lean_exe «torchproof-gen» where
  root := `Gen

/-- The spike's checks: round trip, ops, C++ errors as IO errors, autograd. -/
@[default_target]
lean_exe «torchproof-smoke» where
  root := `Main
  moreLinkArgs := shimLinkArgs

/-- Checks a sample of the generated bindings, one per kind of argument. -/
@[default_target]
lean_exe «torchproof-ops» where
  root := `OpsCheck
  moreLinkArgs := shimLinkArgs
