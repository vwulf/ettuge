import TileProof.Bench
import TileProofCuda.Run

/-!
```
tileproof-cuda print DIR [SEEDS]          # no GPU: what to compile, for SEEDS seeds of every suite
tileproof-cuda check DIR [SEEDS] [SUITE…] # on the GPU: every suite, against the interpreter
tileproof-cuda bench DIR [WARMUP REPS ROUNDS] [--small]  # on the GPU: our kernels against hand-written ones
```

The speed gate of roadmap phase T7, on an NVIDIA GPU.

`print` writes `DIR/ttir/NAME.ttir` for every kernel the suites and the timings
launch, `DIR/compile.txt` (a kernel and its warps a line) for whoever compiles
them (`tileproof-compile DIR --list …`, with no Python, or
`scripts/cuda-cubins.py`; the cubins are the same bytes), and `DIR/hand.txt`, the
hand-written kernels to compile with the same block sizes.

`check` runs the launches of every suite's cases on the GPU in `f64` and `f32`
and compares each stage with the interpreter and the plain-Lean reference.

`bench` times each problem four ways, over the same choice of block sizes and
warps for each, and reports the fastest of each:

* **ours**: the kernel as every check runs it;
* **ours, aligned**: with the promise that sizes are multiples of 16
  (`TTIR.Variant.aligned`), which Triton makes by itself for a Python kernel;
* **by hand**: written in Triton Python in the usual way (`scripts/cuda_hand.py`),
  masked at the edges like ours, compiled by the same compiler with the same
  promise, launched by the same code;
* **by hand, no masks**: the same without masks, right only when every size is a
  multiple of its block, so other blocks are not tried.

Every timed launch's output is checked. A matrix product in `f32` is timed twice:
exactly rounded, and with TF32 inputs, which is what `tl.dot` does by default.
-/

open TileProof TileProof.Check TileProof.Farm TileProof.Bench TileProof.TTIR TileProofCuda

/-- Float64 on the GPU against Float64 in Lean: the summation order differs. -/
def tol64 : Float := 1e-11
def tol32 : Float := 1e-5
/-- The timings' sums are longer (2048 and 4096 terms). -/
def benchTol64 : Float := 1e-11
def benchTol32 : Float := 1e-4
/-- TF32 rounds a product's inputs to 10 bits of mantissa (2⁻¹¹ ≈ 5e-4). -/
def benchTolTF32 : Float := 2e-3

/-- What a timed kernel computes in. -/
inductive Ty where
  | f64 | f32
  /-- `f32` with TF32 matrix products, Triton's default for `f32`. -/
  | tf32
  deriving BEq, Hashable

def Ty.label : Ty → String
  | .f64 => "f64" | .f32 => "f32" | .tf32 => "f32, TF32 products"

def Ty.word : Ty → String
  | .f64 => "f64" | .f32 => "f32" | .tf32 => "tf32"

def Ty.variant (t : Ty) (aligned : Bool) : Variant :=
  { f32 := t != .f64, tf32 := t == .tf32, aligned }

def Ty.tol : Ty → Float
  | .f64 => benchTol64 | .f32 => benchTol32 | .tf32 => benchTolTF32

/-! ## The timed problems -/

/-- A block size and a number of warps to try. -/
structure Config where
  /-- The kernel's family, as `scripts/cuda_hand.py` names it. -/
  family : String
  blocks : List Nat
  warps : Nat
  kernel : Kernel

structure Problem where
  name : String
  shape : String
  /-- The size each block size divides up, in the same order. -/
  dims : List Nat
  configs : List Config
  mem : Unit → Mem
  scalars : List (String × Float) := []
  /-- What the output is compared with, worked out once for all the runs. -/
  ref : Mem → FloatArray
  /-- What of the output is compared. -/
  view : FloatArray → FloatArray := id
  /-- TF32 changes nothing where there is no matrix product. -/
  tys : List Ty := [.f64, .f32, .tf32]

/-- `max |a - b| / max |b|`; `∞` for different lengths or a NaN. -/
def relDiff (a b : FloatArray) : Float := Id.run do
  if a.size != b.size then return Float.inf
  let mut top : Float := 0
  let mut m : Float := 0
  for i in [0:a.size] do
    let e := Float.abs (a.get! i - b.get! i)
    if e.isNaN then return Float.inf
    m := max m e
    top := max top (Float.abs (b.get! i))
  return if top == 0 then m else m / top

