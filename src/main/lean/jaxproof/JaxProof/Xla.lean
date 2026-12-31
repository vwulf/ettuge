import JaxProof.StableHLO

/-!
# Running StableHLO on XLA, from Lean

`run` prints a program (`Hlo.print`), hands the text and the hoisted literals
to a PJRT plugin's client through the PJRT C API, and reads the result back.
The C side is `native/jaxproof-pjrt.c`; the client is OpenXLA's CPU plugin
(`xla_cpu_pjrt.so`) on Linux, or Apple's Metal plugin
(`pjrt_plugin_metal_14.dylib`, from the `jax-metal` wheel) on a Mac, both
fetched by `scripts/fetch-pjrt.sh`. No Python anywhere.

`Xla` is the `Backend` whose tensors are programs and whose `toDense` runs them
on XLA, so ProofFormer's backend suite (`TensorSuite.checkMany`) runs on XLA
unchanged. Its operations are the `Hlo` backend's, whose meaning
`Hlo.eval_run_block` proves is the ProofFormer block; what XLA adds is its own
summation order and the printer, which the checks test.

On an NVIDIA GPU (`scripts/fetch-pjrt.sh cuda`) the client is the plugin JAX
itself uses. It has f64, and `JAXPROOF_DTYPE=f32` runs the f32 path. There XLA
would round the inputs of an f32 product to TF32, so the program asks for full
precision; `JAXPROOF_TF32=1` leaves XLA's default, which is faster and good to
about three digits.

The plugin path is `$JAXPROOF_PJRT`, or under the working directory
`.lake/pjrt/xla_cpu_pjrt.so` (Linux) or `.lake/pjrt/pjrt_plugin_metal_14.dylib`
(macOS).

**Precision.** Lean's side is always `Float` (f64). Metal has no f64, so with
a Metal plugin (or `JAXPROOF_DTYPE=f32`) the printed program is in `f32`
(`Printed.toF32`), and the shim rounds each argument to f32 on the way in and
widens each result on the way out. The program and its meaning are unchanged;
only the arithmetic XLA does it in is narrower, so the checks use wider
tolerances.
-/

namespace JaxProof

open ProofFormer

@[extern "jp_run"]
opaque runRaw (plugin code : @& String) (args : @& Array FloatArray)
  (dims : @& Array (Array UInt64)) (f32 : UInt8) : IO (Array FloatArray)

@[extern "jp_api_version"]
opaque apiVersionRaw (plugin : @& String) : IO String

@[extern "jp_platform"]
opaque platformRaw (plugin : @& String) : IO String

/-- How many times `runRaw` runs a program (at least once), for timing. -/
@[extern "jp_set_reps"]
opaque setReps (reps : UInt32) : IO Unit

/-- The fastest of the last `runRaw`'s runs, in seconds: from the call until the
device says it is done, with the arguments already on the device and the result
left there. -/
@[extern "jp_best_seconds"]
opaque bestSeconds : IO Float

def pluginPath : IO String := do
  let dflt := if System.Platform.isOSX then ".lake/pjrt/pjrt_plugin_metal_14.dylib"
    else ".lake/pjrt/xla_cpu_pjrt.so"
  return (← IO.getEnv "JAXPROOF_PJRT").getD dflt

/-- Whether programs run in f32: `JAXPROOF_DTYPE=f32`, or a Metal plugin
(Metal has no f64). -/
def useF32 : IO Bool := do
  match ← IO.getEnv "JAXPROOF_DTYPE" with
  | some "f32" => return true
  | some "f64" => return false
  | _ => return ((← pluginPath).splitOn "metal").length > 1

/-- Whether an f32 product may round its inputs to TF32: Metal, which has no such
thing, gets the plain program, and otherwise only with `JAXPROOF_TF32=1`. -/
def defaultPrecision : IO Bool := do
  if (← IO.getEnv "JAXPROOF_TF32") == some "1" then return true
  return ((← pluginPath).splitOn "metal").length > 1

/-- The plugin's PJRT C API version. -/
def apiVersion : IO String := do apiVersionRaw (← pluginPath)

/-- The client's platform name (`cpu`, `METAL`, …). -/
def platform : IO String := do platformRaw (← pluginPath)

/-- Run printed programs; every result, row-major. -/
def runPrintedMany (p : Printed) : IO (Array FloatArray) := do
  let f32 ← useF32
  let highest := !(← defaultPrecision)
  let p := if f32 then p.toF32 highest else p
  let dims := p.args.map fun (s, _) => s.toArray.map (·.toUInt64)
  runRaw (← pluginPath) p.text (p.args.map (·.2)) dims (if f32 then 1 else 0)

/-- Run a printed program; its one result, row-major. -/
def runPrinted (p : Printed) : IO FloatArray := do
  let outs ← runPrintedMany p
  match outs[0]? with
  | some r => return r
  | none => throw (IO.userError "the program returned nothing")

/-- Run a program on XLA. -/
def run {s : List Nat} (h : Hlo Float s) : IO (Dense Float s) := do
  let r ← runPrinted h.print
  if r.size != Dense.numel s then
    throw (IO.userError s!"XLA returned {r.size} floats for shape {s}")
  return Dense.ofList 0 s r.toList

instance {s : List Nat} : Inhabited (Dense Float s) := ⟨DenseOps.splat 0 s⟩

unsafe def runUnsafe {s : List Nat} (h : Hlo Float s) : Dense Float s :=
  match unsafeIO (run h) with
  | .ok d => d
  | .error e => panic! s!"jaxproof: {e}"

/-- `run`, as a pure function, so that `toDense` can call it. -/
@[implemented_by runUnsafe]
opaque runPure {s : List Nat} (h : Hlo Float s) : Dense Float s

/-- A tensor that lives as a StableHLO program and is computed by XLA when
read. -/
structure Xla (s : List Nat) where
  hlo : Hlo Float s

instance : Backend Xla Float where
  ofDense x := ⟨.lit x⟩
  toDense x := runPure x.hlo
  linear w x := ⟨Backend.linear (T := Hlo Float) w.hlo x.hlo⟩
  scores q k := ⟨Backend.scores (T := Hlo Float) q.hlo k.hlo⟩
  mix a v := ⟨Backend.mix (T := Hlo Float) a.hlo v.hlo⟩
  softmaxRows scale a := ⟨Backend.softmaxRows (T := Hlo Float) scale a.hlo⟩
  add a b := ⟨Backend.add (T := Hlo Float) a.hlo b.hlo⟩
  addBias x b := ⟨Backend.addBias (T := Hlo Float) x.hlo b.hlo⟩
  relu a := ⟨Backend.relu (T := Hlo Float) a.hlo⟩

end JaxProof
