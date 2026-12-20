import TileProofMetal.Run
import TileProof

/-!
`tileproof-metal [SEEDS] [DIR] [THREADS]`

Roadmap phase T8 on a Mac. Prints every kernel as Metal Shading Language
twice, with the plain printer (`TileProof.Metal`, one pass per operation) and
the fast one (`TileProof.MetalFast`, fused, on the matrix hardware), compiles each with Metal's runtime compiler, and for seeds
`0 … SEEDS - 1` (default 100) of every suite (the ProofFormer block and the
fifteen examples of the farm) runs the case's launches on the GPU and compares
every stage with the Lean interpreter and with the plain-Lean reference. The
GPU computes in 32-bit floats and the interpreter in 64, so the comparison is
`|gpu - x| / max(1, |x|)`, which must stay under `tol`. Then times a few
kernels at larger sizes against the same reference loops on the CPU.

With `DIR`, also writes `DIR/kernels.metal` and `DIR/kernels-fast.metal`,
every kernel in one library for each printer. `THREADS` (default 256) is the
threads per threadgroup of the checks; the results must not depend on it.
`THREADS = 1` runs the plain kernels in the interpreter's sequential order; the
fast ones need a multiple of 32, and are skipped otherwise.
-/

open TileProof TileProof.Check TileProof.Farm TileProofMetal

/-- Float32 against Float64: 2⁻²⁴ is about 6e-8, and the longest sums here have
a few hundred terms. -/
def tol : Float := 1e-5

/-- The timings' sums are longer (512 and 2048 terms), and the matrix hardware
adds them in another order. -/
def benchTol : Float := 1e-4

/-- `max |a - b| / max(1, |b|)`; `∞` for different lengths or a NaN. -/
def scaledDiff (a b : FloatArray) : Float := Id.run do
  if a.size != b.size then return Float.inf
  let mut m : Float := 0
  for i in [0:a.size] do
    let x := a.get! i
    let y := b.get! i
    -- Equal infinities (a row of all-masked values) agree.
    let e := if x == y then 0 else Float.abs (x - y) / max 1 (Float.abs y)
    m := if e.isNaN then Float.inf else max m e
  return m

structure Suite where
  name : String
  gen : Nat → Except String Case

def suites : List Suite :=
  ⟨"ProofFormer block", caseForSeed⟩ :: examples.map fun e => ⟨e.name, e.gen⟩

/-- Every kernel the suites launch, from each suite's seed-1 case. -/
def allKernels : List Kernel :=
  kernelsOf (suites.filterMap fun s => (s.gen 1).toOption)

@[noinline] def force {α : Type} (f : Unit → α) : IO α := pure (f ())

def secondsSince (t0 : Nat) : IO Float := do
  return ((← IO.monoNanosNow) - t0).toFloat / 1e9

def fmt (secs : Float) : String :=
  if secs < 1e-3 then s!"{sci (secs * 1e6)} µs"
  else if secs < 1 then s!"{sci (secs * 1e3)} ms"
  else s!"{sci secs} s"

/-- One timing: a launch over `mem`, its output, and the reference for it. -/
structure Bench where
  name : String
  shape : String
  mem : Mem
  launch : Launch
  out : String
  ref : Unit → FloatArray

/-! The timing references: the farm's references, written as tight loops over
`FloatArray` (each softmax denominator computed once), so the CPU side is plain
Lean at its fastest on one core, not the farm's checking code. -/

