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
returns `none`. The model stays total, and `Ele.Progress` proves that for every
program some amount of fuel is enough. A real runtime needs none.

## Semantics

- Fibers run in a queue. The front fiber runs until it yields, waits or ends.
- `fork` puts the child at the back; the parent carries on.
- `yield` moves the current fiber to the back.
- `sleep ms` puts the current fiber to sleep until the scheduler's clock
  reads `ms` more. The clock is virtual: it moves only when every fiber is
  asleep or waiting for one that is, and then straight to the next waking
  time. So a sleep takes no real time in a test, and fibers wake in the order
  of their waking times. `Async.now` reads this clock.
- `awaitAll` waits until every fiber that this one started has ended.
- A fiber ends when its body is over, all that it started has ended, and its
  finalizers have run (structured concurrency: no fiber outlives the one that
  started it). The run ends when the main fiber has, with its result.
- If every fiber waits and none is asleep, nothing can happen any more, and the
  run ends there.
- Other effects pass through to handlers further out, so output, state and
  failures of all fibers interleave as scheduled. A failure in any fiber that
  is not handled inside it fails the whole run.

## Fiber ids, joins and interruption

Every fiber has an id (the main fiber's is 0) and remembers its parent.

- `Async.forkWith child` starts `child` with its own id and gives the parent
  that id: the fiber tree is explicit.
- `Async.join ids` waits until those fibers have ended, and so all that they
  started, and no others. This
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
Either `release` (at the end of `x`) or the end of the fiber takes that
continuation off the fiber, never both, so `fin` runs exactly once. It runs in
a fiber of its own.

- Finalizers cannot be interrupted, and `join` on an interrupted fiber waits
  for them.
- A `guard` right after another operation belongs to it: if the fiber is
  interrupted in between, the guard still counts, and those after it. So in `recv` then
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
  deriving DecidableEq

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

/-- Wait until every fiber that this one started has ended. -/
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

/-- A fiber on the pure scheduler: its id, and what is left of it. -/
structure Fiber (es : List Sig) (α : Type) where
  id      : Nat
  /-- Whose interruption stops it too. A finalizer's is itself. -/
  parent  : Nat
  /-- The fiber that waits for it before it ends itself. -/
  under   : Nat
  comp    : Pending es α
  /-- It is in a `sleep`, until the clock reads this. -/
  wake    : Option Nat := none
  /-- Its finalizers, newest first. -/
  fins    : List (Pending es α) := []
  /-- It was interrupted. -/
  stopped : Bool := false
  /-- It is a finalizer, so it cannot be interrupted. -/
  final   : Bool := false

/-- The ids in `ids` and all their descendants, following the parent links
recorded in `tree` (every fiber ever started, with its parent). Each round
adds the children of those found so far, until there are no more. -/
def descendants (tree : List (Nat × Nat)) (ids : List Nat) : List Nat := grow tree.length ids
where
  grow : Nat → List Nat → List Nat
    | 0, acc => acc
    | n + 1, acc =>
      match (tree.filter fun (c, p) => acc.contains p && !acc.contains c).map (·.1) with
      | [] => acc
      | new => grow n (acc ++ new)

/-- Whether a fiber with `c` left is over: it finished, or it was `stopped`. A
`guard` that comes next is registered first. -/
def over [r : Remove Async es es'] (c : Pending es α) (stopped : Bool) : Bool :=
  match c with
  | .pure _ => true
  | .suspend u _ => match r.view u with
    | .hit .done _ => true
    | .hit .guard _ => false
    | _ => stopped

/-- Whether its body is over. -/
def Fiber.over [Remove Async es es'] (f : Fiber es α) : Bool := Async.over f.comp f.stopped

/-- Whether one of `all` has to end before fiber `i` can. -/
def busy (all : List (Fiber es α)) (i : Nat) : Bool := all.any fun g => g.under == i && g.id != i

/-- Whether `f` waits for one of `all`, the fibers that have not ended. A
fiber whose body is over waits for those it started and for its last
finalizer. A `release` with nothing to release waits for ever. -/
def Fiber.waits [r : Remove Async es es'] (all : List (Fiber es α)) (f : Fiber es α) : Bool :=
  if f.over then busy all f.id else
  match f.comp with
  | .pure _ => false
  | .suspend u _ => match r.view u with
    | .hit .awaitAll _ => busy all f.id
    | .hit (.join ids) _ => all.any fun g => ids.contains g.id
    | .hit .release _ => f.fins.isEmpty
    | _ => false

/-- Whether `f` can do nothing now: it is asleep, or waits for another. -/
def Fiber.blocked [Remove Async es es'] (now : Nat) (all : List (Fiber es α)) (f : Fiber es α) : Bool :=
  f.wake.any (now < ·) || f.waits all

/-- The scheduler's state. `res` is the main fiber's (id 0) result once it
has ended; `next` is the next fiber id; `tree` records each fiber's parent;
`now` is the virtual clock; `queue` holds the fibers that have not ended. -/
structure Sched (es : List Sig) (α : Type) where
  res   : Option α := none
  next  : Nat := 1
  tree  : List (Nat × Nat) := [(0, 0)]
  now   : Nat := 0
  queue : List (Fiber es α)

/-- The main fiber's result, if it has one: also while it waits for others. -/
def Sched.result (s : Sched es α) : Option α := s.res <|> s.queue.findSome? fun f => match f.comp with
  | .pure a => if f.id = 0 then some a else none
  | _ => none

/-- `Sched.pass`, given all fibers that have not ended. -/
def Sched.passAmong [Remove Async es es'] (all : List (Fiber es α)) (s : Sched es α) : Option (Sched es α) :=
  match s.queue.dropWhile (·.blocked s.now all) with
  | [] => (s.queue.filterMap (·.wake)).min?.map fun t => { s with now := max s.now t }
  | g :: post => some { s with queue := g :: post ++ s.queue.takeWhile (·.blocked s.now all) }

/-- Pass over the fibers at the front that are blocked: they go to the back, in
their order. If every fiber is blocked, time moves to the next waking time
instead; if none is asleep, nothing can ever happen again (`none`). `parked` are
fibers waiting outside the queue (on channels, in `Chan.run`). -/
def Sched.pass [Remove Async es es'] (parked : List (Fiber es α)) (s : Sched es α) : Option (Sched es α) :=
  s.passAmong (s.queue ++ parked)

/-- The body of the front fiber `f` is over, and all that it waits for has
ended: its newest finalizer starts, as a fiber of its own, or if it has none
left it ends. So finalizers run from the inside out, one at a time. -/
def Sched.close (s : Sched es α) (f : Fiber es α) (rest : List (Fiber es α)) : Sched es α :=
  match f.fins with
  | c :: cs => { s with next := s.next + 1, tree := (s.next, s.next) :: s.tree,
                        queue := { id := s.next, parent := s.next, under := f.id, comp := c, final := true } ::
                          rest ++ [{ f with fins := cs }] }
  | [] => { s with res := if f.id = 0 then (match f.comp with | .pure a => some a | _ => none) else s.res,
                   queue := rest }

/-- Interrupt a fiber, if it is one of `gone`. -/
def Fiber.interrupt (gone : List Nat) (f : Fiber es α) : Fiber es α :=
  if gone.contains f.id && !f.final then { f with stopped := true, wake := none } else f

/-- Perform one `Async` operation of the front fiber `f`, whose continuation
is `k`, with `rest` behind it. It is not blocked. Also gives the ids that an
`interrupt` stopped, for the caller to stop those parked. -/
def Sched.act (s : Sched es α) (f : Fiber es α) (rest : List (Fiber es α)) :
    (o : AsyncOp) → (Async.Ret o → Pending es α) → Sched es α × List Nat
  | .fork, k =>
    ({ s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
              queue := { f with comp := k false } :: rest ++
                [{ id := s.next, parent := f.id, under := f.id, comp := k true }] }, [])
  | .spawn, k =>
    ({ s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
              queue := { f with comp := k (false, s.next) } :: rest ++
                [{ id := s.next, parent := f.id, under := f.id, comp := k (true, s.next) }] }, [])
  | .yield, k => ({ s with queue := rest ++ [{ f with comp := k () }] }, [])
  | .sleep ms, k => match f.wake with
    | none => ({ s with queue := rest ++ [{ f with wake := some (s.now + ms) }] }, [])
    | some _ => ({ s with queue := { f with comp := k (), wake := none } :: rest }, [])
  | .now, k => ({ s with queue := { f with comp := k s.now } :: rest }, [])
  | .done, _ => (s.close f rest, [])
  | .awaitAll, k | .join _, k => ({ s with queue := { f with comp := k () } :: rest }, [])
  | .interrupt ids, k =>
    let gone := descendants s.tree ids
    ({ s with queue := ({ f with comp := k () } :: rest).map (·.interrupt gone) }, gone)
  | .guard, k => ({ s with queue := { f with comp := k false, fins := k true :: f.fins } :: rest }, [])
  | .release, k => match f.fins with
    | [] => (s, [])
    | c :: cs =>
      ({ s with next := s.next + 1, tree := (s.next, s.next) :: s.tree,
                queue := { id := s.next, parent := s.next, under := f.id, comp := c, final := true } ::
                  { f with comp := k s.next, fins := cs } :: rest }, [])

/-- One scheduling step per unit of fuel: the front fiber performs one
operation, closes, or is passed over, with those behind it that are blocked too. The run ends when
the queue is empty, or when nothing in it can ever happen. -/
def step [r : Remove Async es es'] : Nat → Sched es α → Pending es' (Option α)
  | 0, s => match s.queue with
    | [] => .pure s.res
    | _ :: _ => .pure none
  | n + 1, s =>
    match s.queue with
    | [] => .pure s.res
    | f :: rest =>
      if f.blocked s.now s.queue then
        match s.pass [] with
        | some s => step n s
        | none => .pure s.result
      else if f.over then step n (s.close f rest)
      else match f.comp with
        | .pure _ => step n (s.close f rest)
        | .suspend u k =>
          match r.view u with
          | .hit o h => step n (s.act f rest o fun x => k (cast h.symm x)).1
          | .miss u' h => .suspend u' fun x => step n { s with queue := { f with comp := k (cast h.symm x) } :: rest }

/-- Run `x` as the main fiber with at most `fuel` scheduling steps. The run
ends when every fiber has ended; its result is the main fiber's. -/
def run [Remove Async es es'] (fuel : Nat) (x : Pending es α) : Pending es' (Option α) :=
  step fuel { queue := [{ id := 0, parent := 0, under := 0, comp := x }] }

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
  simp [run, yield, send, Pending.bind, step, Sched.act, Member.inj, r.view_inj, Fiber.blocked, Fiber.waits, Fiber.over, Async.over]

/-- With no other fiber, `awaitAll` only costs a step. -/
theorem run_awaitAll_bind [r : Remove Async es es'] (n : Nat) (k : Unit → Pending es α) :
    run (n + 1) ((awaitAll (es := es)).bind k) = run n (k ()) := by
  simp [run, awaitAll, send, Pending.bind, step, Sched.act, Member.inj, r.view_inj, Fiber.blocked, Fiber.waits, Fiber.over, Async.over, busy]

/-- With no other fiber, a sleep moves the clock by exactly its length. -/
theorem run_sleep_bind [r : Remove Async es es'] (n ms : Nat) (h : 0 < ms) (k : Unit → Pending es α) :
    run (n + 3) ((sleep (es := es) ms).bind k) =
      step n { now := ms, queue := [{ id := 0, parent := 0, under := 0, comp := k () }] } := by
  simp [run, sleep, send, Pending.bind, step, Sched.act, Sched.pass, Sched.passAmong, Member.inj, r.view_inj, h, Fiber.blocked, Fiber.waits,
    Fiber.over, Async.over, List.min?]

/-- **An interrupted fiber does nothing more, except its finalizers.** After
`interrupt ids`, whatever is left in the queue under the id of a fiber named,
or of a descendant of one, is stopped or is a finalizer … -/
theorem interrupt_stops (ids : List Nat) (s : Sched es α) (f : Fiber es α) (rest : List (Fiber es α))
    (k : Unit → Pending es α) :
    ∀ g ∈ (s.act f rest (.interrupt ids) k).1.queue,
      (descendants s.tree ids).contains g.id → g.final = true ∨ g.stopped = true := by
  intro g hg hid
  simp only [Sched.act, List.mem_map] at hg
  obtain ⟨x, -, rfl⟩ := hg
  unfold Fiber.interrupt at hid ⊢
  split
  · exact .inr rfl
  · next h =>
    rw [ite_eq_right h] at hid
    simp only [Bool.and_eq_true, Bool.not_eq_true', not_and, Bool.not_eq_false] at h
    exact .inl (h hid)

/-- … and the body of a stopped fiber is over, unless a `guard` comes next. -/
theorem stopped_over [r : Remove Async es es'] (f : Fiber es α) (h : f.stopped = true) :
    f.over = true ∨ ∃ u k h', f.comp = .suspend u k ∧ r.view u = .hit .guard h' := by
  unfold Fiber.over Async.over
  split
  · exact .inl rfl
  · next u k hc =>
    split
    · exact .inl rfl
    · next h' hv => exact .inr ⟨u, k, h', hc, hv⟩
    · exact .inl h

/-- A fiber that was stopped when it was about to run `ensuring fin x` still
registers `fin`, though `x` never starts: no finalizer is lost between an
operation and the `ensuring` that follows it. -/
theorem stopped_ensuring [r : Remove Async es es'] (n : Nat) (s : Sched es α) (f : Fiber es α) (rest : List (Fiber es α))
    (fin : Pending es Unit) (x : Pending es α) (hw : f.wake = none) (h : f.comp = ensuring fin x) (hq : s.queue = f :: rest) :
    ∃ y, step (n + 1) s = step n { s with queue := { f with comp := y, fins := (fin.bind fun _ => done) :: f.fins } :: rest } := by
  refine ⟨x.bind fun a => (send Async .release).bind fun id => (join [id]).bind fun _ => .pure a, ?_⟩
  simp [step, hq, Fiber.blocked, Fiber.waits, Fiber.over, Async.over, hw, h, ensuring, send, Pending.bind, Member.inj, r.view_inj, Sched.act]

end Async
end Ele
