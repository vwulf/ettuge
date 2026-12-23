import Ele.Runtime
import Ele.Collect
import Ele.Chan
import Ele.Timeout
import Ele.Live
import Ele.TraceLaws

/-!
# Runtime examples

These run on real Lean tasks during the build, and `#guard_msgs` checks what
they print, so the runtime is tested by CI like the pure model.
-/

namespace Ele.RuntimeExamples
open Ele

/-! ## Shared state across real threads

A hundred fibers each add one to a shared counter. `Var.update` is a single
atomic operation, so no update is lost. -/

def manyIncrements (n : Nat) : Pending [Async, Var Nat] Nat := do
  for _ in List.range n do
    Async.fork (Var.update (· + 1))
  Async.awaitAll
  Var.get

def runIncrements (n : Nat) : IO (Option Nat) := do
  let counter ← IO.mkRef 0
  Runtime.run (Exec.cons (Var.io counter) Exec.nil) (manyIncrements n)

/-- info: some 100 -/
#guard_msgs in #eval runIncrements 100

/-! A `get` followed by a `set` is not atomic: with real threads, fibers
interleave between the two and updates are lost (a local run of 1000 such
fibers counted 236). That is why `update` is its own operation. It is not
checked here, since the count it gives varies from run to run. -/

/-! ## Collecting results on real threads

The same `collectAll` as in the pure examples. Typed errors are handled with
`Abort.run` before running, so they come back as a value. -/

def chunk (bad i : Nat) : Pending [Async, Slots (Except String Nat), Abort String] Nat := do
  Async.yield
  if i == bad then Abort.fail s!"chunk {i} failed"
  pure (i * 10)

def runChunks (bad : Nat) : IO (Option (Except String (List Nat))) := do
  let slots ← IO.mkRef ([] : List (Nat × Except String Nat))
  Runtime.run (Exec.cons (Var.io slots) Exec.nil)
    (Async.collectAll String ((List.range 3).map fun i => chunk bad (i + 1)) |> Abort.run String)

/-- info: some (Except.ok [10, 20, 30]) -/
#guard_msgs in #eval runChunks 0

/-- info: some (Except.error "chunk 2 failed") -/
#guard_msgs in #eval runChunks 2

/-! ## Channels on real threads

The same kind of programs as in the pure examples, with `Chan.io` performing
channels on `Std.Channel`: a `recv` blocks its fiber's task until a value
arrives. -/

/-- A server fiber doubles each request; main sends `n` requests and adds up
the replies. -/
def pingPong (n : Nat) : Pending [Async, Chan Nat] Nat := do
  let ping ← Chan.make
  let pong ← Chan.make
  Async.fork do
    for _ in List.range n do
      let v ← Chan.recv ping
      Chan.send pong (v * 2)
  let mut total := 0
  for i in List.range n do
    Chan.send ping (i + 1)
    total := total + (← Chan.recv pong)
  pure total

/-- `producers` fibers each send `each` ones; main receives them all. -/
def fanIn (producers each : Nat) : Pending [Async, Chan Nat] Nat := do
  let c ← Chan.make
  for _ in List.range producers do
    Async.fork do
      for _ in List.range each do Chan.send c 1
  let mut total := 0
  for _ in List.range (producers * each) do
    total := total + (← Chan.recv c)
  pure total

def runChan (x : Pending [Async, Chan Nat] Nat) : IO (Option Nat) := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  Runtime.run (Exec.cons (Chan.io reg) Exec.nil) x

-- 2 × (1 + 2 + … + 100) = 10100
/-- info: some 10100 -/
#guard_msgs in #eval runChan (pingPong 100)

/-- info: some 1000 -/
#guard_msgs in #eval runChan (fanIn 10 100)

/-! ## Nesting and interruption on real threads -/

def nestedSums : Pending [Async, Slots (Except String Nat), Abort String] (List Nat) :=
  Async.collectAll String ((List.range 4).map fun i =>
    (Async.collectAll String ((List.range 4).map fun j => do Async.sleep 5; pure (i * 10 + j))).bind
      fun l => pure (l.foldl (· + ·) 0))

def runNested : IO (Option (Except String (List Nat))) := do
  let slots ← IO.mkRef ([] : List (Nat × Except String Nat))
  Runtime.run (Exec.cons (Var.io slots) Exec.nil) (nestedSums |> Abort.run String)

