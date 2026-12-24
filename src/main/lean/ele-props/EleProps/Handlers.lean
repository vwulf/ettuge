import EleProps.Prog

/-!
# The real handlers, replayed

Random programs whose fibers share channels, a semaphore, a rate limiter, a
counter and a few files, on real threads and a real directory, with every wait
under a timeout. `Ele.Trace.linearize` has to find an order of what they did
that the model allows, and in the end the files on disk must be the model's.

`brokenHandlers` have a mistake each, of the kind this is meant to find.
-/

namespace EleProps
open Ele Plausible

/-- One thing a fiber does. Channels and paths are given by number. -/
inductive Act where
  | now | sleep (ms : Nat) | random (bound : Nat)
  | send (c v : Nat) | recv (c : Nat)
  | add (n : Nat) | get
  | permit (hold : Nat)
  | limited
  | read (p : Nat) | write (p v : Nat) | list (p : Nat) | stat (p : Nat) | remove (p : Nat) | mkdirs (p : Nat)
  deriving Repr, Inhabited

/-- Capacities of the channels (0: unbounded, else one more than it holds),
and what each fiber does, with its time limit. -/
structure Work where
  caps   : List Nat
  fibers : List (Nat × List Act)
  deriving Repr, Inhabited

abbrev HRow := [Async, Chan Nat, Chan Unit, Slots (Except String Unit), Var Nat, RateLimiter, Clock, Random, Files, Abort String]
abbrev HRest := [Chan Nat, Chan Unit, Slots (Except String Unit), Var Nat, RateLimiter, Clock, Random, Files]

def paths : Array String := #["d", "d/a", "a", "d/b", "e", "a/x", "d/../a", "", "../z", "e/a"]
def path (n : Nat) : String := paths[n % paths.size]!

/-- One level each: making several at once is several steps on a disk, and
others can see it half done. -/
def dir (n : Nat) : String := #["d", "e", "a", ""][n % 4]!

def Act.run (chans : List (ChanId Nat)) (sem : Semaphore) : Act → Pending HRow Unit
  | now => do let _ ← Clock.now
  | sleep ms => Clock.sleep ms
  | random b => do let _ ← Random.nat b
  | send c v => (chans[c % chans.length]?).forM (Chan.send · v)
  | recv c => (chans[c % chans.length]?).forM fun c => do
      let v ← Chan.recv c
      -- What was received decides what comes next.
      Var.update (σ := Nat) (· + v)
  | add n => do let _ ← Var.updateGet (σ := Nat) (· + n)
  | get => do let _ ← Var.get (σ := Nat)
  | permit ms => sem.withPermit (Clock.sleep ms)
  | limited => RateLimiter.limited (do let _ ← Clock.now)
  | read p => do let _ ← Files.tryRead (path p)
  | write p v => do let _ ← Files.tryWrite (path p) ("".pushn 'x' (v * 1000) ++ toString v)
  | list p => do let _ ← Files.tryList (path p)
  | stat p => do let _ ← Files.stat (path p)
  | remove p => do let _ ← Files.tryRemove (path p)
  | mkdirs p => do let _ ← Files.tryMkdirs (dir p)

def Work.main (w : Work) : Pending HRow Unit := do
  let chans ← w.caps.mapM fun n => if n = 0 then Chan.make (τ := Nat) else Chan.makeBounded (n - 1)
  let sem ← Semaphore.make 2
  for (limit, acts) in w.fibers do
    Async.fork do let _ ← Async.timeout String limit (acts.forM (·.run chans sem))
  Async.awaitAll
  -- What is left on the disk also has to be explained: where a write and a
  -- remove overlapped, their answers alone do not say which came last.
  for p in paths do let _ ← Files.tryRead p

def Work.gen (fibers acts : Nat) : IO Work := do
  let upTo (n : Nat) : IO Nat := IO.rand 0 n
  let act : IO Act := do
    match ← upTo 17 with
    | 0 => pure .now
    | 1 => return .sleep (← upTo 3)
    | 2 => return .random (← upTo 5)
    | 3 | 4 | 5 => return .send (← upTo 2) (← upTo 9)
    | 6 | 7 | 8 => return .recv (← upTo 2)
    | 9 => return .add (← upTo 9)
    | 10 => pure .get
    | 11 => return .permit (← upTo 2)
    | 12 => pure .limited
    | 13 => return .read (← upTo 9)
    | 14 => return .write (← upTo 9) (← upTo 9)
    | 15 => return .list (← upTo 9)
    | 16 => if (← upTo 1) = 0 then return .stat (← upTo 9) else return .remove (← upTo 9)
    | _ => return .mkdirs (← upTo 3)
  return { caps := ← (List.range (1 + (← upTo 2))).mapM fun _ => upTo 3,
           fibers := ← (List.range fibers).mapM fun _ => return (← upTo 12, ← (List.range acts).mapM fun _ => act) }

/-- What performs the effects under `root`. -/
abbrev Handlers := (root : System.FilePath) → IO (Exec HRest)

def gcra : Gcra := { interval := 2, tolerance := 2 }

