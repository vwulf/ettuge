import Holes.Basic
import Ele.Workers
open Lean
open Ele.Workers (Ended inParallel)

/-!
# Workers

Each file is handled in its own process, so a proof that hangs, crashes or eats
memory costs one answer and not the run. The parent watches the clock: a worker
that overruns is killed, the answer it was on is marked, and a new worker takes
the rest.
-/

namespace Holes

/-- Packages that build without Mathlib, and their libraries. -/
def packages : List (String × List String) :=
  [("ele", ["Ele", "EleAi", "EleRlm", "EleTts", "EleMedia"]), ("lmproof", ["LMProof"]),
   ("lmproof-kv", ["LMProofKv"]), ("tileproof", ["TileProof"]), ("pingala", ["Pingala"]),
   ("no-magic", ["NoMagic", "NoMagicCompile"]), ("panini", ["Panini"])]

/-- The search path Lake gives a package's files. -/
def leanPath (root : System.FilePath) (pkg : String) : IO String := do
  let out ← IO.Process.output { cmd := "lake", args := #["env", "printenv", "LEAN_PATH"], cwd := root / pkg }
  if out.exitCode != 0 then throw <| IO.userError s!"lake env in {pkg}: {out.stderr}"
  return out.stdout.trimAscii.toString

/-- The Lean files of a library that mention a theorem, as (file, module). -/
def libFiles (root : System.FilePath) (pkg lib : String) : IO (Array (String × Name)) := do
  let base := root / pkg
  let mut paths := #[]
  if ← (base / lib).isDir then paths ← System.FilePath.walkDir (base / lib)
  paths := paths.push (base / s!"{lib}.lean")
  let mut out := #[]
  for p in paths do
    unless p.extension == some "lean" && (← p.pathExists) do continue
    let src ← IO.FS.readFile p
    unless (src.splitOn "theorem ").length > 1 do continue
    let parts := p.components.drop base.components.length
    let file := "/".intercalate parts
    let module := ((file.dropEnd 5).toString.splitOn "/").foldl Name.str Name.anonymous
    out := out.push (file, module)
  return out.qsort (fun a b => a.1 < b.1)

/-- Starts this program again as a worker, with a package's search path. -/
def runWorker (args : Array String) (leanPath : String) (input : String) (limit : IO Nat)
    (line : String → IO Unit) : IO Ended := do
  Ele.Workers.run (← IO.appPath).toString args input limit line (env := #[("LEAN_PATH", some leanPath)])

/-- How long a worker may take to import and to get past the proofs before the
theorem it is asked about. -/
def setupMs : Nat := 300000

/-- Judges answers against their problems, in `procs` processes. -/
def judgeAll (root : System.FilePath) (problems : Array Problem) (answers : Array Answer) (wallMs procs chunk : Nat)
    (emit : Verdict → IO Unit) : IO Unit := do
  let byId : Std.HashMap String Problem := problems.foldl (fun m p => m.insert p.id p) {}
  let mut files : Std.HashMap (String × String) (Array (Problem × Answer)) := {}
  for a in answers do
    match byId[a.id]? with
    | some p => files := files.alter (p.pkg, p.file) fun v => some ((v.getD #[]).push (p, a))
    | none => emit { id := a.id, by_ := a.by_, ok := false, why := "no such problem" }
  let mut paths : Std.HashMap String String := {}
  for ((pkg, _), _) in files.toList do
    unless paths.contains pkg do paths := paths.insert pkg (← leanPath root pkg)
  -- Batches of one file, each in the order of the file.
  let mut batches := #[]
  for ((pkg, file), js) in files.toList do
    let js := js.mergeSort (fun a b => a.1.cmdStart ≤ b.1.cmdStart)
    for i in [0:(js.size + chunk - 1) / chunk] do
      batches := batches.push (pkg, file, js.extract (i * chunk) ((i + 1) * chunk))
  let largestFirst := batches.qsort (fun a b => a.2.2.size > b.2.2.size)
  inParallel procs largestFirst fun (pkg, file, js) => do
    let left ← IO.mkRef (js.mapIdx fun i j => (i, j))
    let some p0 := js[0]? | return
    -- Each round ends the batch or takes at least one answer off it.
    for _ in [0:js.size + 1] do
      if (← left.get).isEmpty then break
      let current ← IO.mkRef (none : Option Nat)
      let input := "".intercalate ((← left.get).toList.map fun (i, p, a) =>
        (toJson (i, p, a)).compress ++ "\n") ++ "\n"
      let ended ← runWorker #["judge-file", (root / pkg / file).toString, p0.1.module, toString wallMs]
        (paths.getD pkg "") input
        (do return if (← current.get).isSome then 2 * wallMs + 2000 else setupMs) fun l => do
          match l.splitOn "\t" with
          | ["start", i] => current.set i.toNat?
          | ["done", i, v] =>
            current.set none
            left.modify (·.filter (some ·.1 != i.toNat?))
            match Json.parse v >>= fromJson? with
            | .ok v => emit v
            | .error e => throw <| IO.userError s!"bad verdict: {e}"
          | _ => IO.eprintln l
      let why := match ended with
        | .killed => "too slow"
        | .crashed c => s!"crashed Lean ({c})"
        | .done => "no verdict"
      if (← left.get).isEmpty then break
      -- The answer it was on; if it was on none, nothing more can be done here.
      let now ← left.get
      let on ← current.get
      let (hit, rest) := now.partition fun (i, _) => on.all (· == i)
      for (_, _, a) in hit do emit { id := a.id, by_ := a.by_, ok := false, why, ms := wallMs }
      left.set rest

end Holes