/-- info: some (Except.ok [6, 46, 86, 126]) -/
#guard_msgs in #eval runNested

/-- A fiber counting forever (in 1 ms sleeps) is interrupted: after `join`
returns, the count no longer moves. -/
def stopCounter : Pending [Async, Var Nat] Bool := do
  let id ← Async.forkWith fun _ => do
    for _ in [0:100000] do
      Async.sleep 1
      Var.update (· + 1)
  Async.sleep 30
  Async.interrupt [id]
  Async.join [id]
  let n ← Var.get
  Async.sleep 30
  let m ← Var.get
  pure (n > 0 && n == m)

def runStop : IO (Option Bool) := do
  let counter ← IO.mkRef 0
  Runtime.run (Exec.cons (Var.io counter) Exec.nil) stopCounter

/-- info: some true -/
#guard_msgs in #eval runStop

/-! ## Timeouts that interrupt

Work that blocks for ten seconds, under a timeout of 50 ms. Each kind of
blocking must end at the deadline (give or take a loaded machine), with the
cleanup done once. -/

abbrev BlockRow := [Async, Clock, Chan Nat, Slots (Except String Unit), Var (List String), Abort String]

inductive Block where
  | sleep | clock | recv | send | join | children | nested
  deriving Repr

def Block.all : List Block := [.sleep, .clock, .recv, .send, .join, .children, .nested]

def Block.work (sleeper : Nat) : Block → Pending BlockRow Unit
  | .sleep => Async.sleep 10000
  | .clock => Clock.sleep 10000
  | .recv => do let _ ← Chan.recv (← Chan.make (τ := Nat))
  | .send => do let c ← Chan.makeBounded 1; Chan.send c 1; Chan.send c 2
  | .join => Async.join [sleeper]
  | .children => do
    for _ in [0:5] do Async.fork (Async.sleep 10000)
    Async.awaitAll
  | .nested => do let _ ← Async.timeout String 9000 (Async.sleep 10000)

def note (s : String) : Pending BlockRow Unit := Var.update (σ := List String) (· ++ [s])

/-- The kinds of blocking that were not cut off in time, or whose cleanup did
not run exactly once. -/
def blockedTooLong : Pending BlockRow (List Block) := do
  let sleeper ← Async.forkWith fun _ => Async.sleep 10000
  let mut bad := []
  for b in Block.all do
    let (ms, r) ← Clock.timed <| Async.timeout String 50 <|
      Async.ensuring (note s!"cleaned {repr b}") do b.work sleeper; note "went on"
    let log ← Var.get (σ := List String)
    Var.set (σ := List String) []
    if r.isSome || ms < 50 || ms > 2000 || log != [s!"cleaned {repr b}"] then bad := bad ++ [b]
  Async.interrupt [sleeper]
  pure bad

def runBlocked : IO String := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  let slots ← IO.mkRef ([] : List (Nat × Except String Unit))
  let log ← IO.mkRef ([] : List String)
  let r ← Runtime.run (Exec.cons Clock.io (Exec.cons (Chan.io reg) (Exec.cons (Var.io slots)
    (Exec.cons (Var.io log) Exec.nil)))) (blockedTooLong |> Abort.run String)
  pure (reprStr r)

/-- info: "some (Except.ok [])" -/
#guard_msgs in #eval runBlocked

/-! ## Finalizers take turns

The limit comes while the inner finalizer runs. The outer one waits for it, and
the timeout for both. -/

def inTurn : Pending BlockRow (List String) := do
  let r ← Async.timeout String 40 <| Async.ensuring (note "outer") <|
    Async.ensuring (do Async.sleep 80; note "inner") (note "work")
  note (if r.isSome then "in time" else "late")
  Var.get

def runInTurn : IO (Option (Except String (List String))) := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  let slots ← IO.mkRef ([] : List (Nat × Except String Unit))
  let log ← IO.mkRef ([] : List String)
  Runtime.run (Exec.cons Clock.io (Exec.cons (Chan.io reg) (Exec.cons (Var.io slots)
    (Exec.cons (Var.io log) Exec.nil)))) (inTurn |> Abort.run String)

/-- info: some (Except.ok ["work", "inner", "outer", "late"]) -/
#guard_msgs in #eval runInTurn

/-! ## A run replayed

