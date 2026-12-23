import Ele.Async
import Ele.Emit
import Ele.Var

/-!
# Trace: what a real run did, checked against a model

The laws in `Ele.Async` are about the pure scheduler, which runs fibers in
one fixed order. The runtime (`Ele.Runtime`) runs them on threads, in an
order nobody chose. This module is the bridge. It has three parts.

1. **A trace.** The runtime can write down what each fiber did, one `Event`
   at a time, with the answers it got (`Runtime.runTraced`, `Ele.Linearize`).
2. **A model of every schedule.** `step` says what each event may do to the
   state of the run. It leaves open who moves next, which is what the
   threads decide, and is strict about the rest: what the program asked for,
   which answers are possible, who must have ended first. `replay` runs the
   *program* along a trace. It gives `none` at the first event the model does
   not allow.
3. **Laws about every trace that replays** (`Ele.TraceLaws`). They hold for any schedule, so
   when a real run's trace replays, they hold for that run.

| Law | What it says |
|---|---|
| `stopped_quiet` | an interrupted fiber finishes at most the operation it was in |
| `ended_silent` | a fiber that has ended does nothing more |
| `joined_ended` | when `join ids` returns, the fibers `ids` have ended |
| `ended_children` | when a fiber has ended, so have the fibers it started |
| `finalizers_once` | in a complete run every registered finalizer was started exactly once |
| `finalizers_inside_out` | the finalizer of a body that is over starts when all that the fiber started has ended |
| `final_completes` | a finalizer is never cut short |
| `sleep_long` | a sleep lasts at least as long as it was asked to |

## What this does not say

The laws are proved; that a *given* run replays is checked, run by run. That
the runtime can only produce traces that replay is tested (`ele-props`), not
proved: its threads, `IO.Ref`s and stop tokens are outside Lean's logic. The
recorder is trusted too. Operations of other effects may overlap in time, and
`Ele.Linearize` looks for an order of them that the rules allow. Nor does this file prove that the pure scheduler's own runs
are among those the model allows.

## One step of grace

A fiber looks at its stop token before each operation. If it is interrupted
just after the look, it still performs that one operation. So an interrupted
fiber is first `asked` to stop, and may do one more thing; after that it is
`halted`. A `guard` belongs to the operation before it and is always allowed
(see `Ele.Async`), so that no finalizer is lost.
-/

namespace Ele.Trace

/-- One thing that a fiber did, in a program whose effects other than `Async`
are `es`. -/
inductive Event (es : List Sig) where
  /-- Fiber `i` finished the operation `o`. `x` is the id of the fiber it
  started (`fork`, `spawn`, `release`), or the time it read (`now`). -/
  | op (i : Nat) (o : AsyncOp) (x : Nat := 0)
  /-- Fiber `i` performed `u`, another effect's operation, and got `x`. -/
  | other (i : Nat) (u : Union es) (x : Union.Ret es u)
  /-- The body of fiber `i` is over, and its newest finalizer starts as fiber
  `j`. -/
  | finalize (i j : Nat)
  /-- Fiber `i` has ended, and all that it started. -/
  | ended (i : Nat)

/-- The fiber that did it. -/
def Event.who {es : List Sig} : Event es → Nat
  | .op i _ _ | .other i _ _ | .finalize i _ | .ended i => i

/-! ## Rules for the other effects -/

/-- What the model knows about the effects `es`: a state, and whether in that
state the operation `u` that fiber `i` asked for may be the `v` that was
recorded, with that answer. If so, the next state and the answer. The rules
for the effects that the runtime can perform are in `Ele.TraceRules`. -/
structure Rules (es : List Sig) where
  World : Type
  init  : World
  step  : World → (i : Nat) → (u v : Union es) → Union.Ret es v → Option (World × Union.Ret es u)

namespace Rules

def nil : Rules [] := { World := Unit, init := (), step := fun _ _ u => nomatch u }

