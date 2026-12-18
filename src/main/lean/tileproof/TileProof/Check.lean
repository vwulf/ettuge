import TileProof.Block
import TileProof.Triton
import ProofFormer.TensorSuite

/-!
# Checking the kernels

For a seed: random widths, a random ProofFormer block and input, the block's
launches run in the interpreter, and every stage compared with the `Flat`
reference. `Case.json` writes the same case for `scripts/triton-check.py`:
the matrices, the launches and, for each stage, the interpreter's result and the
reference, every float as its 64 bits so nothing is lost in printing.

Core Lean only.
-/

namespace TileProof.Check

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite TileProof

/-- A number in `[lo, hi]`. -/
def natIn (g : Rng) (lo hi : Nat) : Nat × Rng :=
  let (x, g) := g.next
  let u := (x + 1) / 2
  (min hi (lo + (u * (hi - lo + 1).toFloat).floor.toUInt64.toNat), g)

def maxAbsDiff (a b : FloatArray) : Float := Id.run do
  if a.size != b.size then return Float.inf
  let mut m : Float := 0
  for i in [0:a.size] do
    let e := Float.abs (a.get! i - b.get! i)
    m := if e.isNaN then Float.inf else max m e
  return m

/-- One case: widths, the program's matrices, launches, and per stage the
interpreter's result and the reference. -/
structure Case where
  label : String
  mem : Mem
  launches : List Launch
  /-- Each launch as Triton is called: kernel name, grid, arguments. -/
  calls : List (String × (Nat × Nat) × List PArg)
  stages : List (String × FloatArray × FloatArray)

/-- The worst difference from the reference over the stages. -/
def Case.worst (c : Case) : Float :=
  c.stages.foldl (fun m (_, i, r) => max m (maxAbsDiff i r)) 0

def Case.stageDiffs (c : Case) : List (String × Float) :=
  c.stages.map fun (n, i, r) => (n, maxAbsDiff i r)

/-- The case for widths `d k h` and `n` tokens, from a generator. -/
def caseOf (g : Rng) (d k h n : Nat) (label : String) : Except String Case := do
  let (blk, g) := g.block d k h
  let (xs, _) := g.dense [n, d]
  let t : BlockT Flat d k h := BlockT.ofBlock blk
  let x : Flat [n, d] := ofDense (s := [n, d]) xs
  let scale := Float.sqrt k.toFloat
  let mem ← blockMem t x
  let launches := blockProgram d k scale
  let after ← runProgram mem launches
  let stages ← (blockReference t scale x).mapM fun (name, ref) => do
    let m ← lookup "matrix" after name
    return (name, m.data, ref)
  let calls ← launches.mapM fun l => do
    let (args, grid) ← l.resolve mem
    return (l.kernel.name, grid, args)
  return { label := s!"{label}: d={d} k={k} h={h} n={n}", mem, launches, calls, stages }

/-- Seed `s`: random widths up to 40 (so blocks of 16 and loops of several
steps are both exercised), except seed 0, which is the block of ProofFormer's
own suite (`d = 4`, `k = 3`, `h = 5`, `n = 6`). -/
def caseForSeed (s : Nat) : Except String Case :=
  let g : Rng := ⟨s.toUInt64 * 2654435761 + 7⟩
  if s == 0 then caseOf g 4 3 5 6 s!"seed {s}" else
  let (d, g) := natIn g 1 40
  let (k, g) := natIn g 1 40
  let (h, g) := natIn g 1 48
  let (n, g) := natIn g 1 48
  caseOf g d k h n s!"seed {s}"

/-! ## Writing cases as JSON -/

def jsonStr (s : String) : String :=
  "\"" ++ ((s.replace "\\" "\\\\").replace "\"" "\\\"") ++ "\""

def bitsJson (a : FloatArray) : String :=
  "[" ++ ",".intercalate (a.toList.map fun x => toString x.toBits) ++ "]"

def Case.json (c : Case) : String :=
  let mats := c.mem.map fun (n, m) =>
    s!"{jsonStr n}: \{\"rows\": {m.rows}, \"cols\": {m.cols}, \"bits\": {bitsJson m.data}}"
  let arg : PArg → String
    | .mat n => s!"\{\"mat\": {jsonStr n}}"
    | .size n => s!"\{\"size\": {n}}"
    | .scalar x => s!"\{\"scalar\": {x.toBits}}"
  let launches := c.calls.map fun (name, g, args) =>
    s!"\{\"kernel\": {jsonStr name}, \"grid\": [{g.1}, {g.2}], " ++
    s!"\"args\": [{", ".intercalate (args.map arg)}]}"
  let stages := c.stages.map fun (n, i, r) =>
    s!"{jsonStr n}: \{\"interp\": {bitsJson i}, \"ref\": {bitsJson r}}"
  s!"\{\"label\": {jsonStr c.label},\n \"mats\": \{{",\n  ".intercalate mats}},\n" ++
  s!" \"launches\": [{",\n  ".intercalate launches}],\n \"stages\": \{{",\n  ".intercalate stages}}}"

/-- Every kernel the cases launch, once each. -/
def kernelsOf (cs : List Case) : List Kernel :=
  cs.foldl (init := []) fun acc c =>
    c.launches.foldl (init := acc) fun acc l =>
      if acc.any (·.name == l.kernel.name) then acc else acc ++ [l.kernel]

-- At build time: ProofFormer's own block through the kernels matches `Flat`.
#guard match caseForSeed 0 with
  | .ok c => c.worst ≤ 1e-14
  | .error _ => false

-- … and a case with several blocks and loop steps.
#guard match caseForSeed 3 with
  | .ok c => c.worst ≤ 1e-12
  | .error _ => false

-- The kernels print.
#guard match Triton.moduleOf [Kernels.linear 16 16 16, Kernels.attentionRes 16 16 16 16] with
  | .ok s => s.length > 0
  | .error _ => false

end TileProof.Check