/-- A matrix with entries in `[-1, 1)`, each a hash of its index (quicker than
`randMat`, which goes through lists). -/
def hashMat (seed rows cols : Nat) : Mat :=
  Mat.ofFn rows cols fun i j =>
    let x := (i * cols + j + 1).toUInt64 * 0x9E3779B97F4A7C15 + seed.toUInt64 * 0xD1B54A32D192ED03
    let x := (x ^^^ (x >>> 30)) * 0xBF58476D1CE4E5B9
    let x := (x ^^^ (x >>> 27)) * 0x94D049BB133111EB
    let x := x ^^^ (x >>> 31)
    (x >>> 11).toFloat / 4503599627370496.0 - 1

/-- `m v`. -/
def matVec (rows cols : Nat) (m v : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity rows
  for i in [0:rows] do
    let mut acc : Float := 0
    for j in [0:cols] do acc := acc + m.get! (i * cols + j) * v.get! j
    o := o.push acc
  return o

def get (mem : Mem) (n : String) : FloatArray := ((mem.lookup n).map (·.data)).getD .empty

/-- `out = a b` is checked on a random vector (Freivalds): `out r = a (b r)`. A
wrong entry shows unless `r` is unlucky, and it costs three products of a matrix
and a vector. -/
def probe (m : Nat) : FloatArray := (hashMat 99 m 1).data

/-- `f(x wᵀ + b) + res` for `x : n × i`, `w : o × i`. -/
def linearRef (n i o : Nat) (x w b res : FloatArray) (relu : Bool) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * o)
  for r in [0:n] do
    for c in [0:o] do
      let mut acc : Float := 0
      for l in [0:i] do acc := acc + x.get! (r * i + l) * w.get! (c * i + l)
      if b.size == o then acc := acc + b.get! c
      if relu then acc := max acc 0
      if res.size == n * o then acc := acc + res.get! (r * o + c)
      out := out.push acc
  return out

def configs (family : String) (mk : List Nat → Kernel) (blocks : List (List Nat))
    (warps : List Nat := [4, 8]) : List Config :=
  blocks.flatMap fun b => warps.map fun w => ⟨family, b, w, mk b⟩

def linearBlocks : List (List Nat) :=
  [[32, 32, 32], [64, 32, 32], [64, 64, 32], [128, 64, 32], [128, 64, 64], [128, 128, 32]]