The same kind of program with its trace written down. Fibers count on a shared
counter, one is interrupted, and one joins a fiber whose id it was told by that
fiber itself. The model must allow the trace, to the end. -/

abbrev TraceRow := [Async, Var Nat]

def busy : Pending TraceRow Nat := do
  for _ in [0:5] do Async.fork (Var.update (· + 10))
  let spin ← Async.forkWith fun _ => do for _ in [0:100000] do Async.sleep 1
  Async.fork do
    for _ in [0:1000] do
      let n ← Var.get
      if n % 10 != 0 then do Async.join [n % 10]; Async.interrupt [spin]; Async.done
      Async.sleep 1
    Async.interrupt [spin]
  -- Its id is a single digit: the ones place of the counter.
  let _ ← Async.forkWith fun me => do Var.update (· + me); Async.sleep 3
  Async.awaitAll
  Var.get

def traceRules : Trace.Rules [Var Nat] := .cons 0 Trace.varRule .nil

def replayBusy : IO (Option Nat × Bool) := do
  let (r, log) ← Runtime.runTraced (Exec.cons (Var.io (← IO.mkRef 0)) Exec.nil) busy
  pure (r, match (Trace.linearize traceRules busy log).trace.bind (Trace.replay traceRules busy) with
    | some s => s.complete && s.result == r && s.world.1 == r.getD 0
    | none => false)

/-- info: (some 58, true) -/
#guard_msgs in #eval replayBusy

/-! ## No value lost, no permit lost

Receivers that keep giving up after a millisecond or two, while a producer
sends: every value must reach some receiver, though many waits are cut off
just as a value arrives. Then the same with a semaphore: after many holders
and waiters are stopped, every permit is back. -/

abbrev LossRow := [Async, Chan Nat, Slots (Except String Unit), Var (List Nat), Abort String]

def impatient (n : Nat) : Pending LossRow (List Nat) := do
  let c ← Chan.make (τ := Nat)
  let producer ← Async.forkWith fun _ => do
    for i in [0:n] do
      Async.sleep 1
      Chan.send c i
  for i in [0:4 * n] do
    let _ ← Async.timeout String (1 + i % 2) do
      (Chan.recv c).bind fun v => Async.ensuring (Var.update (σ := List Nat) (v :: ·)) (Async.sleep 1)
  Async.join [producer]
  -- What is still on the channel.
  Chan.send c n
  drain c (n + 1)
  Var.get
where
  drain (c : ChanId Nat) : Nat → Pending LossRow Unit
    | 0 => pure ()
    | k + 1 => do
      let v ← Chan.recv c
      if v < n then do Var.update (σ := List Nat) (v :: ·); drain c k

def runImpatient (n : Nat) : IO Bool := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  let slots ← IO.mkRef ([] : List (Nat × Except String Unit))
  let got ← IO.mkRef ([] : List Nat)
  let r ← Runtime.run (Exec.cons (Chan.io reg) (Exec.cons (Var.io slots) (Exec.cons (Var.io got) Exec.nil)))
    (impatient n |> Abort.run String)
  pure (match r with | some (.ok vs) => vs.mergeSort == List.range n | _ => false)

/-- info: true -/
#guard_msgs in #eval runImpatient 100

abbrev PermitRow := [Async, Chan Unit, Slots (Except String Unit), Abort String]

/-- Ten fibers at a time want one of two permits and are stopped after 0 to 3
ms, holding one or waiting. If a permit were lost, the last two holders,
who need both at once, would wait forever. -/
def stoppedHolders : Pending PermitRow Bool := do
  let sem ← Semaphore.make 2
  for _ in [0:20] do
    for i in [0:10] do
      Async.fork do
        let _ ← Async.timeout String (i % 4) (sem.withPermit (Async.sleep 2))
    Async.awaitAll
  let r ← Async.timeout String 5000 (sem.withPermit (sem.withPermit (pure ())))
  pure r.isSome

def runStoppedHolders : IO (Option (Except String Bool)) := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Unit))
  let slots ← IO.mkRef ([] : List (Nat × Except String Unit))
  Runtime.run (Exec.cons (Chan.io reg) (Exec.cons (Var.io slots) Exec.nil)) (stoppedHolders |> Abort.run String)

/-- info: some (Except.ok true) -/
#guard_msgs in #eval runStoppedHolders

end Ele.RuntimeExamples
