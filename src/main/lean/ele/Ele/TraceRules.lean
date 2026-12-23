import Ele.Trace
import Ele.Chan
import Ele.Clock
import Ele.Files
import Ele.Random

/-!
# Rules: what the model knows about each real handler

`Ele.Trace.Rules` for the effects that the runtime performs, beside `varRule`
and `emitRule`. Each says which answers are possible, given all that happened
before, so replaying a real run checks the handler that ran against the model.

| Rule | What it checks |
|---|---|
| `clockRule` | time never goes back, for all fibers together; a fiber that slept `ms` reads a time at least `ms` later |
| `randomRule` | a draw is below its bound |
| `chanRule` | a `recv` gets the oldest value sent and not yet received; a `send` finds room |
| `filesRule` | every answer is the one of `Files.Memory.step`, the pure handler, up to the wording of system errors |

Semaphores, rate limiters and retries are programs over these and `Var`, so
they need no rules of their own.
-/

namespace Ele.Trace

/-- The latest time read by anyone, and for each fiber a time that is past. -/
structure Clocks where
  latest : Nat := 0
  past   : List (Nat × Nat) := []

def clockRule : Clocks → (i : Nat) → (o o' : Clock.Op) → Clock.Ret o' → Option (Clocks × Clock.Ret o)
  | c, i, .now, .now, t =>
    if c.latest ≤ t ∧ (c.past.lookup i).getD 0 ≤ t then
      some ({ latest := t, past := (i, t) :: c.past.filter (·.1 != i) }, t)
    else none
  | c, i, .sleep a, .sleep b, _ =>
    if a = b then some ({ c with past := (i, (c.past.lookup i).getD 0 + a) :: c.past.filter (·.1 != i) }, ()) else none
  | _, _, _, _, _ => none

def randomRule : Unit → (i : Nat) → (o o' : Random.Op) → Random.Ret o' → Option (Unit × Random.Ret o)
  | _, _, .nat a, .nat b, x => if a = b ∧ (x < a ∨ x = 0) then some ((), x) else none

/-- Each channel's values, oldest first, and its capacity. A channel of
capacity 0 hands a value over: for the model it holds the value between the
`send` and the `recv`, so one at a time. -/
def chanRule {τ : Type} [BEq τ] : List (List τ × Option Nat) → (i : Nat) → (o o' : (Chan τ).Op) → (Chan τ).Ret o' →
    Option (List (List τ × Option Nat) × (Chan τ).Ret o)
  | cs, _, .make, .make, c => if c.id = cs.length then some (cs ++ [([], none)], c) else none
  | cs, _, .makeBounded a, .makeBounded b, c =>
    if a = b ∧ c.id = cs.length then some (cs ++ [([], some a)], c) else none
  | cs, _, .send c v, .send c' v', _ => match cs[c.id]? with
    | some (vs, cap) =>
      if c.id = c'.id ∧ v == v' ∧ cap.all (vs.length < max · 1) then some (cs.set c.id (vs ++ [v], cap), ()) else none
    | none => none
  | cs, _, .recv c, .recv c', x => match cs[c.id]? with
    | some (v :: vs, cap) => if c.id = c'.id ∧ v == x then some (cs.set c.id (vs, cap), v) else none
    | _ => none
  | _, _, _, _, _ => none

/-- Whether two answers are the same, but for the wording of an error that the
system reported, and the size of a directory, which only a disk has. -/
def sameAnswer {β : Type} (same : β → β → Bool) : Except FilesError β → Except FilesError β → Bool
  | .ok a, .ok b => same a b
  | .error (.io p _), .error (.io q _) => p == q
  | .error e, .error e' => e == e'
  | _, _ => false

def filesRule (m : Files.Memory) (_ : Nat) (o o' : Files.Op) (x : Files.Ret o') : Option (Files.Memory × Files.Ret o) :=
  let (m', y) := m.step o
  match o, o', x, y with
  | .read p, .read q, x, y => if p == q ∧ sameAnswer (· == ·) x y then some (m', x) else none
  | .write p t, .write q u, x, y => if p == q ∧ t == u ∧ sameAnswer (· == ·) x y then some (m', x) else none
  | .list p, .list q, x, y => if p == q ∧ sameAnswer (· == ·) x y then some (m', x) else none
  | .stat p, .stat q, x, y =>
    if p == q ∧ sameAnswer (fun a b => a.map (·.isDir) == b.map (·.isDir) && (a.all (·.isDir) || a == b)) x y then some (m', x) else none
  | .remove p, .remove q, x, y => if p == q ∧ sameAnswer (· == ·) x y then some (m', x) else none
  | .mkdirs p, .mkdirs q, x, y => if p == q ∧ sameAnswer (· == ·) x y then some (m', x) else none
  | _, _, _, _ => none

end Ele.Trace
