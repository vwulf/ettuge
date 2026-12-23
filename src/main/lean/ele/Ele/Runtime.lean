import Ele.Async
import Ele.Var
import Ele.Interrupt

/-!
# Runtime: running Ele programs as real `IO`

Everything so far is a pure model: handlers turn effects into values. The
runtime is where effects meet the world. It runs a program on Lean's real
tasks, and performs each remaining effect with a real `IO` action.

## `Exec`: how to perform each effect

`Exec es` says how to perform every operation of the row `es` in `IO`. It is
built from one handler per effect (`Exec.cons`), so the same program can run
against real `IO` or against a fake, by choosing the handlers.

- `Var σ` runs on an `IO.Ref`, shared by every fiber: handled by the runtime,
  it is outside the scheduler, so shared, as in the pure model. `update` is
  atomic (`IO.Ref.modify`).
- `Console` prints.
- Typed errors (`Abort`) have no `IO` handler on purpose. Handle them with
  `Abort.run` before running, so they come back as values; `IO.Error`s
  (defects) stay exceptions. The two are kept apart, as in ZIO.

## Fibers on tasks

`Async.fork` starts a Lean task. A fiber's task ends only after the fibers it
forked have ended, and `awaitAll` waits for the fibers the current fiber
forked; the run ends when every fiber has ended. This matches the pure
scheduler's rule that no fiber outlives the run.

## Interruption

`Async.interrupt` stops a fiber and its descendants at once: each one's stop
token is cancelled (`Ele.Interrupt`), which ends the sleep, HTTP transfer,
channel wait or join it is blocked in, and it performs no further operation.
Then its finalizers run (`Async.ensuring`), each in a fiber of its own that
cannot be interrupted, and only then has the fiber ended, for whoever joins
it. An operation that never looks at the token, such as an `IO` action under
`Sys`, still finishes first.

## Totality

The model is total. The runtime's loops are `partial`: `awaitTasks` waits for
tasks that may themselves fork more tasks, and `runFiber` runs finalizers
that may have finalizers. This is the runtime shell, where `IO` makes an
unbounded loop harmless to the model's proofs.
-/

namespace Ele

/-! ## Console -/

inductive ConsoleOp where
  | println : String → ConsoleOp
  /-- Print without a line break, for text that arrives in pieces (a model's
  streamed answer). -/
  | print : String → ConsoleOp

abbrev Console : Sig := { Op := ConsoleOp, Ret := fun _ => Unit }

namespace Console
def println {es : List Sig} [Member Console es] (s : String) : Pending es Unit :=
  send Console (.println s)

def print {es : List Sig} [Member Console es] (s : String) : Pending es Unit :=
  send Console (.print s)

/-- Collect printed text instead of printing: a pure handler for tests.
Each `println`, and each `print`, is one entry. -/
def run {es es' : List Sig} {α : Type} [Remove Console es es'] (x : Pending es α) :
    Pending es' (List String × α) :=
  Pending.handleS (e := Console) (fun acc a => .pure (acc.reverse, a))
    (fun acc o k => match o with
      | .println s => k (s :: acc) ()
      | .print s => k (s :: acc) ()) [] x

/-- Print for real. -/
def io : (o : Console.Op) → IO (Console.Ret o)
  | .println s => IO.println s
  | .print s => do IO.print s; (← IO.getStdout).flush
end Console

/-- Perform `Var σ`'s operations on a shared reference; `update` is atomic. -/
def Var.io {σ : Type} (ref : IO.Ref σ) : (o : (Var σ).Op) → IO ((Var σ).Ret o)
  | .get      => ref.get
  | .set s    => ref.set s
  | .update f => ref.modify f
  | .updateGet f => ref.modifyGet fun s => let s' := f s; (s', s')

/-! ## Exec -/

/-- How to perform every operation of the row `es` in `IO`. -/
def Exec (es : List Sig) : Type := (u : Union es) → IO (Union.Ret es u)

namespace Exec

/-- No effects left to perform. -/
def nil : Exec [] := fun u => nomatch u

/-- Perform effect `e` with `h`, and the rest with `t`. -/
def cons {e : Sig} {es : List Sig} (h : (o : e.Op) → IO (e.Ret o)) (t : Exec es) : Exec (e :: es)
  | .inl o => h o
  | .inr u => t u

end Exec

/-! ## Running -/

