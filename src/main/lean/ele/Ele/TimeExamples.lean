import Ele.Chan
import Ele.Clock
import Ele.Random
import Ele.Log
import Ele.Retry
import Ele.Live
import Ele.Var
import Ele.Scope
import Ele.Emit
import Ele.Meter
import Ele.Collect

/-!
# Examples: time, randomness, logs, retries and typed `IO`

Everything here runs under the virtual clock and a seeded generator, so each
`#guard` is exact, down to the millisecond.
-/

namespace Ele.TimeExamples
open Ele

/-! ## Timeouts -/

/-- Two sleeps of 30 ms, then a result. -/
def twoNaps : Pending [Clock] Nat := do
  Clock.sleep 30; Clock.sleep 30; pure 7

-- With 100 ms the work finishes, at 60 ms.
#guard (Clock.timeout 100 twoNaps |> Clock.runTest 0 |> Pending.run) == (60, some 7)
-- With 50 ms it gives up exactly at the deadline, part way through the
-- second sleep.
#guard (Clock.timeout 50 twoNaps |> Clock.runTest 0 |> Pending.run) == (50, none)
-- A deadline that lands exactly at the end of the work still lets it
-- finish.
#guard (Clock.timeout 60 twoNaps |> Clock.runTest 0 |> Pending.run) == (60, some 7)

/-- Other effects keep working inside a timeout; after each one the deadline
is checked. Here the state counts steps. -/
def countedNaps : Pending [Clock, Var Nat] Nat := do
  for _ in [0:5] do
    Var.update (· + 1)
    Clock.sleep 20
  Var.get

#guard (Clock.timeout 1000 countedNaps |> Clock.runTest 0 |> Var.run 0 |> Pending.run)
  == (5, 100, some 5)
#guard (Clock.timeout 50 countedNaps |> Clock.runTest 0 |> Var.run 0 |> Pending.run)
  == (3, 50, none)

/-! ## Timeouts and scopes

A timeout abandons the rest of its block, so a release sequenced after the
work never runs. A release registered with a `Scope` does: the scope closes
after the timeout, and releases everything acquired, newest first. -/

abbrev Fin := [Clock, Emit String]

def twoResources : Pending [Clock, Scope Fin, Abort String, Emit String] (Option Unit) :=
  Clock.timeout 50 do
    let _ ← Scope.acquire (fs := Fin) (Emit.emit "open a") (fun _ => Emit.emit "close a")
    let _ ← Scope.acquire (fs := Fin) (Emit.emit "open b") (fun _ => Emit.emit "close b")
    Clock.sleep 100
    Emit.emit "never"

#guard match twoResources |> Scope.run String Fin |> Clock.runTest 0 |> Emit.run |> Pending.run with
  | (log, 50, .ok none) => log == ["open a", "open b", "close b", "close a"]
  | _ => false

/-! ## Rate limits and concurrency caps

Five fibers ask a limiter allowing 10 requests a second (bursts of 2) at time
0. Each logs when it starts: two at once, then one every 100 ms. -/

def burst : Pending [Async, Clock, RateLimiter, Emit Nat] Unit := do
  for _ in [0:5] do
    Async.fork (RateLimiter.limited do Emit.emit (← Clock.now))
  Async.awaitAll

#guard match burst |> Async.run 1000 |> Clock.runTest 0 |> Var.run (Gcra.perSecond 10 2)
    |> Emit.run |> Pending.run with
  | (starts, _, _, _) => starts == [0, 0, 100, 200, 300]

/-- Six fibers through a semaphore of 2: a shared counter of fibers inside
records the most at once. -/
def capped : Pending [Async, Chan Unit, Var (Nat × Nat)] Nat := do
  let sem ← Semaphore.make 2
  for _ in [0:6] do
    Async.fork <| sem.withPermit do
      Var.update (σ := Nat × Nat) fun (n, m) => (n + 1, max m (n + 1))
      Async.yield; Async.yield
      Var.update (σ := Nat × Nat) fun (n, m) => (n - 1, m)
  Async.awaitAll
  pure (← Var.get (σ := Nat × Nat)).2

#guard (capped |> Chan.run Unit 10000 |> Var.run (0, 0) |> Pending.run).2 == some 2

