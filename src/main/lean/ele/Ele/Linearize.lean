import Ele.Trace

/-!
# Linearize: from what was seen of a run to a trace

An operation on a channel, a file or a shared variable takes time, and on
threads such operations overlap. What can be seen of one is when it began and
when it was done; it took effect somewhere in between. So the runtime writes
down both (`Entry`), and holds no lock while the operation runs, which would
hide a handler that is not atomic, and would not let a `recv` wait for a
`send`.

`linearize` looks for a moment for each operation, between its two marks, such
that the model allows the whole. That is Herlihy and Wing's *linearizability*,
and the search is Wing and Gong's: an operation takes effect as late as it can,
and earlier only when another one needs it to.

The search need not be trusted for the laws: what it returns replays
(`linearize_replays`), so every law of `Ele.TraceLaws` holds for it. That it
keeps every operation between its marks is by construction, and not proved.

Finding an order can take exponential time. `steps` bounds the work; a search
that runs out says `unknown`, not `refused`.
-/

namespace Ele.Trace

/-- What the runtime writes down. -/
inductive Entry (es : List Sig) where
  /-- Fiber `i` begins an operation of another effect than `Async`. -/
  | began (i : Nat)
  /-- An event. For another effect's operation: it is done by now. -/
  | did (e : Event es)

instance {es : List Sig} : ToString (Entry es) where
  toString
    | .began i => s!"{i}: begins another effect"
    | .did e => toString e

/-- What was found. -/
inductive Verdict (es : List Sig) where
  /-- A trace that the model allows. -/
  | found (tr : List (Event es))
  /-- There is none. This many entries, from the start, could be explained. -/
  | refused (upTo : Nat)
  /-- The search was given up. -/
  | unknown

def Verdict.trace {es : List Sig} : Verdict es → Option (List (Event es))
  | .found tr => some tr
  | _ => none

namespace Linearize
variable {es es' : List Sig} {α : Type}

/-- An entry, with each operation's two marks matched up by a number. -/
inductive Item (es : List Sig) where
  | opens (n : Nat) (e : Event es)
  | closes (n : Nat)
  | at_ (e : Event es)
  /-- It began and was cut short: it must have had no effect. -/
  | nothing

/-- Find the end of the operation that fiber `i` just began: it is the next
thing the fiber did, if that is an operation. -/
def finish (i : Nat) : List (Entry es) → Option (Event es)
  | [] => none
  | .began j :: rest => if i = j then none else finish i rest
  | .did e :: rest => if e.who = i then (match e with | .other .. => some e | _ => none) else finish i rest

/-- `open_` has the number of the operation each fiber is in. -/
def items (n : Nat) (open_ : List (Nat × Nat)) : List (Entry es) → List (Item es)
  | [] => []
  | .began i :: rest => match finish i rest with
    | some e => .opens n e :: items (n + 1) ((i, n) :: open_) rest
    | none => .nothing :: items n open_ rest
  | .did e :: rest => (match e with
    | .other i _ _ => match open_.lookup i with
      | some k => .closes k
      | none => .at_ e
    | e => .at_ e) :: items n open_ rest

/-- What the search keeps count of. -/
structure Count where
  steps : Nat
  /-- The fewest items left at any point. -/
  least : Nat

/-- Look for a trace from the state `s`. `begun` are the operations that have
begun and not taken effect yet. Each call takes an item off the list or an
operation off `begun`, so `fuel` need not be more than twice the items. -/
def search [Remove Async es es'] (R : Rules es') :
    (fuel : Nat) → State es α R.World → (begun : List (Nat × Event es')) → List (Item es') → StateM Count (Option (List (Event es')))
  | 0, _, _, _ => pure none
  | fuel + 1, s, begun, todo => do
    let c ← get
    if c.steps = 0 then return none
    set { steps := c.steps - 1, least := min c.least todo.length : Count }
    match todo with
    | [] => return some []
    | .nothing :: rest => search R fuel s begun rest
    | .opens n e :: rest => search R fuel s (begun ++ [(n, e)]) rest
    | .at_ e :: rest => match step R s e with
      | none => return none
      | some s' => return (← search R fuel s' begun rest).map (e :: ·)
    | .closes n :: rest =>
      match begun.find? (·.1 == n) with
      | none => search R fuel s begun rest
      | some me =>
        -- It has to take effect now. Perhaps others have to do so first.
        for (k, e) in me :: begun.filter (·.1 != n) do
          if let some s' := step R s e then
            if let some tr ← search R fuel s' (begun.filter (·.1 != k)) (if k = n then rest else todo) then
              return some (e :: tr)
        return none

end Linearize

/-- Look for a trace of the program `x` that explains the log of a run, in at
most `steps` steps. -/
def linearize {es es' : List Sig} {α : Type} [Remove Async es es'] (R : Rules es') (x : Pending es α) (log : List (Entry es'))
    (steps : Nat := 200000) : Verdict es' :=
  let todo := Linearize.items 0 [] log
  let (r, c) := (Linearize.search R (2 * todo.length + 1) (start R x) [] todo).run { steps, least := todo.length }
  match r with
  | some tr => if (replay R x tr).isSome then .found tr else .refused 0
  | none => if c.steps = 0 then .unknown else .refused (todo.length - c.least)

/-- **What is found replays**, so the laws of `Ele.TraceLaws` hold for it. -/
theorem linearize_replays {es es' : List Sig} {α : Type} [Remove Async es es'] {R : Rules es'} {x : Pending es α}
    {log : List (Entry es')} {steps : Nat} {tr : List (Event es')} (h : linearize R x log steps = .found tr) :
    ∃ s, replay R x tr = some s := by
  unfold linearize at h
  simp only at h
  split at h
  split at h
  · next tr' _ =>
    by_cases hr : (replay R x tr').isSome = true
    · rw [ite_eq_left hr] at h; cases h; exact Option.isSome_iff_exists.1 hr
    · rw [ite_eq_right hr] at h; cases h
  · split at h <;> simp at h

end Ele.Trace
