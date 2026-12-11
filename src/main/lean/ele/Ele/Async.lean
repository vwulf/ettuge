import Ele.Row

/-!
# Async: fibers, on a pure round-robin scheduler

Kyo's `Async` and fibers. This is the first, *pure* step: a deterministic
round-robin scheduler written as a handler, so interleavings can be checked
with `#guard` and simple properties proved. A runner on Lean's real tasks
(`Std.Async`) comes later.

## `fork` returns twice

An operation cannot carry a computation in its own row (the same
self-reference that shaped `Scope`). So `fork` works like Unix `fork()`: it
returns `true` in the new fiber and `false` in the parent. The scheduler
resumes the same continuation with both values, which a continuation, being
an ordinary function, allows. The child's body lives in the continuation, and
`Async.fork child` packages the pattern: in the child branch, run `child`,
then end the fiber with `done`.

## Fuel

A scheduler switches between fibers, so it does not recurse on a part of one
computation, and Lean cannot see that it terminates. Instead of `partial`,
`Async.run` takes fuel: each scheduling step costs one unit, and running out
returns `none`. The model stays total; a real runtime will not need fuel.

## Semantics

- Fibers run in a queue. The front fiber runs until it yields, waits or ends.
- `fork` puts the child at the back; the parent carries on.
- `yield` moves the current fiber to the back.
- `awaitAll` waits until every other fiber has ended.
- When the main fiber finishes, the run ends with its result (other fibers
  are dropped, as when a program's main thread exits).
- Other effects pass through to handlers further out, so output, state and
  failures of all fibers interleave as scheduled. A failure in any fiber that
  is not handled inside it fails the whole run.
-/

namespace Ele

inductive AsyncOp where
  | fork
  | yield
  | done
  | awaitAll

abbrev Async : Sig :=
  { Op := AsyncOp,
    Ret := fun | .fork => Bool | .yield => Unit | .done => Empty | .awaitAll => Unit }

namespace Async
variable {es es' : List Sig} {α β : Type}

/-- Move the current fiber to the back of the queue. -/
def yield [Member Async es] : Pending es Unit := send Async .yield

/-- End the current fiber. -/
def done [Member Async es] : Pending es α :=
  (send Async .done).bind fun x => Empty.elim x

/-- Wait until every other fiber has ended. -/
def awaitAll [Member Async es] : Pending es Unit := send Async .awaitAll

/-- Start `child` in a new fiber; the current fiber carries on. -/
def fork [Member Async es] (child : Pending es Unit) : Pending es Unit :=
  (send Async .fork).bind fun isChild =>
    if isChild then child.bind fun _ => done else .pure ()

/-- One scheduling step per unit of fuel. The queue holds each fiber with a
flag marking the main one. -/
def step [r : Remove Async es es'] : Nat → List (Bool × Pending es α) → Pending es' (Option α)
  | 0, _ => .pure none
  | _ + 1, [] => .pure none
  | n + 1, (isMain, .pure a) :: rest => if isMain then .pure (some a) else step n rest
  | n + 1, (isMain, .suspend u k) :: rest =>
    match r.view u with
    | .hit o h =>
      match o, h with
      | .fork, h     => step n ((isMain, k (cast h.symm false)) :: rest ++ [(false, k (cast h.symm true))])
      | .yield, h    => step n (rest ++ [(isMain, k (cast h.symm ()))])
      | .done, _     => step n rest
      | .awaitAll, h =>
        if rest.isEmpty then step n [(isMain, k (cast h.symm ()))]
        else step n (rest ++ [(isMain, .suspend u k)])
    | .miss u' h => .suspend u' fun x => step n ((isMain, k (cast h.symm x)) :: rest)

/-- Run `x` as the main fiber with at most `fuel` scheduling steps. -/
def run [Remove Async es es'] (fuel : Nat) (x : Pending es α) : Pending es' (Option α) :=
  step fuel [(true, x)]

/-! ## Laws -/

/-- Out of fuel, the run stops without a result. -/
theorem run_zero [Remove Async es es'] (x : Pending es α) : run 0 x = .pure none := rfl

/-- A main fiber that has finished gives its result. -/
theorem run_pure [Remove Async es es'] (n : Nat) (a : α) :
    run (n + 1) (.pure a : Pending es α) = .pure (some a) := rfl

/-- With no other fiber, `yield` only costs a step. -/
theorem run_yield_bind [r : Remove Async es es'] (n : Nat) (k : Unit → Pending es α) :
    run (n + 1) ((yield (es := es)).bind k) = run n (k ()) := by
  simp [run, yield, send, Pending.bind, step, Member.inj, r.view_inj]

/-- With no other fiber, `awaitAll` only costs a step. -/
theorem run_awaitAll_bind [r : Remove Async es es'] (n : Nat) (k : Unit → Pending es α) :
    run (n + 1) ((awaitAll (es := es)).bind k) = run n (k ()) := by
  simp [run, awaitAll, send, Pending.bind, step, Member.inj, r.view_inj]

end Async
end Ele