/-! ## Timing -/

#guard (Clock.timed twoNaps |> Clock.runTest 1000 |> Pending.run) == (1060, (60, 7))

/-! ## Randomness, reproducible by seed -/

def draws : Pending [Random] (List Nat) := (List.range 5).mapM fun _ => Random.nat 100

#guard (draws |> Random.runSeeded 42 |> Pending.run) == (draws |> Random.runSeeded 42 |> Pending.run)
#guard (draws |> Random.runSeeded 42 |> Pending.run) != (draws |> Random.runSeeded 43 |> Pending.run)
#guard (draws |> Random.runSeeded 42 |> Pending.run).all (· < 100)

/-! ## Retries

A flaky call that fails twice with a transient error, then succeeds. The
attempt number picks the outcome, so no state is needed. -/

inductive CallError where
  | busy
  | denied
  deriving Repr, BEq

def classify : CallError → Retry.Decision
  | .busy => .retry
  | .denied => .stop

def flaky (failures : Nat) (n : Nat) : Pending [Clock, Random, Log] (Except CallError String) :=
  if n < failures then .pure (.error .busy) else .pure (.ok s!"ok after {n} retries")

def logRetry (n : Nat) (e : CallError) (w : Nat) : Pending [Clock, Random, Log] Unit :=
  Log.warn "retry" [("n", Lean.toJson n), ("error", .str (reprStr e)), ("wait_ms", Lean.toJson w)]

def runRetry (s : Schedule) (failures : Nat) :=
  Retry.retry s classify (flaky failures) logRetry
    |> Clock.runTest 0 |> Random.runSeeded 7 |> Log.run |> Pending.run

-- Two failures, then success: waits of 100 and 200 ms.
#guard (runRetry (Schedule.exponential 100 5) 2).2 matches (300, .ok "ok after 2 retries")
#guard (runRetry (Schedule.exponential 100 5) 2).1.map (·.fields.lookup "wait_ms")
  == [some (Lean.toJson 100), some (Lean.toJson 200)]
-- More failures than the schedule allows: three retries, four attempts.
#guard (runRetry (Schedule.exponential 100 3) 10).2 matches (700, .error .busy)
#guard (runRetry (Schedule.exponential 100 3) 10).1.length == 3
-- A cap and a limit compose.
#guard (runRetry ((Schedule.exponential 100 10).capped 250 |>.upTo 4) 10).2 matches (800, .error .busy)
-- Jitter spreads each wait within ±20%, reproducibly for a seed.
#guard (runRetry ((Schedule.fixed 1000 3).jittered 20) 10).1.all fun e =>
  match e.fields.lookup "wait_ms" with
  | some j => match j.getNat? with | .ok w => 800 ≤ w && w ≤ 1200 | .error _ => false
  | none => false
-- A permanent failure is not retried.
#guard (Retry.retry (Schedule.fixed 100 5) classify
    (fun _ => (.pure (.error .denied) : Pending [Clock, Random, Log] (Except CallError Nat))) logRetry
  |> Clock.runTest 0 |> Random.runSeeded 7 |> Log.run |> Pending.run) matches ([], 0, .error .denied)
-- The server's own wait wins when it is longer.
#guard (Retry.retry (Schedule.fixed 100 1) (fun (_ : CallError) => .retryAfter 5000)
    (fun n => (.pure (if n = 0 then .error .busy else .ok n) : Pending [Clock, Random] (Except CallError Nat)))
  |> Clock.runTest 0 |> Random.runSeeded 7 |> Pending.run) matches (5000, .ok 1)

/-- `retryAbort` retries a computation that raises `Abort`. Here the attempt
reads a counter to fail twice. -/
def countdown : Pending [Var Nat, Abort CallError, Clock, Random] String := do
  let n ← Var.get
  Var.set (n + 1)
  if n < 2 then Abort.fail CallError.busy
  pure s!"attempt {n}"

#guard (Retry.retryAbort CallError (Schedule.fixed 10 5) classify countdown
  |> Var.run 0 |> Abort.run CallError |> Clock.runTest 0 |> Random.runSeeded 1 |> Pending.run)
  matches (20, .ok (3, "attempt 2"))