/-- Effect `e` follows `rule`, from the state `s`; the others follow `t`. -/
def cons {e : Sig} {es : List Sig} {σ : Type} (s : σ)
    (rule : σ → (i : Nat) → (o o' : e.Op) → e.Ret o' → Option (σ × e.Ret o)) (t : Rules es) : Rules (e :: es) where
  World := σ × t.World
  init := (s, t.init)
  step
    | (s, w), i, .inl o, .inl o', x => (rule s i o o' x).map fun (s, y) => ((s, w), y)
    | (s, w), i, .inr u, .inr v, x => (t.step w i u v x).map fun (w, y) => ((s, w), y)
    | _, _, _, _, _ => none

end Rules

/-- One state for all fibers: a `get` answers what the last change left. -/
def varRule {σ : Type} [BEq σ] : σ → (i : Nat) → (o o' : (Var σ).Op) → (Var σ).Ret o' → Option (σ × (Var σ).Ret o)
  | s, _, .get, .get, x => if x == s then some (s, s) else none
  | _, _, .set a, .set b, _ => if a == b then some (a, ()) else none
  | s, _, .update f, .update _, _ => some (f s, ())
  | s, _, .updateGet f, .updateGet _, x => if x == f s then some (f s, f s) else none
  | _, _, _, _, _ => none

/-- What is recorded as emitted is what the program emitted. The state is
everything emitted so far, newest first. -/
def emitRule {ω : Type} [BEq ω] :
    List ω → (i : Nat) → (o o' : (Emit ω).Op) → (Emit ω).Ret o' → Option (List ω × (Emit ω).Ret o)
  | ws, _, .emit a, .emit b, _ => if a == b then some (a :: ws, ()) else none

/-! ## The state of a run -/

/-- Whether a fiber was interrupted: no; yes, and it may still finish the
operation it was in; or yes, and it did. -/
inductive Stop where
  | no | asked | halted
  deriving DecidableEq, Repr

structure Fiber (es : List Sig) (α : Type) where
  /-- Whose interruption stops it too. A finalizer's is itself. -/
  parent  : Nat
  /-- The fiber that waits for it before it ends itself. -/
  under   : Nat
  /-- What is left of it. -/
  comp    : Pending es α
  /-- No clock it reads from now on can say less. -/
  clock   : Nat := 0
  /-- Its finalizers, newest first. -/
  fins    : List (Pending es α) := []
  stop    : Stop := .no
  /-- It is a finalizer, so it cannot be interrupted. -/
  final   : Bool := false
  /-- Its body is over, and its finalizers are being run. -/
  closing : Bool := false
  ended   : Bool := false

structure State (es : List Sig) (α : Type) (World : Type) where
  fibers : Nat → Option (Fiber es α)
  /-- Every fiber ever started, with its parent. -/
  tree   : List (Nat × Nat)
  world  : World

variable {es es' : List Sig} {α : Type}

/-! ## One event -/

/-- Whether the fiber may do `o` next. -/
def Fiber.may (f : Fiber es α) (o : AsyncOp) : Bool :=
  !f.closing && !f.ended && (o == .guard || f.stop != .halted)

/-- The operation it was in when it was asked to stop is now finished. -/
def Fiber.tick (f : Fiber es α) : Fiber es α :=
  { f with stop := if f.stop = .no then .no else .halted }

/-- Interrupt it: `s` says how much it may still do. -/
def Fiber.mark (s : Stop) (f : Fiber es α) : Fiber es α :=
  if f.final || f.ended || f.stop == .halted then f else { f with stop := s }

/-- Whether its body is over: it finished, or it was interrupted. A `guard`
that comes next has to be registered first. -/
def Fiber.over [r : Remove Async es es'] (f : Fiber es α) : Bool :=
  match f.comp with
  | .pure _ => true
  | .suspend u _ => match r.view u with
    | .hit .done _ => true
    | .hit .guard _ => false
    | _ => f.stop != .no

/-- What an event does, seen from the fiber that did it: what is left of it,
the fiber it started, and the state of the other effects. -/
structure Move (es : List Sig) (α World : Type) where
  me    : Fiber es α
  child : Option (Nat × Fiber es α) := none
  world : World

/-- Fiber `i`, now `f`, finishes the `Async` operation `o`, with continuation
`k`. `seen` is the latest clock of the fibers it waited for. -/
def Fiber.act {W : Type} (w : W) (seen i x : Nat) (f : Fiber es α) :
    (o : AsyncOp) → (Async.Ret o → Pending es α) → Option (Move es α W)
  | .fork, k => some
    { me := { f.tick with comp := k false }, world := w,
      child := some (x, { parent := i, under := i, comp := k true, clock := f.clock, stop := f.tick.stop }) }
  | .spawn, k => some
    { me := { f.tick with comp := k (false, x) }, world := w,
      child := some (x, { parent := i, under := i, comp := k (true, x), clock := f.clock, stop := f.tick.stop }) }
  | .yield, k => some { me := { f.tick with comp := k () }, world := w }
  | .done, _ => none
  | .awaitAll, k => some { me := { f.tick with comp := k (), clock := max f.clock seen }, world := w }
  | .sleep ms, k => some { me := { f.tick with comp := k (), clock := f.clock + ms }, world := w }
  | .join _, k => some { me := { f.tick with comp := k (), clock := max f.clock seen }, world := w }
  | .interrupt _, k => some { me := { f.tick with comp := k () }, world := w }
  | .now, k => if f.clock ≤ x then some { me := { f.tick with comp := k x, clock := x }, world := w } else none
  | .guard, k => some { me := { f with comp := k false, fins := k true :: f.fins }, world := w }
  | .release, k => match f.fins with
    | [] => none
    | c :: cs => some
      { me := { f.tick with comp := k x, fins := cs }, world := w,
        child := some (x, { parent := x, under := i, comp := c, clock := f.clock, final := true }) }

/-- What event `e` does to the fiber `f` that did it, if the program allows
it: the fiber must have asked for exactly that. -/
def Fiber.move [r : Remove Async es es'] (R : Rules es') (w : R.World) (seen : Nat) (f : Fiber es α) :
    Event es' → Option (Move es α R.World)
  | .op i o x => match f.comp with
    | .pure _ => none
    | .suspend u k => match r.view u with
      | .miss _ _ => none
      | .hit o' h => if o = o' ∧ f.may o' then f.act w seen i x o' fun y => k (cast h.symm y) else none
  | .other i v x => match f.comp with
    | .pure _ => none
    | .suspend u k => match r.view u with
      | .hit _ _ => none
      | .miss u' h => if f.may .yield then
          (R.step w i u' v x).map fun (w', y) => { me := { f.tick with comp := k (cast h.symm y) }, world := w' }
        else none
  | .finalize i j => if !f.ended && f.over then match f.fins with
      | [] => none
      | c :: cs => some
        { me := { f with fins := cs, closing := true }, world := w,
          child := some (j, { parent := j, under := i, comp := c, clock := f.clock, final := true }) }
    else none
  | .ended _ => if !f.ended && f.over && f.fins.isEmpty then
      some { me := { f with closing := true, ended := true }, world := w } else none

namespace State
variable {W : Type}

/-- Whether fiber `n` has ended, or never was. -/
def gone (s : State es α W) (n : Nat) : Bool := match s.fibers n with
  | some g => g.ended
  | none => true

/-- Whether every fiber that `i` waits for has ended: those it started, and
its finalizers. -/
def settled (s : State es α W) (i : Nat) : Bool := s.tree.all fun (n, _) =>
  n == i || match s.fibers n with
    | some g => g.under != i || g.ended
    | none => true

/-- Who must have ended before this can happen. -/
def allows (s : State es α W) : Event es' → Bool
  | .op _ (.join ids) _ => ids.all s.gone
  | .op i .awaitAll _ | .finalize i _ | .ended i => s.settled i
  | _ => true

/-- The latest clock among the fibers that `e` waited for. -/
def seen (s : State es α W) (e : Event es') : Nat :=
  let clock n := match s.fibers n with | some g => g.clock | none => 0
  match e with
  | .op _ (.join ids) _ => ids.foldl (fun t n => max t (clock n)) 0
  | .op i .awaitAll _ => s.tree.foldl (fun t (n, _) => match s.fibers n with
      | some g => if g.under == i then max t g.clock else t
      | none => t) 0
  | _ => 0

/-- Enter a fiber that was started, if there is one: its id must be new. -/
def enter (s : State es α W) : Option (Nat × Fiber es α) → Option (State es α W)
  | none => some s
  | some (n, g) => match s.fibers n with
    | some _ => none
    | none => some { s with fibers := fun m => if m = n then some g else s.fibers m, tree := (n, g.parent) :: s.tree }

/-- An `interrupt` stops the fibers it names and their descendants, all in
one step. The one that did it has no operation left to finish. -/
def stopping (s : State es α W) : Event es' → State es α W
  | .op i (.interrupt ids) _ =>
    let hit := Async.descendants s.tree ids
    { s with fibers := fun n => (s.fibers n).map fun g =>
        if hit.contains n then g.mark (if n = i then .halted else .asked) else g }
  | _ => s

end State

/-- One event. `none` if the model does not allow it. -/
def step [Remove Async es es'] (R : Rules es') (s : State es α R.World) (e : Event es') :
    Option (State es α R.World) :=
  match s.fibers e.who with
  | none => none
  | some f => if s.allows e then
      match f.move R s.world (s.seen e) e with
      | none => none
      | some m => (State.enter { s with fibers := fun n => if n = e.who then some m.me else s.fibers n, world := m.world }
          m.child).map (·.stopping e)
    else none

/-- The start of a run of `x`: one fiber, 0. -/
def start (R : Rules es') (x : Pending es α) : State es α R.World :=
  { fibers := fun n => if n = 0 then some { parent := 0, under := 0, comp := x } else none,
    tree := [(0, 0)], world := R.init }

/-- Follow a trace from the state `s`. -/
def run [Remove Async es es'] (R : Rules es') : State es α R.World → List (Event es') → Option (State es α R.World)
  | s, [] => some s
  | s, e :: tr => match step R s e with
    | none => none
    | some s' => run R s' tr

/-- Run the program `x` along a trace. -/
def replay [Remove Async es es'] (R : Rules es') (x : Pending es α) (tr : List (Event es')) :
    Option (State es α R.World) :=
  run R (start R x) tr

/-- Every fiber has ended. -/
def State.complete {W : Type} (s : State es α W) : Bool := s.tree.all fun (n, _) => s.gone n

/-- The main fiber's result, if it was not cut short. -/
def State.result {W : Type} (s : State es α W) : Option α := match s.fibers 0 with
  | some { comp := .pure a, .. } => some a
  | _ => none

/-! ## Reading a trace that was refused -/

def opName : AsyncOp → String
  | .fork => "fork" | .yield => "yield" | .done => "done" | .awaitAll => "awaitAll" | .sleep ms => s!"sleep {ms}"
  | .spawn => "spawn" | .join ids => s!"join {ids}" | .interrupt ids => s!"interrupt {ids}" | .now => "now"
  | .guard => "guard" | .release => "release"

instance : ToString (Event es) where
  toString
    | .op i o x => s!"{i}: {opName o}" ++ match o with
      | .fork | .spawn | .release | .now => s!" → {x}"
      | _ => ""
    | .other i _ _ => s!"{i}: another effect"
    | .finalize i j => s!"{i}: finalizer starts as {j}"
    | .ended i => s!"{i}: ended"

/-- How many events, from the start, the model allows. -/
def allowed [Remove Async es es'] (R : Rules es') : State es α R.World → List (Event es') → Nat
  | _, [] => 0
  | s, e :: tr => match step R s e with
    | none => 0
    | some s' => allowed R s' tr + 1

end Ele.Trace
