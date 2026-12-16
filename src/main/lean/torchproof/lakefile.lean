import Lake
open Lake DSL System

/-! A Lean binding to libtorch through tch-rs's C shim (roadmap phase T4).
Run `scripts/build-shim.sh` once first: it fetches libtorch and the shim and
builds `.lake/shim/libtorchproof`, which every executable links against. -/

package torchproof

@[default_target]
lean_lib TorchProof

/-- Link flags for the shim, and an rpath so executables find it (and, through
it, libtorch) without `LD_LIBRARY_PATH`. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The spike's checks: round trip, ops, C++ errors as IO errors, autograd. -/
@[default_target]
lean_exe «torchproof-smoke» where
  root := `Main
  moreLinkArgs := shimLinkArgs
