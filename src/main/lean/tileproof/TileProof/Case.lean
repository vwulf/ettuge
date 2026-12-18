import TileProof.Block
import ProofFormer.TensorSuite

/-!
# Test cases

A `Case` is one run of a program of launches: the matrices before, the
launches, and for each output matrix the interpreter's result next to a
reference computed some other way. `Case.json` writes it for
`scripts/triton-check.py`, every float as its 64 bits so nothing is lost in
printing. `TileProof.Check` (the ProofFormer block) and `TileProof.Farm` (the
example kernels) build their cases with `Case.build`.

Core Lean only.
-/

namespace TileProof

open ProofFormer.TensorSuite

/-- A matrix from a function of the row and column. -/
def Mat.ofFn (rows cols : Nat) (f : Nat → Nat → Float) : Mat :=
  ⟨rows, cols, ⟨Array.ofFn (n := rows * cols) fun i => f (i.val / cols) (i.val % cols)⟩,
    by simp [FloatArray.size]⟩

/-- A random `rows × cols` matrix, entries in `[-1, 1)`. -/
def randMat (g : Rng) (rows cols : Nat) : Mat × Rng :=
  let (xs, g) := g.floats (rows * cols)
  let a := xs.toArray
  (Mat.ofFn rows cols fun i j => a[i * cols + j]!, g)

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
  /-- Which kernel or program this is a case of. -/
  suite : String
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

/-- Run `launches` from `mem` in the interpreter, and pair each output in `refs`
with the interpreter's result. -/
def Case.build (suite label : String) (mem : Mem) (launches : List Launch)
    (refs : List (String × FloatArray)) : Except String Case := do
  let after ← runProgram mem launches
  let stages ← refs.mapM fun (name, ref) => do
    let m ← lookup "matrix" after name
    return (name, m.data, ref)
  let calls ← launches.mapM fun l => do
    let (args, grid) ← l.resolve mem
    return (l.kernel.name, grid, args)
  return { suite, label, mem, launches, calls, stages }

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
  s!"\{\"suite\": {jsonStr c.suite}, \"label\": {jsonStr c.label},\n \"mats\": \{{",\n  ".intercalate mats}},\n" ++
  s!" \"launches\": [{",\n  ".intercalate launches}],\n \"stages\": \{{",\n  ".intercalate stages}}}"

/-- Every kernel the cases launch, once each. -/
def kernelsOf (cs : List Case) : List Kernel :=
  cs.foldl (init := []) fun acc c =>
    c.launches.foldl (init := acc) fun acc l =>
      if acc.any (·.name == l.kernel.name) then acc else acc ++ [l.kernel]

end TileProof