/-- The last four are the launches of a ProofFormer block (`linear` three times).
`small` is for the stand-in driver, which runs them on the CPU. -/
def problems (small : Bool) : List Problem :=
  let three (f : Nat → Nat → Nat → Kernel) : List Nat → Kernel
    | [a, b, c] => f a b c
    | _ => f 16 16 16
  let n := if small then 256 else 4096
  let d := 64
  let h := 256
  let big := if small then 128 else 2048
  let len := if small then 1 <<< 14 else 1 <<< 24
  [ { name := "vadd", shape := s!"N = {len}"
      dims := [len]
      configs := configs "vadd" (fun b => Examples.vadd (b.headD 256)) [[256], [1024], [4096]]
      mem := fun _ => [("x", hashMat 1 1 len), ("y", hashMat 2 1 len), ("out", Mat.zeros 1 len)]
      tys := [.f64, .f32]
      ref := fun m => vaddRef (get m "x") (get m "y") },
    { name := "matmul", shape := s!"{big} × {big} × {big}"
      dims := [big, big, big]
      configs := configs "matmul" (three Examples.matmul) linearBlocks
      mem := fun _ => [("a", hashMat 3 big big), ("b", hashMat 4 big big), ("out", Mat.zeros big big)]
      ref := fun m => matVec big big (get m "a") (matVec big big (get m "b") (probe big))
      view := fun o => if o.size == big * big then matVec big big o (probe big) else .empty },
    { name := "softmaxLoop", shape := s!"{n} × {n}"
      dims := [n, n]
      configs := configs "softmaxLoop" (fun | [a, b] => Examples.softmaxLoop a b | _ => Examples.softmaxLoop 16 16)
        [[4, 128], [16, 64], [16, 128], [32, 128], [64, 64]]
      mem := fun _ => [("x", hashMat 5 n n), ("out", Mat.zeros n n)]
      tys := [.f64, .f32]
      ref := fun m => softmaxRows n n (get m "x") },
    { name := "linear", shape := s!"{n} × {d} → {d}"
      dims := [n, d, d]
      configs := configs "linear" (three Kernels.linear) linearBlocks
      mem := fun _ => [("x", hashMat 6 n d), ("w", hashMat 7 d d), ("out", Mat.zeros n d)]
      ref := fun m => linearRef n d d (get m "x") (get m "w") .empty .empty false },
    { name := "attentionRes", shape := s!"N = M = {n}, K = D = {d}"
      dims := [n, n]
      configs := configs "attentionRes" (fun | [a, b] => Kernels.attentionRes a b 64 64 | _ => Kernels.attentionRes 16 16 64 64)
        [[32, 32], [64, 32], [64, 64], [128, 32], [128, 64]]
      mem := fun _ => [("q", hashMat 8 n d), ("k", hashMat 9 n d), ("v", hashMat 10 n d),
        ("res", hashMat 11 n d), ("out", Mat.zeros n d)]
      scalars := [("scale", 8)]
      ref := fun m => attentionRef n n d 8 (get m "q") (get m "k") (get m "v") (get m "res") },
    { name := "linearBiasRelu", shape := s!"{n} × {d} → {h}"
      dims := [n, h, d]
      configs := configs "linearBiasRelu" (three Kernels.linearBiasRelu) linearBlocks
      mem := fun _ => [("x", hashMat 12 n d), ("w", hashMat 13 h d), ("b", hashMat 14 1 h), ("out", Mat.zeros n h)]
      ref := fun m => linearRef n d h (get m "x") (get m "w") (get m "b") .empty true },
    { name := "linearBiasRes", shape := s!"{n} × {h} → {d}"
      dims := [n, d, h]
      configs := configs "linearBiasRes" (three Kernels.linearBiasRes) linearBlocks
      mem := fun _ => [("x", hashMat 15 n h), ("w", hashMat 16 d h), ("b", hashMat 17 1 d),
        ("res", hashMat 18 n d), ("out", Mat.zeros n d)]
      ref := fun m => linearRef n h d (get m "x") (get m "w") (get m "b") (get m "res") false } ]

/-- The launches of one ProofFormer block: each problem and how many times. -/
def blockLaunches : List (String × Nat) :=
  [("linear", 3), ("attentionRes", 1), ("linearBiasRelu", 1), ("linearBiasRes", 1)]

/-! ## Printing -/

/-- The suites with these names; all of them if there are none. -/
def suiteNamed (names : List String) : List Suite :=
  if names.isEmpty then suites else suites.filter fun s => names.contains s.name

def print (dir : System.FilePath) (seeds : Nat) : IO UInt32 := do
  let mut ks : List Kernel := []
  for s in suites do
    let cs ← (List.range seeds).filterMapM fun i => match s.gen i with
      | .ok c => return some c
      | .error e => throw (IO.userError s!"{s.name}, seed {i}: {e}")
    for k in kernelsOf cs do
      unless ks.any (·.name == k.name) do ks := ks ++ [k]
  let ttir := dir / "ttir"
  IO.FS.createDirAll ttir
  let mut lines : Array String := #[]
  let mut written : Std.HashSet String := {}
  let emit (k : Kernel) (v : Variant) : IO String := do
    let name := k.name ++ v.suffix
    match k.ttirAs v with
    | .error e => throw (IO.userError s!"printing {name}: {e}")
    | .ok ir => IO.FS.writeFile (ttir / s!"{name}.ttir") ir
    return name
  for k in ks do
    for f32 in [false, true] do
      lines := lines.push s!"{← emit k { f32 }} 4"
  written := .ofArray lines
  let mut hand : Array String := #[]
  for p in problems false do
    for c in p.configs do
      for ty in p.tys do
        for aligned in [false, true] do
          let line := s!"{← emit c.kernel (ty.variant aligned)} {c.warps}"
          unless written.contains line do
            lines := lines.push line
            written := written.insert line
        hand := hand.push <| " ".intercalate <|
          [c.family, c.kernel.name, ty.word, toString c.warps] ++ c.blocks.map toString
  IO.FS.writeFile (dir / "compile.txt") ("\n".intercalate lines.toList ++ "\n")
  IO.FS.writeFile (dir / "hand.txt") ("\n".intercalate hand.toList ++ "\n")
  IO.println s!"tileproof-cuda: {ks.length} suite kernels; {lines.size} cubins of ours and {2 * hand.size} by hand to compile, listed in {dir}"
  return 0

