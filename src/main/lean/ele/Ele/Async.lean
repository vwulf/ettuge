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
- The run ends when every fiber has ended, and its result is the main
  fiber's (structured concurrency: no fiber outlives the run).
- Other effects pass through to handlers further out, so output, state and
  failures of all fibers interleave as scheduled. A failure in any fiber that
  is not handled inside it fails the whole run.

## Fiber ids, joins and interruption

Every fiber has an id (the main fiber's is 0) and remembers its parent.

- `Async.forkWith child` starts `child` with its own id and gives the parent
  that id: the fiber tree is explicit.
- `Async.join ids` waits until those fibers have ended, and no others. This
  is what lets `collectAll` nest: an inner `collectAll` waits for its own
  children, not for every fiber in the run.
- `Async.interrupt ids` stops those fibers and all their descendants. On the
  pure scheduler they are removed from the queue at once, so an interrupted
  fiber performs no further effect. On the runtime, a fiber checks before
  each operation whether it or an ancestor was interrupted, so an operation
  already running (an HTTP request) finishes first.
-/

namespace Ele

inductive AsyncOp where
  | fork
  | yield
  | done
  | awaitAll
  | sleep (ms : Nat)
  /-- Fork, telling both sides the child's id: `(true, id)` in the child,
  `(false, id)` in the parent. -/
  | spawn
  /-- Wait until the fibers with these ids have ended. -/
  | join (ids : List Nat)
  /-- Stop these fibers and their descendants. -/
  | interrupt (ids : List Nat)

abbrev Async : Sig :=
  { Op := AsyncOp,
    Ret := fun | .fork => Bool | .yield => Unit | .done => Empty | .awaitAll => Unit
               | .sleep _ => Unit | .spawn => Bool × Nat | .join _ => Unit | .interrupt _ => Unit }

namespace Async
variable {es es' : List Sig} {α β : Type}

/-- Move the current fiber to the back of the queue. -/
def yield [Member Async es] : Pending es Unit := send Async .yield

/-- End the current fiber. -/
def done [Member Async es] : Pending es α :=
  (send Async .done).bind fun x => Empty.elim x

/-- Pause the current fiber for `ms` milliseconds. On the pure scheduler, which
has no clock, this is a `yield`; the runtime really waits. -/
def sleep [Member Async es] (ms : Nat) : Pending es Unit := send Async (.sleep ms)

/-- Wait until every other fiber has ended. -/
def awaitAll [Member Async es] : Pending es Unit := send Async .awaitAll

/-- Start `child` in a new fiber; the current fiber carries on. -/
def fork [Member Async es] (child : Pending es Unit) : Pending es Unit :=
  (send Async .fork).bind fun isChild =>
    if isChild then child.bind fun _ => done else .pure ()

/-- Start `child` in a new fiber that knows its own id, and get that id. -/
def forkWith [Member Async es] (child : Nat → Pending es Unit) : Pending es Nat :=
  (send Async .spawn).bind fun (isChild, id) =>
    if isChild then (child id).bind fun _ => done else .pure id

/-- Wait until the fibers `ids` have ended. -/
def join [Member Async es] (ids : List Nat) : Pending es Unit := send Async (.join ids)

/-- Stop the fibers `ids` and everything they started. -/
def interrupt [Member Async es] (ids : List Nat) : Pending es Unit := send Async (.interrupt ids)

/-- A fiber on the pure scheduler: its id, its parent's, and what is left of
it. -/
structure Fiber (es : List Sig) (α : Type) where
  id     : Nat
  parent : Nat
  comp   : Pending es α

/-- The ids in `ids` and all their descendants, following the parent links
recorded in `tree` (every fiber ever started, with its parent). -/
def descendants (tree : List (Nat × Nat)) (ids : List Nat) : List Nat :=
  let grow := fun (acc : List Nat) => acc ++ (tree.filter fun (c, p) => acc.contains p && !acc.contains c).map (·.1)
  (List.range (tree.length + 1)).foldl (fun acc _ => grow acc) ids

/-- One scheduling step per unit of fuel. The queue holds the fibers that
can run; `res` is the main fiber's (id 0) result once it has one; `next` is
the next fiber id, and `tree` records each fiber's parent. The run ends when
the queue is empty. -/
def step [r : Remove Async es es'] :
    Nat → Option α → Nat → List (Nat × Nat) → List (Fiber es α) → Pending es' (Option α)
  | _, res, _, _, [] => .pure res
  | 0, _, _, _, _ :: _ => .pure none
  | n + 1, res, next, tree, ⟨id, _, .pure a⟩ :: rest =>
    step n (if id == 0 then some a else res) next tree rest
  | n + 1, res, next, tree, ⟨id, par, .suspend u k⟩ :: rest =>
    match r.view u with
    | .hit o h =>
      match o, h with
      | .fork, h     =>
        step n res (next + 1) ((next, id) :: tree)
          (⟨id, par, k (cast h.symm false)⟩ :: rest ++ [⟨next, id, k (cast h.symm true)⟩])
      | .spawn, h    =>
        step n res (next + 1) ((next, id) :: tree)
          (⟨id, par, k (cast h.symm (false, next))⟩ :: rest ++ [⟨next, id, k (cast h.symm (true, next))⟩])
      | .yield, h    => step n res next tree (rest ++ [⟨id, par, k (cast h.symm ())⟩])
      | .sleep _, h  => step n res next tree (rest ++ [⟨id, par, k (cast h.symm ())⟩])
      | .done, _     => step n res next tree rest
      | .awaitAll, h =>
        if rest.isEmpty then step n res next tree [⟨id, par, k (cast h.symm ())⟩]
        else step n res next tree (rest ++ [⟨id, par, .suspend u k⟩])
      | .join ids, h =>
        if rest.any (fun f => ids.contains f.id) then step n res next tree (rest ++ [⟨id, par, .suspend u k⟩])
        else step n res next tree (⟨id, par, k (cast h.symm ())⟩ :: rest)
      | .interrupt ids, h =>
        let gone := descendants tree ids
        let rest' := rest.filter fun f => !gone.contains f.id
        if gone.contains id then step n res next tree rest'
        else step n res next tree (⟨id, par, k (cast h.symm ())⟩ :: rest')
    | .miss u' h => .suspend u' fun x => step n res next tree (⟨id, par, k (cast h.symm x)⟩ :: rest)

/-- Run `x` as the main fiber with at most `fuel` scheduling steps. The run
ends when every fiber has ended; its result is the main fiber's. -/
def run [Remove Async es es'] (fuel : Nat) (x : Pending es α) : Pending es' (Option α) :=
  step fuel none 1 [] [⟨0, 0, x⟩]

/-! ## Laws -/

/-- Out of fuel, the run stops without a result. -/
theorem run_zero [Remove Async es es'] (x : Pending es α) : run 0 x = .pure none := rfl

/-- A main fiber that has finished gives its result. -/
theorem run_pure [Remove Async es es'] (n : Nat) (a : α) :
    run (n + 1) (.pure a : Pending es α) = .pure (some a) := by
  cases n <;> rfl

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
