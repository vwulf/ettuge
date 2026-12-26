import Ele.Clock
import Ele.Collect
import Ele.Emit
import Ele.Meter

/-!
# Timeouts that interrupt

`Clock.timeout` watches one computation's operations and can only give up
between two of them. `Async.timeout ε ms x` is a race between two fibers: `x`
runs in one, and the other sleeps `ms` milliseconds and then interrupts it.
So on the real runtime `x` is stopped inside the operation it is blocked in:
a sleep, an HTTP request that never answers, a wait on a channel or for other
fibers. The fibers `x` started stop with it.

| | `Clock.timeout` | `Async.timeout` |
|---|---|---|
| needs | `Clock` | `Async`, and `Slots` for the result |
| stops a blocked operation | no, waits for it | yes |
| stops the fibers `x` started | no | yes |
| cleanup | a `Scope` around it | `Async.ensuring` inside it |

The timeout returns when `x` has really ended, finalizers included, so
nothing of `x` runs on behind the caller's back. The price is that an
operation that never looks at its stop token (see `Ele.Interrupt`) delays the
timeout until it is done.

`Ele.Deadline` proves that a timeout ends by its deadline, for every program whose
finalizers do not sleep.

`Clock.viaAsync` performs `Clock` on the scheduler's own clock, so a program
that sleeps, retries or measures time with `Clock` is tested under
`Async.timeout` in virtual time, with no handler for `Clock` further out.
-/

namespace Ele

