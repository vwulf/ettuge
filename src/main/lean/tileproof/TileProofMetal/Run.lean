import TileProof.Metal
import TileProof.MetalFast
import TileProof.Case

/-!
# Launching the printed Metal kernels from Lean

The FFI to `native/tileproof-metal.m` (built by `scripts/build-metal-shim.sh`):
compile a kernel's printed MSL with Metal's runtime compiler, dispatch it over
its grid, one threadgroup per program, and read every matrix back. Matrices go
to the GPU as 32-bit floats and come back widened to 64 bits.

`runCase` replays a `Case`'s launches on the GPU, in order, over the case's
matrices, the same launches the interpreter ran. macOS only.
-/

namespace TileProofMetal

open TileProof

/-- The GPU's name; an error if the machine has no Metal device. -/
@[extern "tp_metal_device_name"] opaque deviceName : IO String

/-- Compile MSL `src` and look up the kernel `fn`; errors carry the compiler's
messages. Pipelines are cached, so a later launch doesn't compile again. -/
@[extern "tp_metal_compile"] opaque compile (src fn : @& String) : IO Unit

/-- Dispatch kernel `fn` of `src` over `gx × gy` threadgroups of `threads`
threads, `reps` times in one command buffer, on buffers holding `mats` (in the
kernel's matrix order), `sizes` and `scalars`. Returns the matrices afterwards
and the GPU time of one dispatch, in seconds. -/
@[extern "tp_metal_launch"] opaque launchRaw (src fn : @& String) (mats : @& Array FloatArray)
    (sizes : @& Array UInt64) (scalars : @& FloatArray) (gx gy threads reps : UInt32) :
    IO (Array FloatArray × Float)

/-- `a b` for `a : n × k`, `b : k × m` with Apple's `MPSMatrixMultiplication`,
the baseline the printed matmul is timed against: the product, and the GPU time
of one multiplication over `reps`. -/
@[extern "tp_mps_matmul"] opaque mpsMatmul (a b : @& FloatArray) (n k m reps : UInt32) :
    IO (FloatArray × Float)

/-- Which printer: `TileProof.Metal`, one pass per operation, or
`TileProof.MetalFast`, fused and on the matrix hardware. -/
inductive Printer where
  | plain | fast
  deriving BEq, Inhabited

def Printer.label : Printer → String
  | .plain => "plain"
  | .fast => "fast"

/-- The printed function's name. -/
def Printer.fnName (p : Printer) (k : Kernel) : String :=
  match p with
  | .plain => k.name
  | .fast => MetalFast.kernelName k

/-- The MSL source of one kernel, with the library header, and its threadgroup
memory in floats. The fast kernels are printed for `threads` threads per
threadgroup. -/
def Printer.source (p : Printer) (k : Kernel) (threads := Metal.threadsPerGroup) :
    IO (String × Nat) :=
  let r : Except String (String × Nat) := match p with
    | .plain => k.mslWithSize.map fun ((s, n) : String × Nat) => (Metal.header ++ s, n)
    | .fast => (MetalFast.kernelWithSize k (threads / 32)).map fun ((s, n) : String × Nat) => (MetalFast.libHeader ++ s, n)
  match r with
  | .ok s => pure s
  | .error e => throw (IO.userError s!"printing {k.name} as Metal ({p.label}): {e}")

/-- Run one launch on the GPU over `mem`: its arguments (`Launch.resolve`, the
same the interpreter and Triton get), then the kernel's matrices written back to
the program's, with `threads` threads per threadgroup (any number gives the same
result). Returns the GPU time of one dispatch. -/
def runLaunch (mem : Mem) (l : Launch) (reps : Nat := 1) (threads := Metal.threadsPerGroup)
    (printer := Printer.plain) : IO (Mem × Float) := do
  if printer == .fast && threads % 32 != 0 then
    throw (IO.userError "the fast kernels need whole SIMD groups: threads must be a multiple of 32")
  let some (args, (gx, gy)) := (l.resolve mem).toOption
    | throw (IO.userError s!"{l.kernel.name}: the launch doesn't resolve")
  let (src, _) ← printer.source l.kernel threads
  let mut names : Array String := #[]
  let mut mats : Array FloatArray := #[]
  let mut sizes : Array UInt64 := #[]
  let mut scalars : FloatArray := .empty
  for a in args do
    match a with
    | .mat n =>
      let some m := mem.lookup n | throw (IO.userError s!"unknown matrix {n}")
      names := names.push n
      mats := mats.push m.data
    | .size n => sizes := sizes.push n.toUInt64
    | .scalar x => scalars := scalars.push x
  let (outs, secs) ← launchRaw src (printer.fnName l.kernel) mats sizes scalars gx.toUInt32 gy.toUInt32
    threads.toUInt32 reps.toUInt32
  let mut mem := mem
  for (n, data) in names.zip outs do
    let some m := mem.lookup n | throw (IO.userError s!"unknown matrix {n}")
    let some m' := Mat.ofArray? m.rows m.cols data
      | throw (IO.userError s!"{n} came back with {data.size} entries")
    mem := mem.set n m'
  return (mem, secs)

/-- A case's launches on the GPU, from the case's starting matrices. -/
def runCase (c : Case) (threads := Metal.threadsPerGroup) (printer := Printer.plain) : IO Mem :=
  c.launches.foldlM (init := c.mem) fun mem l =>
    return (← runLaunch mem l (threads := threads) (printer := printer)).1

end TileProofMetal
