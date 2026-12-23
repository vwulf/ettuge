import Ele.Runtime
import Ele.Clock
import Ele.Random
import Ele.Log
import Ele.Abort
import Std.Time

/-!
# Real handlers for Clock, Random and Log, and lifting `IO`

The `Exec` handlers that perform `Clock`, `Random` and `Log` for real, and
`Sys`, the effect that runs an `IO` action and turns its exceptions into a
typed failure (ZIO's `attempt`).

## `Sys`: exceptions become typed errors, panics stay defects

An `IO` action can throw an `IO.Error` (a missing file, a failed FFI call).
`Sys.attempt f act` runs `act` and, if it throws, raises `f err` as an
`Abort ε` in the row, so the failure shows in the program's type and can be
retried, recovered or mapped like any other. A Lean panic is not an
exception: it stays a defect, outside the typed channel, as in ZIO.

`Sys α` is one effect per result type, because an operation's type must be in
`Type` and so cannot range over every `IO β`. A program usually needs only one
or two (`Sys String`, `Sys Unit`). For tests, `Sys.runWith` answers from a
list instead of running anything.
-/

namespace Ele

/-- Perform `Clock` for real: a monotonic clock in milliseconds, and real
sleeps, which end early if the fiber is interrupted. -/
def Clock.io : (o : Clock.Op) → IO (Clock.Ret o)
  | .now => IO.monoMsNow
  | .sleep ms => Interrupt.sleep ms

/-- Perform `Random` with Lean's global generator. Each draw is one atomic
step, which `IO.rand` is not: with it, two fibers could draw the same number. -/
def Random.io : (o : Random.Op) → IO (Random.Ret o)
  | .nat bound => if bound = 0 then pure 0 else IO.stdGenRef.modifyGet fun g => randNat g 0 (bound - 1)

/-- Perform `Log` for real: each entry at or above `minLevel` becomes one JSON
line on `out` (standard error by default), with `ts`, the wall-clock time in
milliseconds since the Unix epoch. -/
def Log.io (minLevel : Log.Level := .info) (out : Option IO.FS.Stream := none) :
    (o : Log.Op) → IO (Log.Ret o)
  | .write e => do
    if e.level.rank < minLevel.rank then return
    let ts := (← Std.Time.Timestamp.now).toMillisecondsSinceUnixEpoch.toInt
    let line := (e.toJson [("ts", Lean.toJson ts)]).compress ++ "\n"
    let out ← match out with | some s => pure s | none => IO.getStderr
    out.putStr line
    out.flush

inductive SysOp (α : Type) where
  | run : IO α → SysOp α

/-- Run `IO` actions that return `α`; an exception comes back as a value. -/
abbrev Sys (α : Type) : Sig := { Op := SysOp α, Ret := fun _ => Except IO.Error α }

namespace Sys
variable {es es' : List Sig} {α ε β : Type}

/-- Run `act`; an exception comes back as a value. -/
def try_ [Member (Sys α) es] (act : IO α) : Pending es (Except IO.Error α) :=
  send (Sys α) (.run act)

/-- Run `act`; an exception is raised as the typed error `f err`. -/
def attempt [Member (Sys α) es] [Member (Abort ε) es] (f : IO.Error → ε) (act : IO α) :
    Pending es α :=
  (try_ act).bind fun
    | .ok a => .pure a
    | .error err => Abort.fail (f err)

/-- Perform for real. -/
def io : (o : (Sys α).Op) → IO ((Sys α).Ret o)
  | .run act => act.toBaseIO

/-- Answer from `answers`, in order, without running anything: a pure
handler for tests. Past the end of the list, every action fails. -/
def runWith [Remove (Sys α) es es'] (answers : List (Except String α)) (x : Pending es β) :
    Pending es' β :=
  Pending.handleS (e := Sys α) (fun _ a => .pure a)
    (fun st o k => match o with
      | .run _ => match st with
        | a :: rest => k rest (a.mapError IO.userError)
        | [] => k [] (.error (IO.userError "Sys.runWith: no more answers")))
    answers x

end Sys
end Ele
