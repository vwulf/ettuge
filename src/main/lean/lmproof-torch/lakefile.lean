import Lake
open Lake DSL System

/-! lmproof's models on libtorch: the A1 decoder written over `LMProof.Lower.Ops`,
with an instance that calls libtorch through torchproof, checked against
lmproof's own kernels.

Run `../torchproof/scripts/build-shim.sh` from `../torchproof` first; it builds
the shim every executable here links against. -/

package «lmproof-torch»

require torchproof from ".." / "torchproof"
require lmproof from ".." / "lmproof"

def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "torchproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib LMProofTorch where
  globs := #[.andSubmodules `LMProofTorch]
  moreLinkArgs := shimLinkArgs

/-- The torch instance against lmproof's kernels: logits, gradients and LoRA on
small random models, and SmolLM2-135M when it has been fetched. -/
@[default_target]
lean_exe «lmproof-torch-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs
