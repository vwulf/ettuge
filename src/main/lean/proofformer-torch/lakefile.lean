import Lake
open Lake DSL System

/-! ProofFormer's tensor block on libtorch (roadmap phase T5): a `Backend`
instance over torchproof tensors, checked against the proved reference.

Run `../torchproof/scripts/build-shim.sh` from `../torchproof` first; it builds
the shim every executable here links against.

ProofFormer's tensor modules are core Lean, but its package requires Mathlib for
the proofs. So this package doesn't require `proofformer`: it compiles the core
modules it needs straight from `../proofformer` (`ProofFormerCore` below), and
never fetches Mathlib. -/

package «proofformer-torch»

require torchproof from ".." / "torchproof"

/-- ProofFormer's sources. Only the modules this package imports are built
(`ProofFormer.Tensor`, `.TensorSuite`, `.Autodiff` and the core modules under
them); this library is not a default target, so the Mathlib proofs are never
compiled. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Tensor]
  globs := #[.andSubmodules `ProofFormer]

@[default_target]
lean_lib ProofFormerTorch

def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "torchproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The torch backend against the reference: the backend suite over many seeds,
gradients from torch's autograd against ProofFormer's tape, and a timing. -/
@[default_target]
lean_exe «proofformer-torch-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs
