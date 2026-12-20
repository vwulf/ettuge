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

With `DIR`, writes `DIR/block.mlir`, the printed block at `d = 4, k = 3, h = 5,
n = 6`. -/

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

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 200
  let dir := args[1]?
  let tol : Float := 1e-12
  IO.println s!"PJRT C API {← apiVersion}, XLA CPU plugin {← pluginPath}"
  let mut ok := true

  -- 1. The backend suite.
  let r := checkMany Xla seeds
  IO.println s!"\nbackend suite on XLA, {seeds} seeds (d=4 k=3 h=5 n=6), tolerance {sci tol}"
  IO.println s!"  round trip     {sci r.roundTrip}"
  IO.println s!"  softmax rows   {sci r.softmaxSum}"
  IO.println s!"  vs Block.run   {sci r.vsReference}"
  IO.println s!"  equivariance   {sci r.equivariance}"
  if !r.ok tol then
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
    IO.FS.writeFile (System.FilePath.mk d / "block.mlir") prog.print.text
    IO.println s!"\nwrote {d}/block.mlir"

  if ok then
    IO.println "\nall checks passed"
    return 0
  else
    return 1