namespace Async
variable {es es' : List Sig} {τ : Type}

/-- Take the result that fiber `body` left in its slot. It has none if it was
interrupted. -/
def timeoutResult (ε : Type) [Member (Abort ε) es] [Member (Slots (Except ε τ)) es] (body : Nat) : Pending es (Option τ) := do
  let slots ← Var.get (σ := List (Nat × Except ε τ))
  Var.update (σ := List (Nat × Except ε τ)) (·.filter fun p => p.1 != body)
  match slots.lookup body with
  | some r => some <$> Abort.get r
  | none => pure none

/-- Run `x` with a time limit of `ms` milliseconds: `some` result if it
finishes in time, `none` if it was interrupted. An `ε` failure of `x` within
the limit is raised in the caller. -/
def timeout (ε : Type) [Member Async es] [Remove (Abort ε) es es'] [Member (Slots (Except ε τ)) es]
    (ms : Nat) (x : Pending es τ) : Pending es (Option τ) := do
  let body ← forkWith fun me => do
    let r ← Abort.tryCatch (ε := ε) (x.bind fun v => .pure (Except.ok v)) (fun e => .pure (Except.error e))
    Var.update (σ := List (Nat × Except ε τ)) ((me, r) :: ·)
  let timer ← forkWith fun _ => do
    sleep ms
    -- Work that is done exactly at the deadline is in time: let it go first.
    yield
    interrupt [body]
  join [body]
  interrupt [timer]
  timeoutResult ε body

end Async

/-- Perform `Clock` with the scheduler: its clock is `Async.now`, and its
sleeps are `Async.sleep`s, so fibers sleep side by side. -/
def Clock.viaAsync {es es' : List Sig} {α : Type} [Remove Clock es es'] [Member Async es'] (x : Pending es α) :
    Pending es' α :=
  x.handle (e := Clock) .pure fun o k => match o, k with
    | .now, k => Async.now.bind k
    | .sleep ms, k => (Async.sleep ms).bind k

/-! ## Checks on the pure scheduler

Time is virtual here, so these are exact. The row has a log, to see what
a stopped computation did. -/

namespace Async.TimeoutExamples

abbrev Row := [Async, Slots (Except String Nat), Emit String, Abort String]

/-- Run a program over that row: the log, and the outcome. The slots must
come back empty. -/
def go {α : Type} (x : Pending Row α) : List String × Except String (Option α) :=
  let (log, r) := x |> Async.run 1000 |> Var.run ([] : List (Nat × Except String Nat)) |> Abort.run String |> Emit.run |> Pending.run
  (log, r.bind fun (slots, a) => if slots.isEmpty then .ok a else .error "a slot was left behind")

/-- Work for `d` milliseconds, then say so. The clock is the scheduler's. -/
def work (d : Nat) : Pending Row Nat := do
  sleep d
  Emit.emit s!"worked {d}"
  pure d

/-- What a timeout of 50 ms makes of `x`, and the time it took. -/
def limited (x : Pending Row Nat) : Pending Row (Option Nat × Nat) := do
  let t0 ← now
  let r ← timeout String 50 x
  pure (r, (← now) - t0)

/-- Work that is done in time gives its result, and the caller goes on at
once, not at the deadline. -/
theorem in_time : go (limited (work 20)) = (["worked 20"], .ok (some (some 20, 20))) := by rfl

/-- The deadline itself is in time. -/
theorem at_deadline : go (limited (work 50)) = (["worked 50"], .ok (some (some 50, 50))) := by rfl

/-- … however many steps it took to get there. -/
theorem at_deadline_in_steps :
    go (limited (do sleep 20; work 30)) = (["worked 30"], .ok (some (some 30, 50))) := by rfl

/-- Work that takes longer is stopped at the deadline: what came after the
sleep never happens, then or later. -/
theorem too_late : go (limited (work 1000000)) = ([], .ok (some (none, 50))) := by rfl

/-- A failure in time is raised in the caller. -/
theorem fails_in_time : go (limited (do sleep 20; Abort.fail "boom")) = ([], .error "boom") := by rfl

/-- One that would come too late is not. -/
theorem fails_too_late : go (limited (do sleep 80; Abort.fail "boom")) = ([], .ok (some (none, 50))) := by rfl

/-- The fibers the work started stop with it: here three sleepers, one of
which was already done. -/
def family : Pending Row Nat := do
  for d in [30, 60, 90] do fork do let _ ← work d
  awaitAll
  pure 0

#guard go (limited family) matches (["worked 30"], .ok (some (none, 50)))

/- An inner limit that is shorter wins; one that is longer never gets to. -/
#guard go (limited do pure (((← timeout String 10 (work 1000))).getD 7)) matches ([], .ok (some (some 7, 10)))
#guard go (limited do pure (((← timeout String 80 (work 1000))).getD 7)) matches ([], .ok (some (none, 50)))

/-- Cleanup with `ensuring` runs when the work is stopped, here with a sleep
of its own that the interruption does not cut short, so the timeout waits for
it. It runs once, also when the work is done in time or fails. -/
def cleanly (x : Pending Row Nat) : Pending Row Nat :=
  ensuringOn String (do sleep 5; Emit.emit "cleaned up") x

theorem cleaned_after_timeout :
    go (limited (cleanly (work 1000))) = (["cleaned up"], .ok (some (none, 55))) := by rfl
theorem cleaned_after_success :
    go (limited (cleanly (work 20))) = (["worked 20", "cleaned up"], .ok (some (some 20, 25))) := by rfl
theorem cleaned_after_failure :
    go (limited (cleanly (do sleep 20; Abort.fail "boom"))) = (["cleaned up"], .error "boom") := by rfl

/- Nested finalizers run newest first. -/
#guard go (limited (ensuring (Emit.emit "outer") (ensuring (Emit.emit "inner") (work 1000)))) matches
  (["inner", "outer"], .ok (some (none, 50)))

/-- Finalizers take turns, also when the limit comes while one is running:
here the inner one, from 20 ms to 60. The outer one waits for it, and the
timeout for both. -/
theorem cleaned_in_turn :
    go (limited (ensuring (Emit.emit "outer") (ensuring (do sleep 40; Emit.emit "inner") (work 20)))) =
      (["worked 20", "inner", "outer"], .ok (some (none, 60))) := by rfl

/-- … and across fibers: the inner timeout runs its work in a fiber of its
own, whose finalizer comes first too, and the outer timeout waits for it. -/
theorem cleaned_across_fibers :
    go (limited (ensuring (Emit.emit "outer") do
      let _ ← timeout String 80 (ensuring (do sleep 5; Emit.emit "inner") (work 1000))
      pure 0)) = (["inner", "outer"], .ok (some (none, 55))) := by rfl

/-- A second interruption does not touch a finalizer that has started, nor what
it started itself. -/
theorem interrupted_twice :
    go (limited do
      let i ← forkWith fun _ => ensuring (do fork (do sleep 5; Emit.emit "its child"); awaitAll; Emit.emit "finalizer") (sleep 100)
      sleep 1; interrupt [i]; sleep 1; interrupt [i]
      join [i]
      pure 0) = (["its child", "finalizer"], .ok (some (some 0, 6))) := by rfl

/-- An interruption during a sleep stops there: the block after it was not
entered, so its finalizer does not run. -/
theorem interrupted_asleep :
    go (limited do
      let i ← forkWith fun _ => do sleep 40; ensuring (Emit.emit "finalizer") (pure ())
      sleep 1; interrupt [i]; join [i]
      pure 0) = ([], .ok (some (some 0, 1))) := by rfl

/-- `Clock` programs run on the scheduler's clock through `viaAsync`: here a
sleep that is too long, stopped at the deadline. -/
def onClock : Pending (Clock :: Row) (Option Nat) :=
  timeout String 50 do
    let (ms, ()) ← Clock.timed (Clock.sleep 20)
    Emit.emit s!"slept {ms}"
    Clock.sleep 100
    pure ms

#guard go (Clock.viaAsync onClock) matches (["slept 20"], .ok (some none))

/-! A permit held by a call that is stopped is given back: with one permit
and four calls that never answer, each stopped after 50 ms, all get their
turn, and the permit is there at the end. -/

abbrev PermitRow := [Async, Chan Unit, Slots (Except String Unit), Emit String, Abort String]

def permits : Pending PermitRow Nat := do
  let sem ← Semaphore.make 1
  for i in [0:4] do
    fork do
      let _ ← sem.withPermit do
        Emit.emit s!"call {i}"
        timeout String 50 (sleep 1000000)
  awaitAll
  -- Now stopped from outside: while holding the permit, and while waiting.
  let holder ← forkWith fun _ => sem.withPermit (sleep 1000000)
  sleep 1
  let waiter ← forkWith fun _ => sem.withPermit (Emit.emit "never")
  sleep 1
  interrupt [holder, waiter]
  join [holder, waiter]
  sem.withPermit now

#guard match permits |> Chan.run Unit 10000 |> Var.run ([] : List (Nat × Except String Unit)) |> Abort.run String |> Emit.run |> Pending.run with
  | (log, .ok ([], some t)) => log == ["call 0", "call 1", "call 2", "call 3"] && t == 202
  | _ => false

end Async.TimeoutExamples

end Ele