def vaddRef (x y : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity x.size
  for i in [0:x.size] do o := o.push (x.get! i + y.get! i)
  return o

/-- `a b` for `a : n × k`, `b : k × m`. -/
def matmulRef (n k m : Nat) (a b : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * m)
  for i in [0:n] do
    for j in [0:m] do
      let mut acc : Float := 0
      for l in [0:k] do acc := acc + a.get! (i * k + l) * b.get! (l * m + j)
      o := o.push acc
  return o

/-- `exp xᵢⱼ / Σₖ exp xᵢₖ` for `x : n × m`. -/
def softmaxRows (n m : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * m)
  for i in [0:n] do
    let mut den : Float := 0
    for j in [0:m] do den := den + Float.exp (x.get! (i * m + j))
    for j in [0:m] do o := o.push (Float.exp (x.get! (i * m + j)) / den)
  return o

/-- `res + softmax(q kᵀ / scale) v`, for `q : n × d`, `k : m × d`, `v : m × d`. -/
def attentionRef (n m d : Nat) (scale : Float) (q k v res : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * d)
  for i in [0:n] do
    let mut s := FloatArray.emptyWithCapacity m
    for j in [0:m] do
      let mut acc : Float := 0
      for l in [0:d] do acc := acc + q.get! (i * d + l) * k.get! (j * d + l)
      s := s.push (acc / scale)
    let p := softmaxRows 1 m s
    for c in [0:d] do
      let mut acc : Float := 0
      for j in [0:m] do acc := acc + p.get! j * v.get! (j * d + c)
      o := o.push (res.get! (i * d + c) + acc)
  return o

/-- A launch binding the kernel's parameters to matrices of the same names. -/
def one (k : Kernel) (scalars : List (String × Float) := []) : Launch :=
  { kernel := k, mats := k.mats.map fun p => (p.name, p.name), scalars }

def benches : List Bench :=
  let g := rng 12345
  let (x1, g) := randMat g 1 (1 <<< 20)
  let (y1, g) := randMat g 1 (1 <<< 20)
  let (a, g) := randMat g 512 512
  let (b, g) := randMat g 512 512
  let (sx, g) := randMat g 512 2048
  let (q, g) := randMat g 1024 32
  let (km, g) := randMat g 1024 32
  let (v, g) := randMat g 1024 32
  let (res, _) := randMat g 1024 32
  let scale := Float.sqrt 32
  [ { name := "vadd", shape := "N = 2²⁰", out := "out"
      mem := [("x", x1), ("y", y1), ("out", Mat.zeros 1 (1 <<< 20))]
      launch := one (Examples.vadd 256)
      ref := fun _ => vaddRef x1.data y1.data },
    { name := "matmul", shape := "512 × 512 × 512", out := "out"
      mem := [("a", a), ("b", b), ("out", Mat.zeros 512 512)]
      launch := one (Examples.matmul 16 16 16)
      ref := fun _ => matmulRef 512 512 512 a.data b.data },
    { name := "matmul, 32 × 32 × 32 blocks", shape := "512 × 512 × 512", out := "out"
      mem := [("a", a), ("b", b), ("out", Mat.zeros 512 512)]
      launch := one (Examples.matmul 32 32 32)
      ref := fun _ => matmulRef 512 512 512 a.data b.data },
    { name := "matmul, 64 × 64 × 16 blocks", shape := "512 × 512 × 512", out := "out"
      mem := [("a", a), ("b", b), ("out", Mat.zeros 512 512)]
      launch := one (Examples.matmul 64 64 16)
      ref := fun _ => matmulRef 512 512 512 a.data b.data },
    { name := "softmaxLoop", shape := "512 × 2048", out := "out"
      mem := [("x", sx), ("out", Mat.zeros 512 2048)]
      launch := one (Examples.softmaxLoop 16 16)
      ref := fun _ => softmaxRows 512 2048 sx.data },
    { name := "softmaxLoop, 4 × 128 blocks", shape := "512 × 2048", out := "out"
      mem := [("x", sx), ("out", Mat.zeros 512 2048)]
      launch := one (Examples.softmaxLoop 4 128)
      ref := fun _ => softmaxRows 512 2048 sx.data },
    { name := "attentionRes", shape := "N = M = 1024, K = D = 32", out := "out"
      mem := [("q", q), ("k", km), ("v", v), ("res", res), ("out", Mat.zeros 1024 32)]
      launch := one (Kernels.attentionRes 16 16 32 32) [("scale", scale)]
      ref := fun _ => attentionRef 1024 1024 32 scale q.data km.data v.data res.data },
    { name := "attentionRes, 32-row blocks", shape := "N = M = 1024, K = D = 32", out := "out"
      mem := [("q", q), ("k", km), ("v", v), ("res", res), ("out", Mat.zeros 1024 32)]
      launch := one (Kernels.attentionRes 32 32 32 32) [("scale", scale)]
      ref := fun _ => attentionRef 1024 1024 32 scale q.data km.data v.data res.data } ]

/-- A ratio to two significant figures, in plain digits. -/
def ratio (x : Float) : String :=
  if x ≥ 100 then s!"{(Float.round x).toUInt64}" else
  let t := (Float.round (x * 10)).toUInt64
  s!"{t / 10}.{t % 10}"

/-- Every stage of a case run on the GPU, against the interpreter and the
reference: the worst of each, and how many stages were over `tol`. -/
def checkCase (c : Case) (threads : Nat) (p : Printer) : IO (Float × Float × Nat) := do
  let mem ← runCase c threads p
  let mut wi : Float := 0
  let mut wr : Float := 0
  let mut bad := 0
  for (name, interp, ref) in c.stages do
    let some m := mem.lookup name | throw (IO.userError s!"no matrix {name}")
    let di := scaledDiff m.data interp
    let dr := scaledDiff m.data ref
    if di > tol || dr > tol then
      IO.eprintln s!"{c.suite} ({p.label}), {c.label}, {name}: off by {di} from the interpreter, {dr} from the reference"
      bad := bad + 1
    wi := max wi di
    wr := max wr dr
  return (wi, wr, bad)

/-- Threads per threadgroup the fast kernels' timings try. -/
def tuneThreads : List Nat := [64, 128, 256, 512, 1024]

/-- The GPU time of one dispatch (the best of five runs of 20, after a warm-up),
the wall time of one launch with its copies, and the result's difference from
`ref`. -/
def timeOn (b : Bench) (p : Printer) (ref : FloatArray) (threads := Metal.threadsPerGroup) :
    IO (Option (Float × Float × Float)) := do
  try
    let (mem, _) ← runLaunch b.mem b.launch (threads := threads) (printer := p)
    let t1 ← IO.monoNanosNow
    let _ ← runLaunch b.mem b.launch (threads := threads) (printer := p)
    let wall ← secondsSince t1
    -- The best of five runs of 20 dispatches, so the GPU's clock has ramped up.
    let mut gpu := Float.inf
    for _ in [0:5] do
      let (_, g) ← runLaunch b.mem b.launch 20 (threads := threads) (printer := p)
      gpu := min gpu g
    let some m := mem.lookup b.out | throw (IO.userError "no output")
    return some (gpu, wall, scaledDiff m.data ref)
  catch e =>
    IO.eprintln s!"  {b.name} ({p.label}, {threads} threads): {e}"
    return none

def main (args : List String) : IO UInt32 := do
  let seeds := (args[0]? >>= String.toNat?).getD 100
  let dir : Option String := (args[1]?).filter (· != "-")
  let threads := (args[2]? >>= String.toNat?).getD Metal.threadsPerGroup
  IO.println s!"tileproof-metal on {← deviceName}"
  let ks := allKernels
  let printers := if threads % 32 == 0 then [Printer.plain, .fast] else [.plain]
  -- Print and compile every kernel first, so a compiler error names its kernel.
  for p in [Printer.plain, .fast] do
    let mut lib := if p == .plain then Metal.header else MetalFast.libHeader
    for k in ks do
      let (src, floats) ← p.source k
      lib := lib ++ (src.drop (if p == .plain then Metal.header.length else MetalFast.libHeader.length)).toString ++ "\n"
      compile src (p.fnName k)
      IO.println s!"  compiled {p.fnName k} ({floats * 4} bytes of threadgroup memory)"
    if let some dir := dir then
      IO.FS.createDirAll dir
      let file := if p == .plain then "kernels.metal" else "kernels-fast.metal"
      IO.FS.writeFile (System.FilePath.mk dir / file) lib
      -- The whole library compiles as one, too.
      compile lib (p.fnName ks.head!)
      IO.println s!"  wrote {dir}/{file}"
  IO.println s!"{suites.length} suites, {seeds} seeds each, {threads} threads per program, on the GPU (Float32) against the interpreter and the reference (Float64)"
  IO.println "| Suite | Cases | plain vs interpreter | plain vs reference | fast vs interpreter | fast vs reference |"
  IO.println "| --- | --- | --- | --- | --- | --- |"
  let mut failed := 0
  for suite in suites do
    let mut w : List (Float × Float) := printers.map fun _ => (0, 0)
    let mut n := 0
    for s in [0:seeds] do
      let c ← match suite.gen s with
        | .ok c => pure c
        | .error e => IO.eprintln s!"{suite.name}, seed {s}: {e}"; failed := failed + 1; continue
      let mut w' := []
      for (p, (wi, wr)) in printers.zip w do
        let (di, dr, bad) ← checkCase c threads p
        failed := failed + bad
        w' := w' ++ [(max wi di, max wr dr)]
      w := w'
      n := n + 1
    let cols := w.map (fun (a, b) => s!"{sci a} | {sci b}")
    let cols := if printers.length == 1 then cols ++ ["— | —"] else cols
    IO.println s!"| {suite.name} | {n} | {" | ".intercalate cols} |"
  IO.println ""
  IO.println "Timings: the reference's plain Lean loops on one CPU core (Float64) against one dispatch on the GPU."
  IO.println s!"Plain kernels at {Metal.threadsPerGroup} threads; the fast ones at the best of {tuneThreads} threads per threadgroup, each run checked."
  IO.println "| Kernel | Shape | CPU reference | GPU, plain | GPU, fast | threads | fast with copies | fast vs plain | fast vs CPU | fast vs reference |"
  IO.println "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"
  for b in benches do
    let t0 ← IO.monoNanosNow
    let ref ← force b.ref
    let cpu ← secondsSince t0
    let plain ← timeOn b .plain ref
    let mut best : Option (Nat × Float × Float × Float) := none
    for t in tuneThreads do
      if let some (g, w, d) ← timeOn b .fast ref t then
        if d > benchTol then
          IO.eprintln s!"{b.name} ({t} threads): off by {d}"
          failed := failed + 1
        best := match best with
          | some (bt, bg, bw, bd) => if g < bg then some (t, g, w, max d bd) else some (bt, bg, bw, max d bd)
          | none => some (t, g, w, d)
    if let some (_, _, d) := plain then
      if d > benchTol then
        IO.eprintln s!"{b.name} (plain): off by {d}"
        failed := failed + 1
    let pg := plain.map (·.1)
    let cell (o : Option Float) := match o with | some t => fmt t | none => "—"
    match best with
    | some (t, fg, fw, d) =>
      let vsPlain := match pg with | some p => s!"{ratio (p / fg)}×" | none => "—"
      IO.println s!"| {b.name} | {b.shape} | {fmt cpu} | {cell pg} | {fmt fg} | {t} | {fmt fw} | {vsPlain} | {ratio (cpu / fg)}× | {sci d} |"
    | none =>
      IO.println s!"| {b.name} | {b.shape} | {fmt cpu} | {cell pg} | — | — | — | — | — | — |"
      failed := failed + 1
  -- Apple's own matrix multiply, for scale.
  let g := rng 12345
  let (_, g) := randMat g 1 (1 <<< 20)
  let (_, g) := randMat g 1 (1 <<< 20)
  let (a, g) := randMat g 512 512
  let (b, _) := randMat g 512 512
  let mut mps := Float.inf
  let mut c := FloatArray.empty
  for _ in [0:5] do
    let (c', t) ← mpsMatmul a.data b.data 512 512 512 20
    c := c'
    mps := min mps t
  let d := scaledDiff c (matmulRef 512 512 512 a.data b.data)
  IO.println s!"| MPSMatrixMultiplication (Apple's) | 512 × 512 × 512 | | | {fmt mps} | | | | | {sci d} |"
  if failed > 0 then
    IO.eprintln s!"{failed} comparisons failed"
    return 1
  IO.println "all agree"
  return 0
