import Ele.Trace
import Ele.Chan
import Ele.Clock
import Ele.Files
import Ele.Http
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
| `httpRule` | requests and streams give what a server with known answers sends: whole lines, all bytes in order, and an error where it breaks off |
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

/-! ## Http -/

/-- How a server ends an answer. -/
inductive Ending where
  | whole
  /-- The connection breaks after the body so far. -/
  | cut
  /-- Nothing more comes, and the connection stays open. -/
  | stall
  deriving DecidableEq, Repr

/-- What a server does with a request: nothing but close the connection, or
send a status, headers and a body, and end it in some way. -/
structure Answer where
  response : Option Http.Response
  ending   : Ending := .whole

/-- A stream that is open: the bytes not yet read, how it ends, and whether it
was read by lines (`next`) or by chunks (`read`), which do not mix. -/
structure Stream where
  rest   : List UInt8
  ending : Ending
  lines  : Option Bool := none

structure Web where
  open_ : List (Nat × Stream) := []
  /-- Every number given to a stream so far. -/
  used  : List Nat := []

/-- A failure put there by `Http.faultyIO`: it says so, and changes nothing. -/
def injected : HttpError → Bool
  | .transport m | .status _ m _ => m.startsWith "injected"

/-- Whether the response is the one the server sent. There may be more headers
than the model knows of. -/
def sameResponse (sent : Http.Response) (status : Nat) (body : String) (headers : List (String × String)) : Bool :=
  status == sent.status && body == Lines.decode sent.body.toUTF8 && sent.headers.all headers.contains

/-- The first line of `bs` and the rest, if it has a line feed. -/
def firstLine (bs : List UInt8) : Option (String × List UInt8) :=
  match bs.span (· != 10) with
  | (l, _ :: rest) =>
    let l := if l.getLast? = some 13 then l.dropLast else l
    some (Lines.decode ⟨l.toArray⟩, rest)
  | (_, []) => none

/-- The real `Http` handler against a server that answers a request `r` with
`f r`. -/
def httpRule (f : Http.Request → Answer) (w : Web) (_ : Nat) (o o' : Http.Op) (x : Http.Ret o') : Option (Web × Http.Ret o) :=
  let put (id : Nat) (s : Stream) : Web := { w with open_ := (id, s) :: w.open_.filter (·.1 != id) }
  match o, o', x with
  -- The recorded request is the same value, so only the answer is compared.
  | .send r, .send _, x =>
    let a := f r
    let good : Bool := match x, a.response with
      | .ok y, some sent => a.ending == .whole && sameResponse sent y.status y.body y.headers
      | .error (.transport m), sent => injected (.transport m) || sent.isNone || a.ending == .cut
      | .error e, _ => injected e
      | .ok _, none => false
    if good then some (w, x) else none
  | .openStream r, .openStream _, x =>
    let a := f r
    match x, a.response with
    | .ok y, some sent =>
      if Http.ok sent.status ∧ y.status = sent.status ∧ sent.headers.all y.headers.contains ∧ !w.used.contains y.stream.id then
        some ({ open_ := (y.stream.id, { rest := sent.body.toUTF8.toList, ending := a.ending }) :: w.open_,
                used := y.stream.id :: w.used }, x)
      else none
    | .error (.status c b h), some sent =>
      if injected (.status c b h) ∨ (!Http.ok sent.status ∧ a.ending = .whole ∧ sameResponse sent c b h) then some (w, x) else none
    | .error (.transport m), sent =>
      if injected (.transport m) ∨ sent.isNone ∨ a.ending = .cut then some (w, x) else none
    | .error (.status c b h), none => if injected (.status c b h) then some (w, x) else none
    | .ok _, none => none
  | .next s, .next t, x =>
    if s.id != t.id then none else
    if (match x with | .error e => injected e | _ => false) then some (w, x) else
    match w.open_.lookup s.id with
    | none => if x matches .ok none then some (w, x) else none
    | some st =>
      if st.lines = some false then none else
      match firstLine st.rest, st.ending, x with
      | some (l, rest), _, .ok (some got) => if got == l then some (put s.id { st with rest, lines := some true }, x) else none
      -- The last line may lack its line feed; what comes before a break is not known to be a line.
      | none, .whole, .ok (some got) =>
        if !st.rest.isEmpty ∧ got == (firstLine (st.rest ++ [10])).elim "" (·.1) then some (put s.id { st with rest := [], lines := some true }, x) else none
      | none, .whole, .ok none => if st.rest.isEmpty then some (w, x) else none
      | none, .cut, .error (.transport _) => some (w, x)
      | _, _, _ => none
  | .read s, .read t, x =>
    if s.id != t.id then none else
    if (match x with | .error e => injected e | _ => false) then some (w, x) else
    match w.open_.lookup s.id with
    | none => if x matches .ok none then some (w, x) else none
    | some st =>
      if st.lines = some true then none else
      match x with
      | .ok (some b) =>
        if b.size > 0 ∧ b.toList.isPrefixOf st.rest then
          some (put s.id { st with rest := st.rest.drop b.size, lines := some false }, x) else none
      | .ok none => if st.rest.isEmpty ∧ st.ending = .whole then some (w, x) else none
      | .error (.transport _) => if st.rest.isEmpty ∧ st.ending = .cut then some (w, x) else none
      | .error _ => none
  | .close s, .close t, _ =>
    if s.id = t.id then some ({ w with open_ := w.open_.filter (·.1 != s.id) }, ()) else none
  | _, _, _ => none

end Ele.Trace