namespace Runtime
variable {es es' : List Sig} {α : Type}

/-- The tasks of the fibers a fiber has forked. -/
abbrev Children := IO.Ref (List (Task (Except IO.Error Unit)))

/-- Wait for every forked task, including any forked while waiting. -/
partial def awaitTasks (children : Children) : IO Unit := do
  let ts ← children.modifyGet fun ts => (ts, [])
  if ts.isEmpty then return
  for t in ts do
    match ← IO.wait t with
    | .ok _    => pure ()
    | .error e => throw e
  awaitTasks children

/-- What the run knows about a fiber that has not ended. -/
structure Entry where
  parent  : Nat
  stop    : Std.CancellationToken
  /-- Interrupted, itself or through an ancestor. -/
  stopped : Bool := false
  task    : Option (Task (Except IO.Error Unit)) := none

/-- What every fiber of a run shares: the next fiber id, and the fibers that
have not ended, by id. -/
structure Ctx where
  next   : IO.Ref Nat
  fibers : IO.Ref (Std.HashMap Nat Entry)

def Ctx.new : IO Ctx := do
  pure { next := ← IO.mkRef 1, fibers := ← IO.mkRef {} }

def Ctx.fresh (ctx : Ctx) : IO Nat := ctx.next.modifyGet fun n => (n, n + 1)

/-- Enter fiber `id`, started by `parent`. A child of a stopped fiber is
stopped from the start: one atomic step, so an interruption cannot slip
between the look at the parent and the entry. -/
def Ctx.enter (ctx : Ctx) (id parent : Nat) : IO Std.CancellationToken := do
  let stop ← Std.CancellationToken.new
  let stopped ← ctx.fibers.modifyGet fun m =>
    let stopped := (m[parent]?.map (·.stopped)).getD false
    (stopped, m.insert id { parent, stop, stopped })
  if stopped then stop.cancel
  pure stop

/-- Wait for the fibers `ids`. One that has ended is no longer entered. -/
def Ctx.join (ctx : Ctx) (ids : List Nat) : IO Unit := do
  for id in ids do
    if let some t := ((← ctx.fibers.get)[id]?).bind (·.task) then
      match ← Interrupt.wait t with
      | .ok _ => pure ()
      | .error e => throw e

/-- Stop the fibers `ids` and all their descendants. -/
def Ctx.interrupt (ctx : Ctx) (ids : List Nat) : IO Unit := do
  let stops ← ctx.fibers.modifyGet fun m =>
    let gone := Async.descendants (m.toList.map fun (id, e) => (id, e.parent)) ids
    gone.foldl (init := ([], m)) fun (stops, m) id => match m[id]? with
      | some e => (e.stop :: stops, m.insert id { e with stopped := true })
      | none => (stops, m)
  for stop in stops do stop.cancel

mutual

/-- Start fiber `id` on a thread of its own, so that a blocking call in one
fiber does not starve the others. -/
partial def start [Remove Async es es'] (ex : Exec es') (ctx : Ctx) (id parent : Nat) (children : Children)
    (x : Pending es α) : IO Unit := do
  let stop ← ctx.enter id parent
  let t ← IO.asTask (prio := .dedicated) do
    let _ ← Interrupt.running stop (runFiber ex ctx id stop x)
    ctx.fibers.modify (·.erase id)
  -- For code that asks `IO.checkCanceled`: cancel the task with the token.
  let _ ← IO.mapTask (sync := true) (fun _ => IO.cancel t) (← stop.wait)
  ctx.fibers.modify fun m => m.alter id (·.map ({ · with task := some t }))
  children.modify (t :: ·)

/-- Run one fiber, `self`, whose stop token is `stop`, then the finalizers it
has left and the fibers it forked. `none` means the fiber ended with `done`
or was interrupted. -/
partial def runFiber [Remove Async es es'] (ex : Exec es') (ctx : Ctx) (self : Nat)
    (stop : Std.CancellationToken) (x : Pending es α) : IO (Option α) := do
  let children ← IO.mkRef []
  let fins ← IO.mkRef []
  let mut r ← try pure (Except.ok (← perform ex ctx self stop children fins x))
    catch e =>
      -- What an operation cut short throws is not a failure.
      if ← stop.isCancelled then pure (Except.ok none) else pure (Except.error e)
  for fin in ← fins.get do
    let id ← ctx.fresh
    start ex ctx id id children fin
    -- One at a time, newest first; a defect in one does not stop the rest.
    try awaitTasks children catch e => r := .error e
  awaitTasks children
  IO.ofExcept r

/-- Perform a fiber's operations, one by one, until it ends. Before each it
checks whether the fiber was stopped, except before a `guard`, which belongs
to the operation just performed. -/
partial def perform [r : Remove Async es es'] (ex : Exec es') (ctx : Ctx) (self : Nat)
    (stop : Std.CancellationToken) (children : Children) (fins : IO.Ref (List (Pending es α))) :
    Pending es α → IO (Option α)
  | .pure a => pure (some a)
  | .suspend u k => do
    let go := perform ex ctx self stop children fins
    match r.view u with
    | .hit .guard h => do
      fins.modify (k (cast h.symm true) :: ·)
      go (k (cast h.symm false))
    | .hit o h => do
      if ← stop.isCancelled then return none
      match o, h with
      | .guard, h => go (k (cast h.symm false))
      | .fork, h => do
        let id ← ctx.fresh
        start ex ctx id self children (k (cast h.symm true))
        go (k (cast h.symm false))
      | .spawn, h => do
        let id ← ctx.fresh
        start ex ctx id self children (k (cast h.symm (true, id)))
        go (k (cast h.symm (false, id)))
      | .yield, h => do IO.sleep 0; go (k (cast h.symm ()))
      | .sleep ms, h => do Interrupt.sleep ms; go (k (cast h.symm ()))
      | .now, h => do go (k (cast h.symm (← IO.monoMsNow)))
      | .done, _ => pure none
      | .awaitAll, h => do awaitTasks children; go (k (cast h.symm ()))
      | .join ids, h => do ctx.join ids; go (k (cast h.symm ()))
      | .interrupt ids, h => do ctx.interrupt ids; go (k (cast h.symm ()))
      | .release, h => do
        let id ← ctx.fresh
        if let some fin ← fins.modifyGet fun fs => (fs.head?, fs.drop 1) then
          start ex ctx id id children fin
        go (k (cast h.symm id))
    | .miss u' h => do
      if ← stop.isCancelled then return none
      let x ← ex u'
      go (k (cast h.symm x))

end

/-- Run `x` as the main fiber on real tasks, performing the other effects
with `ex`. Returns when every fiber has ended, with the main fiber's result. -/
def run [Remove Async es es'] (ex : Exec es') (x : Pending es α) : IO (Option α) := do
  let ctx ← Ctx.new
  let stop ← ctx.enter 0 0
  Interrupt.running stop (runFiber ex ctx 0 stop x)

end Runtime
end Ele
