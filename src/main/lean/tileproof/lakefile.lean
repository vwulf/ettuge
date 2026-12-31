import Lake
open Lake DSL System

/-! tileproof (roadmap phase T7): a tile language for GPU kernels in the style of
Triton, written in Lean. Kernels are terms of a small IR; a Lean interpreter
runs them (its memory accesses are checked by the type checker, for every
shape), and emitters print them as Triton Python and as Triton IR (TTIR).
`tileproof-check` runs the ProofFormer block through the kernels against
ProofFormer's `Flat` backend, and writes the printed kernels with their inputs so
`scripts/triton-check.py` can run them under Triton's CPU interpreter (`TRITON_INTERPRET=1`), and the TTIR for
`scripts/ttir-check.py` to compile to cubins.

Core Lean only. Like proofformer-torch, it compiles the ProofFormer modules it
needs straight from `../proofformer` and never fetches Mathlib. -/

package tileproof

/-- ProofFormer's core sources (the reference block and the `Flat` backend),
listed by name so the Mathlib proofs are never part of it. -/
lean_lib ProofFormerCore where
  srcDir := ".." / "proofformer"
  roots := #[`ProofFormer.Tensor]
  globs := #[`ProofFormer.Basic, `ProofFormer.Instances, `ProofFormer.Buffer, `ProofFormer.Tensor,
    `ProofFormer.TensorSuite].map .one

/-- jaxproof's StableHLO fragment and its meaning (`JaxProof.Hlo`), so the
kernel theorems can be stated against the programs jaxproof runs on XLA. -/
lean_lib JaxProofCore where
  srcDir := ".." / "jaxproof"
  roots := #[`JaxProof.Hlo, `JaxProof.Faithful]

/-- The IR, its bounds and coverage theorems, the interpreter, the Triton and
TTIR emitters and the kernels. -/
@[default_target]
lean_lib TileProof where
  globs := #[.andSubmodules `TileProof]

/-- The kernels against the reference over many seeds; also writes the printed
Triton kernels and their test cases for `scripts/triton-check.py`. -/
@[default_target]
lean_exe «tileproof-check» where
  root := `Main

/-- Compiles the printed TTIR to cubins with Triton's C++ tools and no Python:
`TileProof.Compile`. -/
@[default_target]
lean_exe «tileproof-compile» where
  root := `CompileMain

/-- The FFI to the Metal shim (`TileProofMetal.Run`). macOS only, so not a
default target: run `scripts/build-metal-shim.sh` first. -/
lean_lib TileProofMetal where
  globs := #[.andSubmodules `TileProofMetal]

/-- T8: every kernel printed as Metal, compiled and run on the GPU, against the
interpreter and the references in Float32; then timings. macOS only. -/
lean_exe «tileproof-metal» where
  root := `MetalMain
  moreLinkArgs :=
    let shim := (__dir__ / ".lake" / "metal").toString
    #[s!"-L{shim}", "-ltileproofmetal", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]

/-- The FFI to the CUDA shim (`TileProofCuda.Run`). Not a default target: run
`scripts/build-cuda-shim.sh` first. -/
lean_lib TileProofCuda where
  globs := #[.andSubmodules `TileProofCuda]

/-- The compiled Triton kernels launched on an NVIDIA GPU from Lean: every suite
against the interpreter, then timings against kernels written by hand. Linux
only. The CUDA driver is loaded when it runs, so it builds without one. -/
lean_exe «tileproof-cuda» where
  root := `CudaMain
  moreLinkArgs :=
    let shim := (__dir__ / ".lake" / "cuda").toString
    #[s!"-L{shim}", "-ltileproofcuda", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The commands of the stack's ledger (`../ledger`). -/
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims, each with its proof or its test. -/
@[default_target]
lean_lib TileProofLedger
