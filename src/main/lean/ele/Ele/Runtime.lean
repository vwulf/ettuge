import Ele.Async
import Ele.Var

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

## Totality

The model is total. The runtime has one `partial` loop, `awaitTasks`, which
waits for tasks that may themselves fork more tasks: this is the runtime
shell, where `IO` makes an unbounded loop harmless to the model's proofs.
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

/-- What every fiber of a run shares: the next fiber id, each fiber's task
and parent, and the fibers that were interrupted. -/
structure Ctx where
  next        : IO.Ref Nat
  tasks       : IO.Ref (List (Nat × Task (Except IO.Error Unit)))
  parents     : IO.Ref (List (Nat × Nat))
  interrupted : IO.Ref (List Nat)

def Ctx.new : IO Ctx := do
  pure { next := ← IO.mkRef 1, tasks := ← IO.mkRef [], parents := ← IO.mkRef [],
         interrupted := ← IO.mkRef [] }

/-- Whether fiber `id`, or one of its ancestors, was interrupted. -/
def Ctx.stopped (ctx : Ctx) (id : Nat) : IO Bool := do
  let gone ← ctx.interrupted.get
  if gone.isEmpty then return false
  let parents ← ctx.parents.get
  -- Walk up at most as many steps as there are fibers.
  let mut cur := id
  for _ in [0:parents.length + 1] do
    if gone.contains cur then return true
    match parents.lookup cur with
    | some p => if p == cur then return false else cur := p
    | none => return false
  return false

/-- Wait for the fibers `ids`. -/
def Ctx.join (ctx : Ctx) (ids : List Nat) : IO Unit := do
  for (i, t) in ← ctx.tasks.get do
    if ids.contains i then
      match ← IO.wait t with
      | .ok _ => pure ()
      | .error e => throw e

/-- Run one fiber, `self`. `none` means the fiber ended with `done`, or was
interrupted: before each operation it checks whether it or an ancestor was. -/
def runFiber [r : Remove Async es es'] (ex : Exec es') (ctx : Ctx) (self : Nat) (children : Children) :
    Pending es α → IO (Option α)
  | .pure a => pure (some a)
  | .suspend u k => do
    if ← ctx.stopped self then return none
    match r.view u with
    | .hit o h =>
      -- Start a child fiber with id `id` running `c`, on its own thread, so
      -- that a blocking call in one fiber does not starve the others.
      let start (id : Nat) (body : Children → IO Unit) : IO Unit := do
        ctx.parents.modify ((id, self) :: ·)
        let mine ← IO.mkRef []
        let t ← IO.asTask (prio := .dedicated) do
          body mine
          awaitTasks mine
        children.modify (t :: ·)
        ctx.tasks.modify ((id, t) :: ·)
      match o, h with
      | .fork, h => do
        let id ← ctx.next.modifyGet fun n => (n, n + 1)
        start id fun mine => do let _ ← runFiber ex ctx id mine (k (cast h.symm true))
        runFiber ex ctx self children (k (cast h.symm false))
      | .spawn, h => do
        let id ← ctx.next.modifyGet fun n => (n, n + 1)
        start id fun mine => do let _ ← runFiber ex ctx id mine (k (cast h.symm (true, id)))
        runFiber ex ctx self children (k (cast h.symm (false, id)))
      | .yield, h    => do IO.sleep 0; runFiber ex ctx self children (k (cast h.symm ()))
      | .sleep ms, h => do IO.sleep ms.toUInt32; runFiber ex ctx self children (k (cast h.symm ()))
      | .done, _     => pure none
      | .awaitAll, h => do awaitTasks children; runFiber ex ctx self children (k (cast h.symm ()))
      | .join ids, h => do ctx.join ids; runFiber ex ctx self children (k (cast h.symm ()))
      | .interrupt ids, h => do
        ctx.interrupted.modify (ids ++ ·)
        runFiber ex ctx self children (k (cast h.symm ()))
    | .miss u' h => do
      let x ← ex u'
      runFiber ex ctx self children (k (cast h.symm x))

/-- Run `x` as the main fiber on real tasks, performing the other effects
with `ex`. Returns when every fiber has ended, with the main fiber's result. -/
def run [Remove Async es es'] (ex : Exec es') (x : Pending es α) : IO (Option α) := do
  let children ← IO.mkRef []
  let ctx ← Ctx.new
  let r ← runFiber ex ctx 0 children x
  awaitTasks children
  pure r

end Runtime
end Ele
