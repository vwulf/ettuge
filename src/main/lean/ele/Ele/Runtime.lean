import Ele.Async
import Ele.Var
import Ele.Interrupt
import Ele.Linearize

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

## Recording a run

`Runtime.runTraced` runs a program and also writes down what every fiber did
(`Ele.Trace.Entry`), so that the run can be replayed against the model. An
event is written before anything that depends on it can happen: a `fork`
before the child starts, `ended` before anyone's `join` returns. An
interruption is written in the same locked step that stops the fibers. An
operation of another effect is written twice, as it begins and when it is
done, and runs in between without the recorder's lock, as it does in `run`:
such operations may overlap, and may block. `run` is the same code with no
recorder, and writes nothing.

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

/-- Perform a program's operations one after another. For programs without fibers;
`Runtime.run` is for those with them. -/
def run {es : List Sig} {α : Type} (ex : Exec es) : Pending es α → IO α
  | .pure a => pure a
  | .suspend u k => do ex.run (k (← ex u))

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

/-- What `join` does about a fiber, from its entry. -/
inductive Look where
  /-- It has ended, or never was: go on. -/
  | over
  /-- Wait for its task. -/
  | wait (t : Task (Except IO.Error Unit))
  /-- It has only just been entered, and told its id to others before its
  parent had written its task down: look again. -/
  | again

def look : Option Entry → Look
  | none => .over
  | some { task := some t, .. } => .wait t
  | some { task := none, .. } => .again

/-- **`join` goes on only past a fiber that is not entered**, which is one that
has ended: a fiber is entered before it starts, and leaves at its end. -/
theorem look_over (m : Std.HashMap Nat Entry) (id : Nat) : look m[id]? = .over ↔ id ∉ m := by
  rw [Std.HashMap.mem_iff_isSome_getElem?]
  cases h : m[id]? with
  | none => simp [look]
  | some e => obtain ⟨_, _, _, t⟩ := e; cases t <;> simp [look]

/-- Wait for the fibers `ids`. The main fiber, 0, cannot end before the others
do, so nobody can wait for it: that is an error, not a wait that is over. -/
partial def Ctx.join (ctx : Ctx) (ids : List Nat) : IO Unit := do
  for id in ids do
    if id = 0 then throw (IO.userError "join: a fiber cannot wait for the main fiber")
    match look (← ctx.fibers.get)[id]? with
    | .over => pure ()
    | .wait t => match ← Interrupt.wait t with
      | .ok _ => pure ()
      | .error e => throw e
    | .again =>
      Interrupt.sleep 1
      ctx.join [id]

/-- Stop the fibers `ids` and all their descendants. -/
def Ctx.interrupt (ctx : Ctx) (ids : List Nat) : IO Unit := do
  let stops ← ctx.fibers.modifyGet fun m =>
    let gone := Async.descendants (m.toList.map fun (id, e) => (id, e.parent)) ids
    gone.foldl (init := ([], m)) fun (stops, m) id => match m[id]? with
      | some e => (e.stop :: stops, m.insert id { e with stopped := true })
      | none => (stops, m)
  for stop in stops do stop.cancel

/-- Where a run is written down, if it is. -/
abbrev Recorder (es : List Sig) := Option (Std.Mutex (Array (Trace.Entry es)))

/-- Do `act` and write down what it did, in one step as far as the trace can
tell. -/
def Recorder.during {β : Type} (rec : Recorder es) (act : IO β) (event : β → Trace.Event es) : IO β :=
  match rec with
  | none => act
  | some log => log.atomically do
    let b ← act
    modify (·.push (.did (event b)))
    pure b

def Recorder.note (rec : Recorder es) (e : Trace.Event es) : IO Unit := rec.during (pure ()) fun _ => e

/-- Perform fiber `i`'s operation `u` of another effect, and write down when
it began and when it was done. If it throws, because the fiber was stopped,
only the beginning is there. -/
def Recorder.around (rec : Recorder es) (i : Nat) (u : Union es) (act : IO (Union.Ret es u)) : IO (Union.Ret es u) :=
  match rec with
  | none => act
  | some log => do
    log.atomically (modify (·.push (.began i)))
    let x ← act
    log.atomically (modify (·.push (.did (.other i u x))))
    pure x

mutual

