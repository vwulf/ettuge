import TileProof.TTIR
import TileProof.Case

/-!
# Launching the compiled Triton kernels from Lean

`TileProof.TTIR` prints a kernel, `TileProof.Compile` (or Triton's own driver,
whose output is the same bytes) makes a cubin of it, and this module launches the
cubin on an NVIDIA GPU, through `native/tileproof-cuda.c` and the CUDA driver.

A compiled kernel is two files, `NAME@wW.cubin` and `NAME@wW.json`, for `W` warps
(groups of 32 threads) a program. The JSON is what Triton records for its own
launcher.

`runLaunch` gives a cubin the arguments `Launch.resolve` gives the interpreter:
matrices, sizes, floats, in the kernel's order. A kernel written by hand in
Triton with the same parameters is launched by the same code.
-/

namespace TileProofCuda

open TileProof TileProof.TTIR

/-- The GPU and its driver, and its compute capability (80 for an A100). -/
@[extern "tc_device"] opaque deviceRaw : IO (String × UInt32)

/-- Launch the kernel `name` of `cubin`: `warmup` launches, then `rounds` rounds
of `reps`. Returns the matrices afterwards, and the time of one launch in the
fastest round, in seconds. -/
@[extern "tc_launch"] opaque launchRaw (name : @& String) (cubin : @& ByteArray)
    (warps shared : UInt32) (mats : @& Array FloatArray) (sizes : @& Array UInt64)
    (scalars : @& FloatArray) (f32 : UInt8) (gx gy warmup reps rounds : UInt32) :
    IO (Array FloatArray × Float)

/-- A kernel compiled for a GPU, with what a launch must know. -/
structure Compiled where
  /-- The entry point. -/
  name : String
  warps : Nat
  /-- Shared memory of one program, in bytes. -/
  shared : Nat
  cubin : ByteArray
  variant : Variant

/-- The value of an integer field in Triton's metadata. -/
def natField (json key : String) : Except String Nat := do
  let some rest := (json.splitOn s!"\"{key}\":")[1]? | throw s!"no {key} in the metadata"
  let digits := (rest.toList.dropWhile (· == ' ')).takeWhile Char.isDigit
  let some n := (String.ofList digits).toNat? | throw s!"{key} is not a number"
  return n

/-- Read `DIR/NAME@wW.{cubin,json}`. The entry point is `NAME`. -/
def load (dir : System.FilePath) (name : String) (warps : Nat) (v : Variant) : IO Compiled := do
  let stem := s!"{name}@w{warps}"
  let json ← IO.FS.readFile (dir / s!"{stem}.json")
  let field (k : String) : IO Nat := IO.ofExcept (natField json k)
  let scratch ← field "global_scratch_size"
  if scratch != 0 then
    throw <| IO.userError s!"{stem} wants {scratch} bytes of global scratch, which the launcher doesn't give"
  return { name, warps := ← field "num_warps", shared := ← field "shared"
           cubin := ← IO.FS.readBinFile (dir / s!"{stem}.cubin"), variant := v }

/-- How often to launch. -/
structure Timing where
  warmup : Nat := 0
  reps : Nat := 1
  rounds : Nat := 1

/-- Launch `c` in place of `l`'s kernel, over `mem`. Returns the matrices with
the kernel's written back, and the time of one launch. -/
def runLaunch (c : Compiled) (mem : Mem) (l : Launch) (t : Timing := {}) : IO (Mem × Float) := do
  let (args, (gx, gy)) ← IO.ofExcept (l.resolve mem)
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
    | .size n =>
      -- The promise the kernel was compiled with (`Variant.aligned`).
      if c.variant.aligned && n % 16 != 0 then
        throw (IO.userError s!"{c.name}: the size {n} is not a multiple of 16")
      sizes := sizes.push n.toUInt64
    | .scalar x => scalars := scalars.push x
  let (outs, secs) ← launchRaw c.name c.cubin c.warps.toUInt32 c.shared.toUInt32 mats sizes scalars
    (if c.variant.f32 then 1 else 0) gx.toUInt32 gy.toUInt32 t.warmup.toUInt32 t.reps.toUInt32
    t.rounds.toUInt32
  let mut mem := mem
  for (n, data) in names.zip outs do
    let some m := mem.lookup n | throw (IO.userError s!"unknown matrix {n}")
    let some m' := Mat.ofArray? m.rows m.cols data
      | throw (IO.userError s!"{n} came back with {data.size} entries")
    mem := mem.set n m'
  return (mem, secs)

end TileProofCuda
