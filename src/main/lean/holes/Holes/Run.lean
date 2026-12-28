import Holes.Basic
import Ele.Workers
import Ele.Sandbox
open Lean
open Ele.Workers (Ended inParallel)

/-!
# Workers

Each file is handled in its own process, so a proof that hangs, crashes or eats
memory costs one answer and not the run. The parent watches the clock: a worker
that overruns is killed, the answer it was on is marked, and a new worker takes
the rest.

A worker that judges answers runs text that a model wrote. The judge refuses
the syntax that runs programs, but that is a list, and lists have gaps. With a
`Box`, each such worker runs in a container (`Ele.Sandbox`) that has no network
and can write to nothing but its own `/tmp`.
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

/-- Where answers are judged, if not in a plain process: a container that sees
the packages and Lean itself, read only, and nothing else. -/
structure Box where
  host    : Ele.Sandbox.Host
  image   : String
  sysroot : String

def Box.make (root : System.FilePath) (image : String) : IO Box := do
  let sysroot ← IO.FS.realPath (← findSysroot)
  let app := (← IO.appPath).parent.getD "/"
  let see := [(← IO.FS.realPath root).toString, sysroot.toString, app.toString].eraseDups
  let host ← ({ images := [image], tools := see.map fun d => (d, d) } : Ele.Sandbox.Host).fromEnv
  let r ← host.call ["image", "inspect", image]
  if r.exitCode != 0 then throw <| IO.userError s!"no image to judge in: {r.stderr.trimAscii}"
  -- A box in which Lean does not start would fail every answer, and look like a bad model.
  let try_ : Ele.Sandbox.Job := {
    image, cmd := [(sysroot / "bin" / "lean").toString, "--stdin"], stdin := "import Lean\n"
    limits := { wallMs := 60000, memoryMb := 4096 } }
  match ← host.perform try_ with
  | .ok o => unless o.ok do throw <| IO.userError s!"Lean does not run in the container: {o.stdout}{o.stderr}"
  | .error e => throw <| IO.userError s!"judging in a container: {e}"
  return { host, image, sysroot := sysroot.toString }

/-- `runWorker`, in a container. -/
def Box.runWorker (b : Box) (args : Array String) (leanPath : String) (input : String) (limit : IO Nat)
    (line : String → IO Unit) : IO Ended := do
  let name ← Ele.Sandbox.freshName
  let job : Ele.Sandbox.Job := {
    image := b.image, cmd := (← IO.appPath).toString :: args.toList
    env := [("LEAN_PATH", leanPath), ("LEAN_SYSROOT", b.sysroot)]
    -- The worker keeps itself under 6 GB. Its time is the caller's to watch.
    limits := { memoryMb := 7168, cpuSeconds := none, processes := 256, cpus := 2 } }
  match ← b.host.prepare name job with
  | .error e => throw <| IO.userError s!"judging in a container: {e}"
  | .ok spec =>
    try Ele.Workers.run b.host.engine ("run" :: "--rm=true" :: spec.argv).toArray input limit line
          (onKill := discard <| b.host.call ["kill", name])
    finally b.host.remove name

/-- How long a worker may take to import and to get past the proofs before the
theorem it is asked about. -/
def setupMs : Nat := 300000

/-- Judges answers against their problems, in `procs` processes, or containers. -/
def judgeAll (root : System.FilePath) (problems : Array Problem) (answers : Array Answer) (wallMs procs chunk : Nat)
    (emit : Verdict → IO Unit) (box : Option Box := none) : IO Unit := do
  let root ← IO.FS.realPath root
  let runWorker := match box with | some b => b.runWorker | none => runWorker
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
            -- A worker speaks only for the answers it was given.
            | .ok v => match js[i.toNat?.getD js.size]? with
              | some (_, a) => emit { (v : Verdict) with id := a.id, by_ := a.by_ }
              | none => pure ()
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
