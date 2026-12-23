import Ele
import Plausible

/-!
# Random programs

`Prog` is a small language of concurrent programs: say something, sleep,
yield, fail, fork, run under a timeout, run with a finalizer. Plausible makes
random ones and shrinks a failing one to a small one; `Prog.run` is the Ele
program it stands for. Everything a program does is an `Event` with the place
in the program that did it and the scheduler's time, so properties are about
the list of events.
-/

namespace EleProps
open Ele Plausible

inductive Prog where
  | say
  | sleep (ms : Nat)
  | yield
  | fail
  | seq (p q : Prog)
  | fork (p : Prog)
  | timeout (ms : Nat) (p : Prog)
  | ensuring (p : Prog)
  deriving Repr, BEq, Inhabited

namespace Prog

/-- Smaller programs to try once one has failed: its parts, and itself with
one part made smaller. -/
def smaller : Prog → List Prog
  | say => []
  | sleep n => if n = 0 then [say] else [say, sleep (n / 2)]
  | yield | fail => [say]
  | seq p q => [p, q] ++ p.smaller.map (seq · q) ++ q.smaller.map (seq p ·)
  | fork p => p :: p.smaller.map fork
  | timeout n p => p :: p.smaller.map (timeout n)
  | ensuring p => p :: p.smaller.map ensuring

instance : Shrinkable Prog := ⟨smaller⟩

/-- A random program. `depth` bounds how deep it nests. -/
def gen : (depth : Nat) → Gen Prog
  | 0 => do
    match (← Gen.choose Nat 0 9 (by omega)).val with
    | 0 => pure yield
    | 1 => pure fail
    | 2 | 3 | 4 | 5 => return sleep (← Gen.choose Nat 0 6 (by omega)).val
    | _ => pure say
  | d + 1 => do
    match (← Gen.choose Nat 0 11 (by omega)).val with
    | 0 => gen 0
    | 1 | 2 => return fork (← gen d)
    | 3 | 4 => return timeout (← Gen.choose Nat 0 12 (by omega)).val (← gen d)
    | 5 | 6 => return ensuring (← gen d)
    | _ => return seq (← gen d) (← gen d)

instance : Arbitrary Prog := ⟨do gen (min 6 (1 + (← Gen.getSize) / 10))⟩

/-- Whether a program has a part that satisfies `f`. -/
def any (f : Prog → Bool) : Prog → Bool
  | p@(seq a b) => f p || a.any f || b.any f
  | p@(fork a) | p@(timeout _ a) | p@(ensuring a) => f p || a.any f
  | p => f p

end Prog

/-- What a program did: `open`/`close` around a finalizer's block, `enter`,
and `done`, `failed` or `late` around a timeout, and `say`. -/
structure Event where
  what : String
  /-- The path from the root of the program to the part that did it. -/
  at_  : String
  time : Nat
  deriving Repr, BEq, Inhabited

abbrev Row := [Async, Slots (Except String Unit), Emit Event, Abort String]

def event (what at_ : String) : Pending Row Unit := do
  let time ← Async.now
  Emit.emit ({ what, at_, time } : Event)

/-- The Ele program a `Prog` stands for. -/
def Prog.run (at_ : String) : Prog → Pending Row Unit
  | say => event "say" at_
  | sleep ms => Async.sleep ms
  | yield => Async.yield
  | fail => Abort.fail at_
  | seq p q => do p.run (at_ ++ "l"); q.run (at_ ++ "r")
  -- A fiber's failure would fail the whole run, so it ends there.
  | fork p => Async.fork (Abort.tryCatch (p.run (at_ ++ "f")) fun (_ : String) => pure ())
  | timeout ms p => do
    event "enter" at_
    let r ← Abort.tryCatch (ε := String)
      (do let r ← Async.timeout String ms (p.run (at_ ++ "t")); pure (if r.isSome then "done" else "late"))
      fun _ => pure "failed"
    event r at_
  | ensuring p => do
    Async.ensuringOn String (do Async.yield; event "close" at_) do event "open" at_; p.run (at_ ++ "e")

/-- The program, with its own failure caught. -/
def Prog.main (p : Prog) : Pending Row Unit := Abort.tryCatch (p.run "") fun (_ : String) => pure ()

/-- Run on the pure scheduler. `none` if it ran out of fuel or failed. -/
def Prog.events (p : Prog) : Option (List Event) :=
  match p.main |> Async.run 200000 |> Var.run ([] : List (Nat × Except String Unit)) |> Emit.run
      |> Abort.run String |> Pending.run with
  | .ok (log, _, some ()) => some log
  | _ => none

/-- Run on the real runtime: threads, and real sleeps. -/
def Prog.eventsIO (p : Prog) : IO (Option (List Event)) := do
  let slots ← IO.mkRef ([] : List (Nat × Except String Unit))
  let log ← IO.mkRef ([] : List Event)
  let emit : (o : (Emit Event).Op) → IO ((Emit Event).Ret o)
    | .emit e => log.modify (e :: ·)
  match ← Runtime.run (Exec.cons (Var.io slots) (Exec.cons emit Exec.nil)) (p.main |> Abort.run String) with
  | some (.ok ()) => return some (← log.get).reverse
  | _ => return none

end EleProps