/-- The handlers of `Ele`, except where one is given. -/
def handlers (clock : (o : Clock.Op) → IO (Clock.Ret o) := Clock.io)
    (files : System.FilePath → (o : Files.Op) → IO (Files.Ret o) := Files.io)
    (chan : IO.Ref (Array (Std.Channel Nat)) → (o : (Chan Nat).Op) → IO ((Chan Nat).Ret o) := Chan.io)
    (var : IO.Ref Nat → (o : (Var Nat).Op) → IO ((Var Nat).Ret o) := Var.io) : Handlers := fun root => do
  return .cons (chan (← IO.mkRef #[])) <| .cons (Chan.io (← IO.mkRef #[])) <| .cons (Var.io (← IO.mkRef [])) <|
    .cons (var (← IO.mkRef 0)) <| .cons (Var.io (← IO.mkRef gcra)) <| .cons clock <| .cons Random.io <|
    .cons (files root) .nil

def realHandlers : Handlers := handlers

def handlerRules : Trace.Rules HRest :=
  .cons [] Trace.chanRule <| .cons [] Trace.chanRule <| .cons [] Trace.varRule <| .cons 0 Trace.varRule <|
  .cons gcra Trace.varRule <| .cons {} Trace.clockRule <| .cons () Trace.randomRule <| .cons {} Trace.filesRule .nil

/-- Every file under `root`, by its path from there, with its text. -/
partial def filesUnder (root : System.FilePath) (pre : String := "") : IO (List (String × String)) := do
  let mut found := []
  for e in ← root.readDir do
    if ← e.path.isDir then found := found ++ (← filesUnder e.path (pre ++ e.fileName ++ "/"))
    else found := (pre ++ e.fileName, ← IO.FS.readFile e.path) :: found
  return found

def showFile : (o : Files.Op) → Files.Ret o → String
  | .read p, (x : Except FilesError String) => s!"read {p} → {reprStr (x.map (·.length))}"
  | .write p t, (x : Except FilesError Unit) => s!"write {p}, {t.length} characters → {reprStr x}"
  | .list p, (x : Except FilesError (List String)) => s!"list {p} → {reprStr x}"
  | .stat p, (x : Except FilesError (Option Files.Stat)) => s!"stat {p} → {reprStr x}"
  | .remove p, (x : Except FilesError Unit) => s!"remove {p} → {reprStr x}"
  | .mkdirs p, (x : Except FilesError Unit) => s!"mkdirs {p} → {reprStr x}"

def showEvent : Trace.Entry HRest → String
  | .did (.other i u x) =>
    let what : String := match u, x with
      | .inl (.send c v), _ => s!"send {c.id} {v}"
      | .inl (.recv c), (x : Nat) => s!"recv {c.id} → {x}"
      | .inl _, _ => "make a channel"
      | .inr (.inl (.send ..)), _ => "give back a permit"
      | .inr (.inl (.recv _)), _ => "take a permit"
      | .inr (.inr (.inr (.inl .get))), (x : Nat) => s!"counter is {x}"
      | .inr (.inr (.inr (.inl (.updateGet _)))), (x : Nat) => s!"counter becomes {x}"
      | .inr (.inr (.inr (.inr (.inr (.inl .now))))), (x : Nat) => s!"clock says {x}"
      | .inr (.inr (.inr (.inr (.inr (.inl (.sleep ms)))))), _ => s!"slept {ms}"
      | .inr (.inr (.inr (.inr (.inr (.inr (.inr (.inl o))))))), x => showFile o x
      | _, _ => "another effect"
    s!"{i}: {what}"
  | e => toString e

inductive Outcome where
  | good
  | unknown
  | bad (why : String)

/-- Run it for real, and look for an order that explains it. -/
def Work.check (w : Work) (h : Handlers) : IO Outcome := do
  let base ← IO.FS.createTempDir
  try
    let root := base / "root"
    IO.FS.createDir root
    let x := w.main |> Abort.run String
    let (_, log) ← Runtime.runTraced (← h root) x
    match Trace.linearize handlerRules x log with
    | .unknown => return .unknown
    | .refused n =>
      return .bad s!"no order explains entry {n + 1} of {log.length}:\n  {"\n  ".intercalate ((log.take (n + 1)).map showEvent)}"
    | .found tr =>
      let some s := Trace.replay handlerRules x tr | return .bad "what was found does not replay"
      if !s.complete then return .bad "the run stops before every fiber has ended"
      let (_, _, _, _, _, _, _, (memory : Files.Memory), _) := s.world
      let sorted (fs : List (String × String)) := fs.mergeSort fun a b => a.1 ≤ b.1
      if sorted (← filesUnder root) != sorted memory.files then return .bad "the disk does not hold the model's files"
      if (← base.readDir).size != 1 then return .bad "something was written beside the root"
      return .good
  finally IO.FS.removeDirAll base

/-! ## Broken on purpose -/

def brokenHandlers : List (String × Handlers) := [
  ("a counter that reads and then writes", handlers (var := fun ref => fun
    | .updateGet f => do let n ← ref.get; IO.sleep 1; ref.set (f n); pure (f n)
    | o => Var.io ref o)),
  ("a sleep that is 2 ms short", handlers (clock := fun
    | .sleep ms => Clock.io (.sleep (ms - 2))
    | .now => Clock.io .now)),
  ("a recv that takes a value and then looks whether it was stopped", handlers (chan := fun reg => fun
    | .recv c => do
      let some ch := (← reg.get)[c.id]? | throw (IO.userError "no channel")
      let mut got ← ch.tryRecv
      while got.isNone do
        if ← Interrupt.requested then throw Interrupt.stopped
        IO.sleep 1
        got ← ch.tryRecv
      IO.sleep 3
      if ← Interrupt.requested then throw Interrupt.stopped
      return got.getD 0
    | o => Chan.io reg o)),
  ("a write in two steps", handlers (files := fun root => fun
    | .write p t => do
      let r ← Files.io root (.write p "")
      IO.sleep 3
      if r matches .ok _ then Files.io root (.write p t) else pure r
    | o => Files.io root o)),
  ("a bounded channel that is not bounded", handlers (chan := fun reg => fun
    | .makeBounded _ => Chan.io reg .make
    | o => Chan.io reg o))]

end EleProps