/-! ## Checking -/

def check (dir : System.FilePath) (seeds : Nat) (names : List String) : IO UInt32 := do
  let cubins := dir / "cubin"
  let missing := names.filter fun n => !suites.any (·.name == n)
  unless missing.isEmpty do throw (IO.userError s!"no suite {missing}")
  let mut cache : Std.HashMap String Compiled := {}
  let mut failed := 0
  let mut cases := 0
  IO.println s!"{(suiteNamed names).length} suites, {seeds} seeds each, on the GPU against the interpreter and the reference (Float64)"
  IO.println "| Suite | f64 vs interpreter | f64 vs reference | f32 vs interpreter | f32 vs reference |"
  IO.println "| --- | --- | --- | --- | --- |"
  for suite in suiteNamed names do
    let mut cells : List String := []
    for f32 in [false, true] do
      let v : Variant := { f32 }
      let tol := if f32 then tol32 else tol64
      let mut wi : Float := 0
      let mut wr : Float := 0
      let mut broken := false
      for s in [0:seeds] do
        try
          let c ← IO.ofExcept (suite.gen s)
          let mut mem := c.mem
          for l in c.launches do
            let name := l.kernel.name ++ v.suffix
            let k ← match cache[name]? with
              | some k => pure k
              | none => TileProofCuda.load cubins name 4 v
            cache := cache.insert name k
            mem := (← TileProofCuda.runLaunch k mem l).1
          cases := cases + 1
          for (name, interp, ref) in c.stages do
            let out := get mem name
            let di := scaledDiff out interp
            let dr := scaledDiff out ref
            if di > tol || dr > tol then
              IO.eprintln s!"{suite.name} ({if f32 then "f32" else "f64"}), {c.label}, {name}: off by {di} from the interpreter, {dr} from the reference"
              failed := failed + 1
            wi := max wi di
            wr := max wr dr
        catch e =>
          IO.eprintln s!"{suite.name} ({if f32 then "f32" else "f64"}), seed {s}: {e}"
          failed := failed + 1
          broken := true
          break
      cells := cells ++ (if broken then ["failed", "failed"] else [sci wi, sci wr])
    IO.println s!"| {suite.name} | {" | ".intercalate cells} |"
    (← IO.getStdout).flush
  if failed > 0 then
    IO.println s!"{failed} checks FAILED, {cases} cases ran"
    return 1
  IO.println s!"all agree ({cases} cases)"
  return 0

/-! ## Timing -/

/-- `a / b` to two decimals. -/
def ratio2 (a b : Float) : String :=
  let n := (Float.round (a / b * 100)).toUInt64.toNat
  s!"{n / 100}.{if n % 100 < 10 then "0" else ""}{n % 100}×"

/-- Who wrote the kernel. -/
inductive Style where
  | ours | oursAligned | hand | handNoMasks
  deriving BEq

def Style.label : Style → String
  | .ours => "ours" | .oursAligned => "ours, aligned" | .hand => "by hand" | .handNoMasks => "by hand, no masks"

def Style.all : List Style := [.ours, .oursAligned, .hand, .handNoMasks]

def Style.load (s : Style) (dir : System.FilePath) (c : Config) (ty : Ty) : IO Compiled :=
  let v := ty.variant (s != .ours)
  let name := c.kernel.name ++ (ty.variant false).suffix
  match s with
  | .ours | .oursAligned => TileProofCuda.load (dir / "cubin") (c.kernel.name ++ v.suffix) c.warps v
  | .hand => TileProofCuda.load (dir / "hand") (name ++ "_hand") c.warps v
  | .handNoMasks => TileProofCuda.load (dir / "hand") (name ++ "_nomask") c.warps v

def bench (dir : System.FilePath) (t : Timing) (small : Bool) : IO UInt32 := do
  let mut failed := 0
  let mut tooBig := 0
  let mut all : Array String := #["problem\ttype\tstyle\tblocks\twarps\tnanoseconds\terror"]
  let mut best : List ((String × Ty) × List (Option Float)) := []
  IO.println s!"The time of one launch by the GPU's events: {t.warmup} launches to warm up, then the best of {t.rounds} rounds of {t.reps}."
  IO.println s!"Each cell is the fastest of the block sizes and warps tried; every output is checked."
  let header := " | ".intercalate (Style.all.map Style.label)
  IO.println s!"| Kernel | Shape | Type | {header} | aligned vs by hand | worst error |"
  IO.println "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
  for p in problems small do
    let mem := p.mem ()
    let ref := p.ref mem
    for ty in p.tys do
      let mut worst : Float := 0
      let mut cells : List String := []
      let mut times : List (Option Float) := []
      for style in Style.all do
        let mut top : Option (Float × Config) := none
        for c in p.configs do
          let blocks := "x".intercalate (c.blocks.map toString)
          -- With no masks a block over the edge reads and writes past the end.
          if style == .handNoMasks && !(p.dims.zip c.blocks).all (fun (n, b) => n % b == 0) then
            continue
          try
            let k ← style.load dir c ty
            let (after, secs) ← TileProofCuda.runLaunch k mem (one c.kernel p.scalars) t
            let e := relDiff (p.view (get after "out")) ref
            all := all.push s!"{p.name}\t{ty.word}\t{style.label}\t{blocks}\t{c.warps}\t{(Float.round (secs * 1e9)).toUInt64}\t{e}"
            if e > ty.tol || e.isNaN then
              IO.eprintln s!"{p.name} {blocks} {c.warps} warps ({ty.word}, {style.label}): off by {e}"
              failed := failed + 1
            else
              worst := max worst e
              if (top.map fun (s, _) => decide (secs < s)).getD true then top := some (secs, c)
          catch e =>
            -- Blocks too big for this GPU are not a candidate, for either side.
            if ((toString e).splitOn "bytes of shared memory, the GPU has").length > 1 then
              tooBig := tooBig + 1
            else
              IO.eprintln s!"{p.name} {blocks} {c.warps} warps ({ty.word}, {style.label}): {e}"
              failed := failed + 1
        times := times ++ [top.map (·.1)]
        cells := cells ++ [match top with
          | some (s, c) => s!"{fmt s} ({"×".intercalate (c.blocks.map toString)}, {c.warps} warps)"
          | none => "—"]
      let vs := match times[1]?.join, times[2]?.join with
        | some a, some h => ratio2 a h
        | _, _ => "—"
      IO.println s!"| {p.name} | {p.shape} | {ty.label} | {" | ".intercalate cells} | {vs} | {sci worst} |"
      (← IO.getStdout).flush
      best := best ++ [((p.name, ty), times)]
      IO.FS.writeFile (dir / "bench.tsv") ("\n".intercalate all.toList ++ "\n")
  -- The six launches of a block, from the rows above.
  for ty in [Ty.f64, .f32, .tf32] do
    let total (i : Nat) : Option Float := blockLaunches.foldlM (init := 0) fun acc (n, times) => do
      let ts ← best.lookup (n, ty)
      return acc + times.toFloat * (← ts[i]?.join)
    let cells := (List.range 4).map fun i => ((total i).map fmt).getD "—"
    let vs := match total 1, total 2 with
      | some a, some h => ratio2 a h
      | _, _ => "—"
    IO.println s!"| the block's six launches, added up | {if small then 256 else 4096} tokens, d = 64, h = 256 | {ty.label} | {" | ".intercalate cells} | {vs} | |"
  IO.println s!"{tooBig} choices of blocks left out: they need more shared memory than this GPU has"
  IO.println s!"every run is in {dir / "bench.tsv"}"
  if failed > 0 then
    IO.println s!"{failed} runs FAILED"
    return 1
  return 0

def main (args : List String) : IO UInt32 := do
  let num (i d : Nat) : Nat := (args[i]? >>= String.toNat?).getD d
  let gpu : IO Unit := do
    let (name, cap) ← deviceRaw
    IO.println s!"tileproof-cuda on {name}"
    -- The cubins are for sm_80, and a cubin runs on its own major version.
    if cap < 80 || cap ≥ 90 then
      throw (IO.userError s!"the kernels are compiled for sm_80, which runs on sm_80 to sm_89, not sm_{cap}")
  match args with
  | "print" :: dir :: _ => print dir (num 2 24)
  | "check" :: dir :: rest => gpu; check dir (num 2 24) (rest.drop 1)
  | "bench" :: dir :: _ =>
    gpu
    bench dir { warmup := num 2 10, reps := num 3 20, rounds := num 4 5 } (args.contains "--small")
  | _ =>
    IO.eprintln "usage: tileproof-cuda (print DIR [SEEDS] | check DIR [SEEDS] [SUITE…] | bench DIR [WARMUP REPS ROUNDS] [--small])"
    return 2
