import EleProps.Props
import EleProps.Handlers
import EleProps.Web
import EleProps.Storage

/-!
# `ele-props`: check the properties

    lake exe ele-props [--runs N] [--seed S] [--real N] [--soak SECONDS]

Checks each property on `N` random inputs (500 by default), growing from
small to large, and prints the smallest counterexample found for one that
fails. `--seed` makes a run repeatable; without it the seed is random, and
printed. `--real` is how many random programs to run on the real runtime as
well (100 by default), and how many to run there once more and replay on the
model (`Ele.Trace`), and to run on the real handlers (`EleProps.Handlers`).

`--soak` repeats all of it with new seeds for that long, in one process, and
also fails if the process grows: more open files after a round than after
the first, or more threads (give or take a few of Lean's own), or memory past twice the first round's and 100 MB.
-/

namespace EleProps.Main
open EleProps Plausible Plausible.Decorations Ele

structure Args where
  runs : Nat := 500
  real : Nat := 100
  seed : Option Nat := none
  soak : Nat := 0

def parse : List String → Args → Option Args
  | [], a => some a
  | "--runs" :: n :: rest, a => do parse rest { a with runs := ← n.toNat? }
  | "--real" :: n :: rest, a => do parse rest { a with real := ← n.toNat? }
  | "--seed" :: n :: rest, a => do parse rest { a with seed := some (← n.toNat?) }
  | "--soak" :: n :: rest, a => do parse rest { a with soak := ← n.toNat? }
  | _, _ => none

/-- Check one property; `size` bounds the inputs. -/
def check (a : Args) (seed : Nat) (name : String) (p : Prop) (size : Nat := 30)
    (p' : Decorations.DecorationsOf p := by mk_decorations) [Testable p'] : IO Bool := do
  let t0 ← IO.monoMsNow
  let r ← Testable.checkIO p' { numInst := a.runs, maxSize := size, randomSeed := some seed, quiet := true }
  let ms := (← IO.monoMsNow) - t0
  match r with
  | .failure _ xs n =>
    IO.println s!"FAILED {name}{Testable.formatFailure "" xs n}"
    return false
  | _ => IO.println s!"ok     {name} ({a.runs} inputs, {ms} ms)"; return true

/-- Run random programs on the real runtime, and shrink one that fails. A
failure that depends on timing may not fail again; then the program is
printed as it is. -/
def checkReal (a : Args) (seed : Nat) : IO Bool := do
  let t0 ← IO.monoMsNow
  IO.setRandSeed seed
  for i in [0:a.real] do
    let p ← Gen.run (Arbitrary.arbitrary : Gen Prog) (20 + i % 40)
    unless ← sameAsModel p do
      let mut small := p
      let mut again := true
      while again do
        again := false
        for q in small.smaller do
          unless ← sameAsModel q do small := q; again := true; break
      IO.println s!"FAILED the runtime agrees with the model: {repr small}"
      return false
  IO.println s!"ok     the runtime agrees with the model ({a.real} programs, {(← IO.monoMsNow) - t0} ms)"
  return true

/-- Replay the traces of random programs' real runs. -/
def checkTraces (a : Args) (seed : Nat) : IO Bool := do
  let t0 ← IO.monoMsNow
  IO.setRandSeed (seed + 1)
  for i in [0:a.real] do
    let p ← Gen.run (Arbitrary.arbitrary : Gen Prog) (20 + i % 40)
    if let some w ← replays p then
      IO.println s!"FAILED real runs replay on the model: {repr p}\n{w}"
      return false
  IO.println s!"ok     real runs replay on the model, broken ones do not ({a.real} programs, {(← IO.monoMsNow) - t0} ms)"
  return true

/-- `check` on `n` random programs, which must all be explained. The first are
small. -/
def explained {β : Type} [Repr β] (name : String) (n : Nat) (gen : Nat → Nat → IO β) (check : β → IO Outcome) : IO Bool := do
  let t0 ← IO.monoMsNow
  let mut unknown := 0
  for i in [0:n] do
    let w ← gen (1 + i % 5) (1 + i % 8)
    match ← check w with
    | .good => pure ()
    | .unknown => unknown := unknown + 1
    | .bad why =>
      IO.println s!"FAILED {name}: {repr w}\n{why}"
      return false
  IO.println s!"ok     {name} ({n} programs, {unknown} undecided, {(← IO.monoMsNow) - t0} ms)"
  return true

/-- `check` with a broken handler, which must be refused before long. -/
def caught {β : Type} (name : String) (gen : Nat → Nat → IO β) (check : β → IO Outcome) : IO Bool := do
  let t0 ← IO.monoMsNow
  for i in [0:2000] do
    if let .bad _ ← check (← gen (1 + i % 5) (1 + i % 8)) then
      IO.println s!"ok     caught: {name} (after {i + 1} programs, {(← IO.monoMsNow) - t0} ms)"
      return true
  IO.println s!"FAILED not caught in 2000 programs: {name}"
  return false

/-- Real handlers against their rules; then broken ones, which must be caught.
`web` is the address of the server. -/
def checkHandlers (a : Args) (seed : Nat) (web : String) : IO Bool := do
  IO.setRandSeed (seed + 2)
  let results ← [
    explained "the real handlers answer as the model says" a.real Work.gen (·.check realHandlers),
    explained "the real Http handler answers as the server's model says" a.real Tour.gen (·.check web),
    explained "a real file answers as its model says" a.real FileWork.gen (·.check),
    explained "the cache holds what a plain list would" a.runs CacheWork.gen (·.check),
    explained "work done ahead gives the same answers, once each" a.real AheadWork.gen (·.check),
    explained "vectors searched on the disk give the answers of memory" a.real DiskWork.gen (·.check),
    explained "and so do they if rows are skipped" a.real DiskWork.gen (·.check skipSearch),
    explained "records on the disk are read as they were written" a.real RecordWork.gen (·.check),
    explained "a journal holds what was added before the program stopped" a.real JournalWork.gen (·.check),
    explained "words searched on the disk give the answers of memory" a.real WordWork.gen (·.check),
    explained "the dot product in C is the one that is proved about" a.runs DotWork.gen (·.check), longDots,
    explained "and so is the rough product" a.runs DotWork.gen (·.checkRough), longRough].mapM id
  let mut good := results.all id
  for (name, handlers) in brokenHandlers do
    good := (← caught name Work.gen (·.check handlers)) && good
  for (name, handler, transport) in brokenWeb do
    good := (← caught name Tour.gen (·.check web handler transport)) && good
  for (name, handler) in brokenFiles do
    good := (← caught name FileWork.gen (·.check handler)) && good
  for (name, search) in brokenDisk do
    good := (← caught name DiskWork.gen (·.check search)) && good
  for (name, get) in brokenRecords do
    good := (← caught name RecordWork.gen (·.check get)) && good
  for (name, open') in brokenJournals do
    good := (← caught name JournalWork.gen (·.check open')) && good
  for (name, search) in brokenWords do
    good := (← caught name WordWork.gen (·.check search)) && good
  for (name, dot) in brokenDots do
    good := (← caught name DotWork.gen (·.check dot)) && good
  for (name, dot) in brokenRough do
    good := (← caught name DotWork.gen (·.checkRough dot)) && good
  return good

/-- Check everything once. -/
def round (a : Args) (web : String) (seed : Nat) : IO Bool := do
  IO.println s!"seed {seed}"
  let results ← [
    check a seed "scheduler: finishes; finalizers run once, inside out; nothing after a timeout" (∀ p : Prog, scheduler p = true) 60,
    check a seed "timeouts end by their deadline" (∀ p : Prog, onTime p = true) 60,
    check a seed "a timeout lets through what fits" (∀ ms ds, sleepsUnderLimit ms ds = true),
    check a seed "collectAll: in order, as fast as the slowest, first failure" (∀ xs, collects xs = true),
    check a seed "channels deliver everything once, in order" (∀ cap slow ps, delivers cap slow ps = true) 12,
    check a seed "semaphores hold, and lose no permit to a timeout" (∀ k jobs, permits k jobs = true),
    check a seed "retry follows its schedule" (∀ f l b c, retries f l b c = true) 12,
    check a seed "rate limits hold in every window" (∀ r b ns, rateHolds r b ns = true),
    check a seed "lines do not depend on chunks" (∀ ns cuts, linesUncut ns cuts = true) 60,
    check a seed "events survive writing and reading" (∀ evs, sseRoundTrip evs = true),
    check a seed "normalized paths are stable and safe" (∀ ns, pathNormal ns = true),
    checkReal a seed,
    checkTraces a seed,
    checkHandlers a seed web].mapM id
  return results.all id

/-- What the process holds: open files, threads, and memory in MB (Linux). -/
def footprint : IO (Nat × Nat × Nat) := do
  let entries (d : System.FilePath) : IO Nat := do
    try return (← d.readDir).size catch _ => return 0
  let pages ← try
      let l ← IO.FS.readFile "/proc/self/statm"
      pure (((l.splitOn " ")[1]?.bind String.toNat?).getD 0)
    catch _ => pure 0
  return (← entries "/proc/self/fd", ← entries "/proc/self/task", pages * 4096 / 1000000)

/-- The footprint once `fine` holds, or as it is after ten seconds. The server
may still be closing connections when a round ends. A leak does not go away. -/
def settled (fine : Nat × Nat × Nat → Bool) : IO (Nat × Nat × Nat) := do
  for _ in [0:100] do
    let now ← footprint
    if fine now then return now
    IO.sleep 100
  footprint

partial def soak (a : Args) (web : String) (seed : Nat) : IO Bool := do
  let t0 ← IO.monoMsNow
  let rec go (n : Nat) (first : Option (Nat × Nat × Nat)) : IO Bool := do
    unless ← round a web (seed + n) do return false
    if first.isNone then IO.sleep 3000
    let fine := fun ((fds, threads, mb) : Nat × Nat × Nat) => match first with
      | none => true
      | some (fds0, threads0, mb0) => fds ≤ fds0 && threads ≤ threads0 + 8 && mb ≤ 2 * mb0 + 100
    let now@(fds, threads, mb) ← settled fine
    let (fds0, threads0, mb0) := first.getD now
    IO.println s!"round {n + 1}: {((← IO.monoMsNow) - t0) / 1000} s, {fds} open files, {threads} threads, {mb} MB"
    unless fine now do
      IO.println s!"FAILED the process grew: it had {fds0} open files, {threads0} threads and {mb0} MB after the first round"
      return false
    if (← IO.monoMsNow) - t0 ≥ a.soak * 1000 then return true
    go (n + 1) (some (first.getD now))
  go 0 none

def run (a : Args) : IO UInt32 := do
  let seed ← match a.seed with | some s => pure s | none => IO.rand 0 1000000000
  let web ← serve
  let good ← if a.soak > 0 then soak a web seed else round a web seed
  -- Not by returning, which would wait for the server.
  (← IO.getStdout).flush
  IO.Process.exit (if good then 0 else 1)

end EleProps.Main

def main (args : List String) : IO UInt32 := do
  match EleProps.Main.parse args {} with
  | some a => EleProps.Main.run a
  | none => IO.eprintln "usage: ele-props [--runs N] [--seed S] [--real N] [--soak SECONDS]"; return 2
