import Lake
open Lake DSL System

/-! lmproof's models on XLA: the A1 decoder written over `LMProof.Lower.Ops`,
traced to StableHLO and run on XLA's CPU client through jaxproof's PJRT shim,
checked against lmproof's own kernels.

Run `../jaxproof/scripts/fetch-pjrt.sh` first; it fetches the PJRT plugin and
builds the shim every executable here links against. Only the shim's C symbols
are shared with jaxproof: its Lean modules are not imported, so the two
packages' copies of ProofFormer's core never meet. -/

package «lmproof-jax»

require lmproof from ".." / "lmproof"

def shimLinkArgs : Array String :=
  let dir := (__dir__ / ".." / "jaxproof" / ".lake" / "pjrt").toString
  if Platform.isOSX then
    #[s!"-L{dir}", "-ljaxproofpjrt", s!"-Wl,-rpath,{dir}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{dir}", "-ljaxproofpjrt", s!"-Wl,-rpath,{dir}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib LMProofJax where
  globs := #[.andSubmodules `LMProofJax]
  moreLinkArgs := shimLinkArgs

/-- The XLA instance against lmproof's kernels: logits, gradients and LoRA on
small random models, and SmolLM2-135M with the ARC-Easy eval when it has been
fetched. -/
@[default_target]
lean_exe «lmproof-jax-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs
