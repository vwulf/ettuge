import JaxProof
import ProofFormer.TensorSuite

/-! `jaxproof-check [SEEDS] [DIR]`: ProofFormer's block, traced to StableHLO and
run on XLA's CPU client from Lean. Exits non-zero on a failure.

1. ProofFormer's backend suite on the `Xla` backend (round trip, softmax rows,
   agreement with `Block.run`, permutation equivariance), `SEEDS` seeds.
2. Random widths: `SEEDS` blocks with `d, k ≤ 40`, `h, n ≤ 48`, XLA against
   the program's meaning (`Hlo.eval`, which `eval_run_block` proves is the
   block) and against ProofFormer's `Flat` backend.
3. A rough timing of one block against `Flat`.
4. Gradients as programs (`JaxProof.Grad`): output, loss and every parameter's
   gradient on XLA against ProofFormer's tape, at random widths; a wrong
   printer must fail.
5. Training: `proofformer-train`'s student–teacher run, each AdamW step one XLA
   program, against the same run on the tape.

With `DIR`, writes `DIR/block.mlir`, the printed block at `d = 4, k = 3, h = 5,
n = 6`, in the precision the backend runs (f32 on Metal).

`jaxproof-check timing` runs only the timing: the first block (its one compile
and a run), then the 50 blocks twice, with the executable cached.

`jaxproof-check block N [REPS] [FILE]` runs one block at the size `tileproof-cuda bench`
times (`d = k = 64`, `h = 256`, `N` tokens): checks it against `Flat`, then
prints the fastest of `REPS` runs (default 100) on the device alone. `Flat` takes
minutes at 4096 tokens, so `jaxproof-check block-ref N FILE`, which needs no
plugin, writes its output, bit for bit, for `block N REPS FILE` to read. -/

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite JaxProof

/-- The largest entrywise difference, relative to the largest entry of `b`
(at least 1). -/
def relDiff (a b : List Float) : Float :=
  let m := b.foldl (fun m x => max m (Float.abs x)) 1
  (a.zip b).foldl (fun d (x, y) => max d (Float.abs (x - y))) 0 / m

/-- One block at random widths: XLA against `Hlo.eval` and against `Flat`. -/
def widthsCase (seed : Nat) : IO (Float × Float × String) := do
  let g : Rng := ⟨seed.toUInt64 * 6364136223846793005 + 17⟩
  let (u, g) := g.floats 4
  let pick (x : Float) (hi : Nat) : Nat := 1 + ((x + 1) / 2 * hi.toFloat).floor.toUInt64.toNat % hi
  let d := pick u[0]! 40
  let k := pick u[1]! 40
  let h := pick u[2]! 48
  let n := pick u[3]! 48
  let (blk, g) := g.block d k h
  let (xs, _) := g.dense [n, d]
  let scale := Float.sqrt k.toFloat
  let prog := (BlockT.ofBlock (T := Hlo Float) blk).run scale (ofDense (T := Hlo Float) (s := [n, d]) xs)
  let xla ← JaxProof.run prog
  let meaning := Hlo.eval prog
  let flat : Flat [n, d] := (BlockT.ofBlock (T := Flat) blk).run scale (ofDense (T := Flat) (s := [n, d]) xs)
  let xlaL := Dense.toList [n, d] xla
  return (relDiff xlaL (Dense.toList [n, d] meaning), relDiff xlaL flat.data.toList,
    s!"d={d} k={k} h={h} n={n}")

/-- The larger block's weights and `n` tokens. -/
def largeInput (n : Nat) : Block (Vec 64) (Vec 64) (Vec 256) Float × Dense Float [n, 64] :=
  let g : Rng := ⟨42⟩
  let (blk, g) := g.block 64 64 256
  (blk, (g.dense [n, 64]).1)

/-- `Flat`'s output for the larger block. -/
def largeRef (n : Nat) : FloatArray :=
  let (blk, xs) := largeInput n
  let y : Flat [n, 64] := (BlockT.ofBlock (T := Flat) blk).run 8 (ofDense (T := Flat) (s := [n, 64]) xs)
  ⟨y.data.toList.toArray⟩

/-- One larger block: XLA's output against `Flat`'s (from `ref`, if given), and
the fastest of `reps` runs of the compiled program, copies in and out left out. -/
def largeBlock (n reps : Nat) (ref : Option String) : IO UInt32 := do
  let f32 ← useF32
  let tf32 := f32 && (← defaultPrecision)
  -- As `tileproof-cuda bench`: 2e-3 when the products' inputs are rounded to TF32.
  let tol : Float := if tf32 then 2e-3 else if f32 then 1e-4 else 1e-11
  let flat ← match ref with
    | none => pure (largeRef n)
    | some file =>
      let xs ← (← IO.FS.lines file).mapM fun l => match l.toNat? with
        | some b => pure (Float.ofBits b.toUInt64)
        | none => throw (IO.userError s!"{file}: not a float's bits: {l}")
      pure ⟨xs⟩
  if flat.size != n * 64 then throw (IO.userError s!"the reference has {flat.size} entries, not {n * 64}")
  let (blk, xs) := largeInput n
  let prog := (BlockT.ofBlock (T := Hlo Float) blk).run 8 (ofDense (T := Hlo Float) (s := [n, 64]) xs)
  let p := prog.print
  setReps reps.toUInt32
  let out ← runPrinted p
  let secs ← bestSeconds
  setReps 1
  let off := relDiff out.toList flat.toList
  let kind := if tf32 then "f32, XLA's default products" else if f32 then "f32" else "f64"
  IO.println s!"one block, {n} tokens, d = k = 64, h = 256, {kind}: \
    {(Float.round (secs * 1e6)).toUInt64} µs (fastest of {reps}); off from Flat by {sci off}"
  if out.size != n * 64 || off.isNaN || off > tol then
    IO.eprintln "  FAILED"
    return 1
  return 0

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 200
  let dir := args[1]?
  if let ["block-ref", n, file] := args then
    let some n := n.toNat? | throw (IO.userError "usage: jaxproof-check block-ref N FILE")
    IO.FS.writeFile file (String.join ((largeRef n).toList.map fun x => s!"{x.toBits}\n"))
    return 0
  -- Tolerances. In f64 (XLA's CPU client) the only differences are summation
  -- order. In f32 (Metal) every argument is rounded and every operation is f32,
  -- against references in f64: 1e-5 relative on the forward checks (about 80
  -- f32 ulps), 1e-4 on gradients, and for training only that the loss falls
  -- tenfold and ends within 5% of the tape's (400 f32 steps compound).
  let f32 ← useF32
  let tol : Float := if f32 then 1e-5 else 1e-12
  let gradTol : Float := if f32 then 1e-4 else 1e-11
  IO.println s!"PJRT C API {← apiVersion}, platform {← platform}, plugin {← pluginPath}, {if f32 then "f32" else "f64"}"
  if args.head? == some "timing" then
    let t0 ← IO.monoMsNow
    let _ ← timeBlock Xla 1
    let t1 ← IO.monoMsNow
    IO.println s!"\nfirst block of d=32 k=16 h=64 n=64 on XLA (compile and run): {t1 - t0} ms"
    for i in [1:3] do
      IO.println s!"timing {i}, 50 blocks: Flat {← timeBlock Flat 50} ms, XLA {← timeBlock Xla 50} ms"
    return 0
  if args.head? == some "block" then
    let some n := args[1]? >>= String.toNat? | throw (IO.userError "usage: jaxproof-check block N [REPS] [FILE]")
    return ← largeBlock n ((args[2]? >>= String.toNat?).getD 100) args[3]?
  let mut ok := true

  -- 1. The backend suite.
  let r := checkMany Xla seeds
  IO.println s!"\nbackend suite on XLA, {seeds} seeds (d=4 k=3 h=5 n=6), tolerance {sci tol}"
  IO.println s!"  round trip     {sci r.roundTrip}"
  IO.println s!"  softmax rows   {sci r.softmaxSum}"
  IO.println s!"  vs Block.run   {sci r.vsReference}"
  IO.println s!"  equivariance   {sci r.equivariance}"
  -- In f32 the round trip rounds each entry (all in [-1, 1]) once: at most 2⁻²⁴.
  let suiteOk := if f32 then
      r.roundTrip ≤ 5.97e-8 && r.softmaxSum ≤ tol && r.vsReference ≤ tol && r.equivariance ≤ tol
    else r.ok tol
  if !suiteOk then
    IO.eprintln "  FAILED"
    ok := false

  -- 2. Random widths.
  let mut worstEval : Float := 0
  let mut worstFlat : Float := 0
  let mut worstAt := ""
  for s in [0:seeds] do
    let (e, f, shape) ← widthsCase s
    if e > worstEval then worstAt := shape
    worstEval := max worstEval e
    worstFlat := max worstFlat f
  IO.println s!"\nrandom widths, {seeds} blocks (d, k ≤ 40, h, n ≤ 48)"
  IO.println s!"  XLA vs Hlo.eval  {sci worstEval}  (worst at {worstAt})"
  IO.println s!"  XLA vs Flat      {sci worstFlat}"
  if worstEval > tol || worstFlat > tol then
    IO.eprintln "  FAILED"
    ok := false

  -- 2b. A wrong printer (`max` printed as `minimum`, so ReLU is wrong) must fail.
  let mut caught := 0
  let mutSeeds := 24
  for s in [0:mutSeeds] do
    let g : Rng := ⟨s.toUInt64 * 31 + 7⟩
    let (blk, g) := g.block 4 3 5
    let (xs, _) := g.dense [6, 4]
    let prog := (BlockT.ofBlock (T := Hlo Float) blk).run (Float.sqrt 3)
      (ofDense (T := Hlo Float) (s := [6, 4]) xs)
    let out ← runPrinted (prog.print (mutant := true))
    if relDiff out.toList (Dense.toList [6, 4] (Hlo.eval prog)) > tol then caught := caught + 1
  IO.println s!"
mutation (ReLU printed with minimum): {caught} of {mutSeeds} seeds caught"
  if caught == 0 then
    IO.eprintln "  FAILED: the checks did not notice a wrong printer"
    ok := false

  -- 4. Gradients as programs, against ProofFormer's tape.
  let gradSeeds := min seeds 200
  let mut worstGrad : Float := 0
  let mut worstGradAt := ""
  for s in [0:gradSeeds] do
    let (e, shape) ← Check.gradCase s
    if e > worstGrad then worstGradAt := shape
    worstGrad := max worstGrad e
  IO.println s!"\ngradients on XLA vs ProofFormer's tape, {gradSeeds} blocks (d, k ≤ 24, h, n ≤ 32)"
  IO.println s!"  output, loss and every parameter's gradient  {sci worstGrad}  (worst at {worstGradAt})"
  if worstGrad > gradTol then
    IO.eprintln "  FAILED"
    ok := false
  let mut gradCaught := 0
  for s in [0:mutSeeds] do
    let (e, _) ← Check.gradCase s (mutant := true)
    if e > gradTol then gradCaught := gradCaught + 1
  IO.println s!"  mutation (ReLU printed with minimum): {gradCaught} of {mutSeeds} seeds caught"
  if gradCaught == 0 then
    IO.eprintln "  FAILED: the gradient checks did not notice a wrong printer"
    ok := false

  -- 5. Training: every AdamW step one XLA program, against the tape.
  let steps := 400
  let (tapeLog, tapeW) := Check.trainTape steps 50 0.01
  let t0 ← IO.monoMsNow
  let (xlaLog, xlaW) ← Check.trainXla steps 50 0.01
  let t1 ← IO.monoMsNow
  IO.println s!"\ntraining a student on a teacher (proofformer-train's run: 16 sequences, d=4 k=3 h=8, AdamW lr 0.01), {steps} steps"
  IO.println "  step   tape loss      XLA loss"
  let mut worstLoss : Float := 0
  for ((st, a), (_, b)) in tapeLog.zip xlaLog do
    IO.println s!"  {st}   {sci a}   {sci b}"
    worstLoss := max worstLoss (Float.abs (a - b) / max 1e-300 (Float.abs a))
  let worstW := (Check.fields tapeW (·.data)).zip (Check.fields xlaW (·.data)) |>.foldl
    (fun m (a, b) => max m (Check.relDiff b a)) 0
  IO.println s!"  losses agree to {sci worstLoss} relative; final weights to {sci worstW}; XLA run {t1 - t0} ms"
  let first := (xlaLog.head?.map (·.2)).getD 0
  let last := (xlaLog.getLast?.map (·.2)).getD 0
  let tapeLast := (tapeLog.getLast?.map (·.2)).getD 0
  let trainOk := if f32 then Float.abs (last - tapeLast) ≤ 0.05 * tapeLast
    else worstLoss ≤ 1e-8 && worstW ≤ 1e-8
  if !trainOk || !(last < first / 10) then
    IO.eprintln "  FAILED"
    ok := false

  -- 3. Timing.
  let reps := 50
  let tFlat ← timeBlock Flat reps
  let tXla ← timeBlock Xla reps
  IO.println s!"\ntiming, {reps} blocks of d=32 k=16 h=64 n=64 (trace, print, run, read back)"
  IO.println s!"  Flat  {tFlat} ms"
  IO.println s!"  XLA   {tXla} ms"

  if let some d := dir then
    let g : Rng := ⟨1⟩
    let (blk, g) := g.block 4 3 5
    let (xs, _) := g.dense [6, 4]
    let prog := (BlockT.ofBlock (T := Hlo Float) blk).run (Float.sqrt 3)
      (ofDense (T := Hlo Float) (s := [6, 4]) xs)
    IO.FS.createDirAll d
    -- The program as the backend gets it: f32 on Metal.
    let p := if f32 then prog.print.toF32 else prog.print
    IO.FS.writeFile (System.FilePath.mk d / "block.mlir") p.text
    IO.println s!"\nwrote {d}/block.mlir"

  if ok then
    IO.println "\nall checks passed"
    return 0
  else
    return 1
