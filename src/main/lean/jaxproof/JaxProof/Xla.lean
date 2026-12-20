import JaxProof.StableHLO

/-!
# Running StableHLO on XLA, from Lean

`run` prints a program (`Hlo.print`), hands the text and the hoisted literals
to XLA's CPU client through the PJRT C API, and reads the result back. The C
side is `native/jaxproof-pjrt.c`; the client is OpenXLA's CPU plugin
(`xla_cpu_pjrt.so`, fetched by `scripts/fetch-pjrt.sh`). No Python anywhere.

`Xla` is the `Backend` whose tensors are programs and whose `toDense` runs them
on XLA, so ProofFormer's backend suite (`TensorSuite.checkMany`) runs on XLA
unchanged. Its operations are the `Hlo` backend's, whose meaning
`Hlo.eval_run_block` proves is the ProofFormer block; what XLA adds is its own
summation order and the printer, which the checks test.

The plugin path is `$JAXPROOF_PJRT`, or `.lake/pjrt/xla_cpu_pjrt.so` under the
working directory.
-/

namespace JaxProof

open ProofFormer

@[extern "jp_run"]
opaque runRaw (plugin code : @& String) (args : @& Array FloatArray)
  (dims : @& Array (Array UInt64)) : IO (Array FloatArray)

@[extern "jp_api_version"]
opaque apiVersionRaw (plugin : @& String) : IO String

def pluginPath : IO String := do
  return (← IO.getEnv "JAXPROOF_PJRT").getD ".lake/pjrt/xla_cpu_pjrt.so"

/-- The plugin's PJRT C API version. -/
def apiVersion : IO String := do apiVersionRaw (← pluginPath)

/-- Run a printed program; its one result, row-major. -/
def runPrinted (p : Printed) : IO FloatArray := do
  let dims := p.args.map fun (s, _) => s.toArray.map (·.toUInt64)
  let outs ← runRaw (← pluginPath) p.text (p.args.map (·.2)) dims
  match outs[0]? with
  | some r => return r
  | none => throw (IO.userError "the program returned nothing")

/-- Run printed programs; every result, row-major. -/
def runPrintedMany (p : Printed) : IO (Array FloatArray) := do
  let dims := p.args.map fun (s, _) => s.toArray.map (·.toUInt64)
  runRaw (← pluginPath) p.text (p.args.map (·.2)) dims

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