/-! ## Fallbacks, filters and folds -/

def primary : Pending [Abort String] Nat := Abort.fail "primary down"
def secondary : Pending [Abort String] Nat := pure 2

#guard (Abort.orElse String primary secondary |> Abort.run String |> Pending.run) matches .ok 2
#guard (Abort.filter (· > 5) (fun n => s!"{n} too small") secondary |> Abort.run String |> Pending.run)
  matches .error "2 too small"
#guard (Abort.fold (fun (e : String) => e.length) (· * 10) primary |> Pending.run) == 12
#guard (Abort.fromOption (es := [Abort String]) "missing" (none : Option Nat) |> Abort.run String |> Pending.run) matches .error "missing"

/-! ## Logs as JSON lines -/

#guard ({ level := .warn, message := "llm.retry", fields := [("wait_ms", Lean.toJson 500)] } : Log.Entry).toJson.compress
  == "{\"level\":\"warn\",\"msg\":\"llm.retry\",\"wait_ms\":500}"

/-! ## Typed `IO` failures

`Sys.attempt` turns an `IO` exception into a typed error; the test handler
answers from a list. -/

inductive FileError where
  | unreadable (message : String)
  deriving Repr

def readConfig {es : List Sig} [Member (Sys String) es] [Member (Abort FileError) es] :
    Pending es String :=
  Sys.attempt (fun e => FileError.unreadable (toString e)) (IO.FS.readFile "/no/such/file")

#guard (readConfig (es := [Sys String, Abort FileError]) |> Sys.runWith (α := String) [.ok "key = 1"] |> Abort.run FileError |> Pending.run) matches .ok "key = 1"
#guard (readConfig (es := [Sys String, Abort FileError]) |> Sys.runWith (α := String) [.error "gone"] |> Abort.run FileError |> Pending.run)
  matches .error (.unreadable "gone")

-- On the real runtime, the missing file's exception arrives as the typed
-- error, not as an `IO.Error` that ends the program.
def readMissing : IO Bool := do
  let r ← Runtime.run (Exec.cons Sys.io Exec.nil)
    (readConfig (es := [Async, Sys String, Abort FileError]) |> Abort.run FileError)
  pure (r matches some (.error (.unreadable _)))

/-- info: true -/
#guard_msgs in #eval readMissing

-- The real clock: a 20 ms sleep takes at least 20 ms.
def realSleep : IO Bool := do
  let r ← Runtime.run (Exec.cons Clock.io Exec.nil)
    (Clock.timed (es := [Async, Clock]) (Clock.sleep 20))
  pure <| match r with
    | some (ms, ()) => ms ≥ 20
    | none => false

/-- info: true -/
#guard_msgs in #eval realSleep

/-! ## Backpressure on real threads

The gate for bounded channels: one stream published through a `Hub` to two
consumers, one fast and one that takes `slowMs` per value. With a buffer of
one per consumer, the producer can't run ahead of the slow consumer: the ten
publishes take at least about eight of its naps, while both consumers still
see every value. -/

def hubPace (slowMs : Nat) : Pending [Async, Chan Nat, Clock] (Nat × Nat × Nat) := do
  let h ← Hub.make (τ := Nat) 1 2
  let done ← Chan.make (τ := Nat)
  Async.fork do
    let mut sum := 0
    for _ in List.range 10 do sum := sum + (← Chan.recv (h.subscriber 0))
    Chan.send done sum
  Async.fork do
    let mut sum := 0
    for _ in List.range 10 do
      sum := sum + (← Chan.recv (h.subscriber 1))
      Clock.sleep slowMs
    Chan.send done sum
  let (ms, ()) ← Clock.timed do
    for i in List.range 10 do h.publish (i + 1)
  let a ← Chan.recv done
  let b ← Chan.recv done
  pure (ms, a, b)

def runHubPace : IO Bool := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  let r ← Runtime.run (Exec.cons (Chan.io reg) (Exec.cons Clock.io Exec.nil)) (hubPace 20)
  pure <| match r with
    | some (ms, a, b) => ms ≥ 7 * 20 && a == 55 && b == 55
    | none => false

/-- info: true -/
#guard_msgs in #eval runHubPace

end Ele.TimeExamples