/-- Start fiber `id` on a thread of its own, so that a blocking call in one
fiber does not starve the others. -/
partial def start [Remove Async es es'] (ex : Exec es') (rec : Recorder es') (ctx : Ctx) (id parent : Nat) (children : Children)
    (x : Pending es α) : IO Unit := do
  let stop ← ctx.enter id parent
  let t ← IO.asTask (prio := .dedicated) do
    let _ ← Interrupt.running stop (runFiber ex rec ctx id stop x)
    ctx.fibers.modify (·.erase id)
  -- For code that asks `IO.checkCanceled`: cancel the task with the token.
  let _ ← IO.mapTask (sync := true) (fun _ => IO.cancel t) (← stop.wait)
  ctx.fibers.modify fun m => m.alter id (·.map ({ · with task := some t }))
  children.modify (t :: ·)

/-- Run one fiber, `self`, whose stop token is `stop`, then the finalizers it
has left and the fibers it forked. `none` means the fiber ended with `done`
or was interrupted. -/
partial def runFiber [Remove Async es es'] (ex : Exec es') (rec : Recorder es') (ctx : Ctx) (self : Nat)
    (stop : Std.CancellationToken) (x : Pending es α) : IO (Option α) := do
  let children ← IO.mkRef []
  let fins ← IO.mkRef []
  let mut r ← try pure (Except.ok (← perform ex rec ctx self stop children fins x))
    catch e =>
      -- What an operation cut short throws is not a failure.
      if ← stop.isCancelled then pure (Except.ok none) else pure (Except.error e)
  let left ← fins.get
  -- From the inside out: first the fibers it started, whose finalizers may need
  -- what this one's clean up, and a finalizer that was running when it stopped.
  unless left.isEmpty do try awaitTasks children catch e => r := .error e
  for fin in left do
    let id ← ctx.fresh
    rec.note (.finalize self id)
    start ex rec ctx id id children fin
    -- One at a time, newest first; a defect in one does not stop the rest.
    try awaitTasks children catch e => r := .error e
  awaitTasks children
  rec.note (.ended self)
  IO.ofExcept r

/-- Perform a fiber's operations, one by one, until it ends. Before each it
checks whether the fiber was stopped, except before a `guard`, which belongs
to the operation just performed. -/
partial def perform [r : Remove Async es es'] (ex : Exec es') (rec : Recorder es') (ctx : Ctx) (self : Nat)
    (stop : Std.CancellationToken) (children : Children) (fins : IO.Ref (List (Pending es α))) :
    Pending es α → IO (Option α)
  | .pure a => pure (some a)
  | .suspend u k => do
    let go := perform ex rec ctx self stop children fins
    match r.view u with
    | .hit .guard h => do
      fins.modify (k (cast h.symm true) :: ·)
      rec.note (.op self .guard)
      go (k (cast h.symm false))
    | .hit o h => do
      if ← stop.isCancelled then return none
      match o, h with
      | .guard, h => go (k (cast h.symm false))
      | .fork, h => do
        let id ← ctx.fresh
        rec.note (.op self .fork id)
        start ex rec ctx id self children (k (cast h.symm true))
        go (k (cast h.symm false))
      | .spawn, h => do
        let id ← ctx.fresh
        rec.note (.op self .spawn id)
        start ex rec ctx id self children (k (cast h.symm (true, id)))
        go (k (cast h.symm (false, id)))
      | .yield, h => do IO.sleep 0; rec.note (.op self .yield); go (k (cast h.symm ()))
      | .sleep ms, h => do Interrupt.sleep ms; rec.note (.op self (.sleep ms)); go (k (cast h.symm ()))
      | .now, h => do
        let t ← rec.during IO.monoMsNow fun t => .op self .now t
        go (k (cast h.symm t))
      | .done, _ => pure none
      | .awaitAll, h => do awaitTasks children; rec.note (.op self .awaitAll); go (k (cast h.symm ()))
      | .join ids, h => do ctx.join ids; rec.note (.op self (.join ids)); go (k (cast h.symm ()))
      | .interrupt ids, h => do
        rec.during (ctx.interrupt ids) fun _ => .op self (.interrupt ids)
        go (k (cast h.symm ()))
      | .release, h => do
        let id ← ctx.fresh
        rec.note (.op self .release id)
        if let some fin ← fins.modifyGet fun fs => (fs.head?, fs.drop 1) then
          start ex rec ctx id id children fin
        go (k (cast h.symm id))
    | .miss u' h => do
      if ← stop.isCancelled then return none
      let x ← rec.around self u' (ex u')
      go (k (cast h.symm x))

end

private def runWith [Remove Async es es'] (ex : Exec es') (rec : Recorder es') (x : Pending es α) : IO (Option α) := do
  let ctx ← Ctx.new
  let stop ← ctx.enter 0 0
  Interrupt.running stop (runFiber ex rec ctx 0 stop x)

/-- Run `x` as the main fiber on real tasks, performing the other effects
with `ex`. Returns when every fiber has ended, with the main fiber's result. -/
def run [Remove Async es es'] (ex : Exec es') (x : Pending es α) : IO (Option α) := runWith ex none x

/-- `run`, and what every fiber did. `Trace.linearize` turns it into a trace
that the model allows, if there is one. -/
def runTraced [Remove Async es es'] (ex : Exec es') (x : Pending es α) :
    IO (Option α × List (Trace.Entry es')) := do
  let log ← Std.Mutex.new #[]
  let r ← runWith ex (some log) x
  pure (r, (← log.atomically get).toList)

end Runtime
end Ele
