import Std.Sync
import Std.Async
import Std.Data.HashMap

/-!
# Interrupt: cutting short an operation that blocks

On the real runtime a fiber runs on a thread of its own, and an operation
that blocks (a sleep, an HTTP request, a wait on a channel) holds that
thread. For `Async.interrupt` to stop the fiber now, and not when the
operation is done, the operation has to be told.

Each fiber has a *stop token* (`Std.CancellationToken`), and this module
keeps the token of every thread that runs a fiber, so the code that performs
an operation finds its fiber's token with `current`, with nothing passed to
it. `Runtime` cancels the tokens of a fiber and of all its descendants. It
also cancels their Lean tasks, for code that asks `IO.checkCanceled`, as the
libcurl binding does between waits.

What an operation should do:

| It blocks in | Use |
|---|---|
| a sleep | `Interrupt.sleep ms` |
| a `Task` | `Interrupt.wait t` |
| a `Std` selector (a channel) | `Interrupt.select sel stop` |
| a call that cannot be told | `Interrupt.blocking act` |
| something it can only ask about | `Interrupt.poll ms act`, or `IO.checkCanceled` in its loop |

Each throws `Interrupt.stopped` when the fiber is stopped; the runtime then
drops the fiber, so no program sees that exception. An operation that uses
none of these (an `IO` action under `Sys`, say) still finishes first.
-/

namespace Ele.Interrupt

open Std (CancellationToken)

/-- The stop token of each thread that is running a fiber. -/
initialize threads : IO.Ref (Std.HashMap UInt64 CancellationToken) ← IO.mkRef {}

/-- The stop token of the fiber this thread runs, if it runs one that can be
interrupted. -/
def current : BaseIO (Option CancellationToken) := return (← threads.get)[← IO.getTID]?

/-- Run `act` as the body of a fiber whose stop token is `stop`. -/
def running {α : Type} (stop : CancellationToken) (act : IO α) : IO α := do
  let tid ← IO.getTID
  let outer := (← threads.get)[tid]?
  threads.modify (·.insert tid stop)
  try act finally threads.modify fun m => match outer with
    | some t => m.insert tid t
    | none => m.erase tid

/-- What a blocked operation throws when its fiber is interrupted. -/
def stopped : IO.Error := .interrupted "" 4 "fiber interrupted"

/-- Ask `act` every `ms` milliseconds until it answers `true`. -/
partial def poll (ms : UInt32) (act : IO Bool) : IO Unit := do
  if ← act then return
  if let some stop ← current then
    if ← stop.isCancelled then throw stopped
  IO.sleep ms
  poll ms act

/-- The longest nap between two looks at the stop token. -/
def slice : Nat := 10

/-- Sleep `ms` milliseconds, or until interrupted. -/
partial def sleep (ms : Nat) : IO Unit := do
  match ← current with
  | none => IO.sleep ms.toUInt32
  | some stop =>
    let deadline := (← IO.monoMsNow) + ms
    let rec go : IO Unit := do
      if ← stop.isCancelled then throw stopped
      let now ← IO.monoMsNow
      if now < deadline then
        IO.sleep (min slice (deadline - now)).toUInt32
        go
    go

open Std.Async in
/-- Wait for `sel` or for `stop`, whichever is first. If `stop` wins, nothing
has been taken from `sel`. -/
def select {α : Type} (sel : Selector α) (stop : CancellationToken) : IO α := do
  let r ← (Selectable.one #[.case sel fun a => pure (some a),
                            .case stop.selector fun _ => pure none]).block
  match r with
  | some a => pure a
  | none => throw stopped

/-- Wait for a task, or until interrupted. The task itself runs on. -/
def wait {α : Type} (t : Task α) : IO α := do
  match ← current with
  | none => IO.wait t
  | some stop =>
    if ← IO.hasFinished t then return t.get
    let halt ← stop.wait
    match ← IO.waitAny [t.map (sync := true) some, Task.map (sync := true) (fun _ => none) halt] with
    | some a => pure a
    | none => throw stopped

/-- Whether this thread's fiber has been interrupted. -/
def requested : BaseIO Bool := do
  match ← current with
  | some stop => stop.isCancelled
  | none => pure false

/-- What an operation reports, if its fiber was `interrupted` or not: a failure
of a fiber that was interrupted is only the operation being cut short, and is
nothing to report. A result that is already there is. -/
def report {ε β : Type} (interrupted : Bool) : Except ε β → Option (Except ε β)
  | .ok b => some (.ok b)
  | .error e => if interrupted then none else some (.error e)

/-- **An interruption is never reported as a failure.** -/
theorem report_interrupted {ε β : Type} (r : Except ε β) (e : ε) : report true r ≠ some (.error e) := by
  cases r <;> simp [report]

/-- And nothing else is held back. -/
theorem report_ok {ε β : Type} (b : β) (i : Bool) : report (ε := ε) i (.ok b) = some (.ok b) := rfl
theorem report_running {ε β : Type} (r : Except ε β) : report false r = some r := by cases r <;> rfl

/-- Run an action that blocks and cannot be told to stop (a read from a pipe)
on a thread of its own, and wait for it or until interrupted. The caller has
to unblock an abandoned action, by killing the process it reads from, say. -/
def blocking {α : Type} (act : IO α) : IO α := do
  match ← current with
  | none => act
  | some _ => IO.ofExcept (← wait (← IO.asTask act .dedicated))

end Ele.Interrupt
