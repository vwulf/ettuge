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

/-- For the literate pages only (`lake query :literateHtml`); no module imports it. -/
require verso from git "https://github.com/leanprover/verso" @ "v4.36.0"

/-- ProofFormer's core sources, listed by name so the Mathlib proofs are never
part of it. Not a default target: only what this package imports is built. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Tensor]
  -- The core modules by name: the library's modules are precompiled, so it may
  -- not include the Mathlib proofs.
  globs := #[`ProofFormer.Basic, `ProofFormer.Instances, `ProofFormer.Proofs.Tree,
    `ProofFormer.Buffer, `ProofFormer.Tensor, `ProofFormer.TensorSuite, `ProofFormer.Tape,
    `ProofFormer.Autodiff, `ProofFormer.Lower,
    `ProofFormer.Cheb, `ProofFormer.ChebT, `ProofFormer.Train].map .one
  -- Compiled to shared libraries, so the pages below run ProofFormer's code
  -- natively when Lean elaborates them, instead of in the interpreter.
  precompileModules := true

def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "torchproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    -- The shim's Lean symbols resolve against the executable at load time;
    -- `-u` keeps the one Lean code never calls from being dead-stripped.
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The torch backend and the code the pages run. Precompiled, like
ProofFormer's core, so the pages call it natively. -/
@[default_target]
lean_lib ProofFormerTorch where
  globs := #[.andSubmodules `ProofFormerTorch]
  precompileModules := true
  moreLinkArgs := shimLinkArgs

/-- Literate pages (Verso, `lake query :literateHtml`): ProofFormer lowered onto
libtorch end to end, and the paper's exercises 8 and 9 on tensors. Their
checkpoints are `#guard`s that call libtorch while Lean elaborates the page,
which works because torchproof's modules are precompiled against the shim. -/
@[default_target]
lean_lib ProofFormerTorchPages where
  globs := #[.andSubmodules `ProofFormerTorchPages]

/-- The torch backend against the reference: the backend suite over many seeds,
gradients from torch's autograd against ProofFormer's tape, and a timing. -/
@[default_target]
lean_exe «proofformer-torch-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs
