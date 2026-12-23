import Ele.Row
import Ele.Abort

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
- `sleep ms` puts the current fiber to sleep until the scheduler's clock
  reads `ms` more. The clock is virtual: it moves only when every fiber is
  asleep or waiting for one that is, and then straight to the next waking
  time. So a sleep takes no real time in a test, and fibers wake in the order
  of their waking times. `Async.now` reads this clock.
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
- `Async.interrupt ids` stops those fibers and all their descendants. An
  interrupted fiber performs no further effect, except the finalizers it has
  registered. On the runtime, an operation the fiber is blocked in (a sleep,
  an HTTP request, a wait on a channel) is cut short too (`Ele.Interrupt`).

## Finalizers

An interrupted fiber never reaches the code after the point it was stopped
at, so cleanup written there would be lost. `Async.ensuring fin x` runs `x`
and then `fin`, also when the fiber is interrupted during `x`.

`fin` is a computation in the fiber's own row, which an operation cannot
carry, so `guard` uses `fork`'s trick: it returns `false` now, and the
scheduler keeps the same continuation applied to `true`, which runs `fin`.
Either `release` (at the end of `x`) or the interruption takes that
continuation off the fiber, never both, so `fin` runs exactly once.

- Finalizers cannot be interrupted, and `join` on an interrupted fiber waits
  for them.
- A `guard` right after another operation belongs to it: if the fiber is
  interrupted in between, the guard still counts. So in `recv` then
  `ensuring`, no value (a semaphore's permit, say) is taken and then lost.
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
  /-- The scheduler's clock, in milliseconds. -/
  | now
  /-- Register a finalizer: `false` now, and `true` in the continuation that
  the scheduler keeps to run it (see `Async.ensuring`). -/
  | guard
  /-- Take the newest finalizer off this fiber and run it in a fiber of its
  own that cannot be interrupted; its id. -/
  | release

abbrev Async : Sig :=
  { Op := AsyncOp,
    Ret := fun | .fork => Bool | .yield => Unit | .done => Empty | .awaitAll => Unit
               | .sleep _ => Unit | .spawn => Bool × Nat | .join _ => Unit | .interrupt _ => Unit
               | .now => Nat | .guard => Bool | .release => Nat }

namespace Async
variable {es es' : List Sig} {α β : Type}

/-- Move the current fiber to the back of the queue. -/
def yield [Member Async es] : Pending es Unit := send Async .yield

/-- End the current fiber. -/
def done [Member Async es] : Pending es α :=
  (send Async .done).bind fun x => Empty.elim x

/-- Pause the current fiber for `ms` milliseconds: of the virtual clock on the
pure scheduler, of real time on the runtime. -/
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

/-- The scheduler's clock, in milliseconds. Only differences mean anything. -/
def now [Member Async es] : Pending es Nat := send Async .now

/-- Run `x`, then `fin`. `fin` also runs if this fiber is interrupted during
`x`, and exactly once either way; it cannot be interrupted itself. `x` should
answer with a value: if it fails with an `Abort`, `fin` waits until the fiber
ends (use `ensuringOn`). -/
def ensuring [Member Async es] (fin : Pending es Unit) (x : Pending es α) : Pending es α :=
  (send Async .guard).bind fun stopping =>
    if stopping then fin.bind fun _ => done
    else x.bind fun a => (send Async .release).bind fun id => (join [id]).bind fun _ => .pure a

/-- `ensuring` for an `x` that may fail with `ε`: `fin` runs after success,
after an `ε` failure (which is then raised again), and on interruption. -/
def ensuringOn (ε : Type) [Member Async es] [Remove (Abort ε) es es'] (fin : Pending es Unit)
    (x : Pending es α) : Pending es α :=
  (ensuring fin (Abort.tryCatch (ε := ε) (x.bind fun a => .pure (Except.ok a))
    fun e => .pure (Except.error e))).bind Abort.get

/-- A fiber on the pure scheduler: its id, its parent's, and what is left of
it. -/
structure Fiber (es : List Sig) (α : Type) where
  id     : Nat
  parent : Nat
  comp   : Pending es α
  /-- Asleep until the clock reads this. -/
  wake   : Nat := 0
  /-- Its finalizers, newest first. -/
  fins   : List (Pending es α) := []
  /-- It is running finalizers, so it cannot be interrupted. -/
  final  : Bool := false

/-- The ids in `ids` and all their descendants, following the parent links
recorded in `tree` (every fiber ever started, with its parent). -/
def descendants (tree : List (Nat × Nat)) (ids : List Nat) : List Nat :=
  let grow := fun (acc : List Nat) => acc ++ (tree.filter fun (c, p) => acc.contains p && !acc.contains c).map (·.1)
  (List.range (tree.length + 1)).foldl (fun acc _ => grow acc) ids

/-- What a fiber leaves when it ends or is stopped: itself, running its
newest finalizer, or nothing if it has none left. -/
def Fiber.finish (f : Fiber es α) : List (Fiber es α) :=
  match f.fins with
  | [] => []
  | c :: cs => [{ f with comp := c, fins := cs, wake := 0, final := true }]

/-- Stop a fiber. If its next operation is a `guard`, the finalizer it
registers counts. -/
def Fiber.stop [r : Remove Async es es'] (f : Fiber es α) : List (Fiber es α) :=
  match f.comp with
  | .pure _ => f.finish
  | .suspend u k =>
    match r.view u with
    | .hit .guard h => { f with fins := k (cast h.symm true) :: f.fins }.finish
    | _ => f.finish

/-- Whether a fiber waits for another one, of those in the queue `q` or
waiting elsewhere (`parked`, by id). -/
def Fiber.waits [r : Remove Async es es'] (parked : List Nat) (q : List (Fiber es α)) (f : Fiber es α) : Bool :=
  match f.comp with
  | .pure _ => false
  | .suspend u _ =>
    match r.view u with
    | .hit .awaitAll _ => q.any (·.id != f.id)
    | .hit (.join ids) _ => q.any (ids.contains ·.id) || parked.any ids.contains
    | _ => false

/-- The scheduler's state. `res` is the main fiber's (id 0) result once it
has one; `next` is the next fiber id; `tree` records each fiber's parent;
`now` is the virtual clock; `queue` holds the fibers. -/
structure Sched (es : List Sig) (α : Type) where
  res   : Option α := none
  next  : Nat := 1
  tree  : List (Nat × Nat) := []
  now   : Nat := 0
  queue : List (Fiber es α)

/-- Pass over a front fiber that is asleep. If every fiber is asleep or
waits for another, time moves to the next waking time; otherwise the fiber
goes to the back. -/
def Sched.pass [Remove Async es es'] (parked : List Nat) (s : Sched es α) (f : Fiber es α)
    (rest : List (Fiber es α)) : Sched es α :=
  if s.queue.all fun g => s.now < g.wake || g.waits parked s.queue then
    { s with now := (rest.filter (s.now < ·.wake)).foldl (fun t g => min t g.wake) f.wake }
  else { s with queue := rest ++ [f] }

/-- The front fiber `f` ends, with the value `a` if it is the main one. -/
def Sched.finish (s : Sched es α) (f : Fiber es α) (rest : List (Fiber es α)) (a : α) : Sched es α :=
  { s with res := if f.id == 0 then some a else s.res, queue := f.finish ++ rest }

/-- Perform one `Async` operation of the front fiber `f`, whose continuation
is `k`, with `rest` behind it. `parked` are the ids of fibers waiting outside
the queue (on channels, in `Chan.run`). Also gives the ids an `interrupt`
stopped, for the caller to stop those parked. -/
def Sched.act [Remove Async es es'] (parked : List Nat) (s : Sched es α) (f : Fiber es α)
    (rest : List (Fiber es α)) : (o : AsyncOp) → (Async.Ret o → Pending es α) → Sched es α × List Nat
  | .fork, k =>
    ({ s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
              queue := { f with comp := k false } :: rest ++ [{ id := s.next, parent := f.id, comp := k true }] }, [])
  | .spawn, k =>
    ({ s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
              queue := { f with comp := k (false, s.next) } :: rest ++
                [{ id := s.next, parent := f.id, comp := k (true, s.next) }] }, [])
  | .yield, k => ({ s with queue := rest ++ [{ f with comp := k () }] }, [])
  | .sleep ms, k => ({ s with queue := rest ++ [{ f with comp := k (), wake := s.now + ms }] }, [])
  | .now, k => ({ s with queue := { f with comp := k s.now } :: rest }, [])
  | .done, _ => ({ s with queue := f.finish ++ rest }, [])
  | .awaitAll, k =>
    if rest.isEmpty then ({ s with queue := [{ f with comp := k () }] }, [])
    else ({ s with queue := rest ++ [f] }, [])
  | .join ids, k =>
    if rest.any (ids.contains ·.id) || parked.any ids.contains then ({ s with queue := rest ++ [f] }, [])
    else ({ s with queue := { f with comp := k () } :: rest }, [])
  | .interrupt ids, k =>
    let gone := descendants s.tree ids
    let stop := fun (g : Fiber es α) => if gone.contains g.id && !g.final then g.stop else [g]
    ({ s with queue := stop { f with comp := k () } ++ rest.flatMap stop }, gone)
  | .guard, k => ({ s with queue := { f with comp := k false, fins := k true :: f.fins } :: rest }, [])
  | .release, k =>
    let me := { f with comp := k s.next, fins := f.fins.drop 1 }
    let fin := f.fins.head?.toList.map fun c => { id := s.next, parent := s.next, comp := c, final := true }
    ({ s with next := s.next + 1, queue := fin ++ me :: rest }, [])

/-- One scheduling step per unit of fuel: the front fiber performs one
operation, ends, or is passed over because it is asleep. The run ends when
the queue is empty. -/
def step [r : Remove Async es es'] : Nat → Sched es α → Pending es' (Option α)
  | 0, s => match s.queue with
    | [] => .pure s.res
    | _ :: _ => .pure none
  | n + 1, s =>
    match s.queue with
    | [] => .pure s.res
    | f :: rest =>
      if s.now < f.wake then step n (s.pass [] f rest)
      else match f.comp with
        | .pure a => step n (s.finish f rest a)
        | .suspend u k =>
          match r.view u with
          | .hit o h => step n (s.act [] f rest o fun x => k (cast h.symm x)).1
          | .miss u' h => .suspend u' fun x => step n { s with queue := { f with comp := k (cast h.symm x) } :: rest }

/-- Run `x` as the main fiber with at most `fuel` scheduling steps. The run
ends when every fiber has ended; its result is the main fiber's. -/
def run [Remove Async es es'] (fuel : Nat) (x : Pending es α) : Pending es' (Option α) :=
  step fuel { queue := [{ id := 0, parent := 0, comp := x }] }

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
  simp [run, yield, send, Pending.bind, step, Sched.act, Member.inj, r.view_inj]

/-- With no other fiber, `awaitAll` only costs a step. -/
theorem run_awaitAll_bind [r : Remove Async es es'] (n : Nat) (k : Unit → Pending es α) :
    run (n + 1) ((awaitAll (es := es)).bind k) = run n (k ()) := by
  simp [run, awaitAll, send, Pending.bind, step, Sched.act, Member.inj, r.view_inj]

/-- With no other fiber, a sleep moves the clock by exactly its length. -/
theorem run_sleep_bind [r : Remove Async es es'] (n ms : Nat) (h : 0 < ms) (k : Unit → Pending es α) :
    run (n + 2) ((sleep (es := es) ms).bind k) =
      step n { now := ms, queue := [{ id := 0, parent := 0, comp := k (), wake := ms }] } := by
  simp [run, sleep, send, Pending.bind, step, Sched.act, Sched.pass, Member.inj, r.view_inj, h]

theorem finish_final (f g : Fiber es α) (h : g ∈ f.finish) : g.final = true := by
  unfold Fiber.finish at h
  split at h <;> simp_all

theorem stop_final [r : Remove Async es es'] (f g : Fiber es α) (h : g ∈ f.stop) : g.final = true := by
  unfold Fiber.stop at h
  split at h
  · exact finish_final _ _ h
  · split at h <;> exact finish_final _ _ h

/-- **An interrupted fiber does nothing more, except its finalizers.** After
`interrupt ids`, whatever is left in the queue under the id of a stopped
fiber (one of `ids`, or a descendant of one) is running finalizers. -/
theorem interrupt_stops [Remove Async es es'] (parked ids : List Nat) (s : Sched es α) (f : Fiber es α)
    (rest : List (Fiber es α)) (k : Unit → Pending es α) :
    ∀ g ∈ (s.act parked f rest (.interrupt ids) k).1.queue,
      (descendants s.tree ids).contains g.id → g.final = true := by
  intro g hg hid
  have key : ∀ x : Fiber es α,
      g ∈ (if (descendants s.tree ids).contains x.id && !x.final then x.stop else [x]) → g.final = true := by
    intro x hx
    split at hx
    · exact stop_final _ _ hx
    · next h =>
      simp only [List.mem_singleton] at hx
      subst hx
      simp only [Bool.and_eq_true, Bool.not_eq_true', not_and, Bool.not_eq_false] at h
      exact h hid
  simp only [Sched.act, List.mem_append, List.mem_flatMap] at hg
  rcases hg with hg | ⟨x, _, hx⟩
  · exact key { f with comp := k () } hg
  · exact key x hx

/-- Stopping a fiber that is about to run `ensuring fin x` leaves `fin`, even
if `x` has not started: no finalizer is lost between an operation and the
`ensuring` that follows it. -/
theorem stop_ensuring [r : Remove Async es es'] (f : Fiber es α) (fin : Pending es Unit) (x : Pending es α)
    (h : f.comp = ensuring fin x) :
    f.stop = [{ f with comp := fin.bind fun _ => done, wake := 0, final := true }] := by
  simp [Fiber.stop, Fiber.finish, h, ensuring, send, Pending.bind, Member.inj, r.view_inj]

end Async
end Ele
