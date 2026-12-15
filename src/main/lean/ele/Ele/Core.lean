/-!
# The pending-effect type

Kyo writes a computation as `A < S`: a value of type `A` with effects `S`
still to be handled. Here it is `Pending es α`, where `es` is the list of
effects still pending.

This is the reference model: every definition is total and structurally
recursive, so laws can be proved by `rfl` or induction. Performance is not a
goal at this stage.
-/

namespace Ele

/-- An effect: its operations, and what each operation returns.

Giving the return type as a function of the operation (rather than an effect
as a type constructor `F : Type → Type`) keeps `Pending` in `Type`. -/
structure Sig where
  Op  : Type
  Ret : Op → Type

/-- An operation from one of the effects in the row `es`: the operation of the
first effect (`.inl`), or an operation from the rest of the row (`.inr`).

This is computed from the row by recursion rather than defined as an inductive
indexed by the row. An inductive would have to store `e : Sig` in its
constructors, which would push it (and then `Pending`) up to `Type 1`. -/
def Union : List Sig → Type
  | []      => Empty
  | e :: es => e.Op ⊕ Union es

/-- What the operation returns. -/
def Union.Ret : (es : List Sig) → Union es → Type
  | [],      u      => nomatch u
  | e :: _,  .inl o => e.Ret o
  | _ :: es, .inr u => Union.Ret es u

/-- A computation returning `α`, with effects `es` still pending.

Either it has finished (`pure`), or it is suspended on an operation together
with the continuation that receives the operation's result. -/
inductive Pending (es : List Sig) (α : Type) : Type where
  | pure    : α → Pending es α
  | suspend : (u : Union es) → (Union.Ret es u → Pending es α) → Pending es α

namespace Pending
variable {es : List Sig} {α β γ : Type}

/-- Sequencing. Structural recursion through the continuation, so no `partial`. -/
def bind : Pending es α → (α → Pending es β) → Pending es β
  | .pure a,      f => f a
  | .suspend u k, f => .suspend u (fun r => bind (k r) f)

instance : Monad (Pending es) where
  pure := .pure
  bind := Pending.bind

@[simp] theorem pure_bind (a : α) (f : α → Pending es β) :
    (Pending.pure a).bind f = f a := rfl

theorem bind_pure (x : Pending es α) : x.bind Pending.pure = x := by
  induction x with
  | pure a => rfl
  | suspend u k ih =>
    simp only [Pending.bind]
    congr 1; funext r; exact ih r

theorem bind_assoc (x : Pending es α) (f : α → Pending es β) (g : β → Pending es γ) :
    (x.bind f).bind g = x.bind (fun a => (f a).bind g) := by
  induction x with
  | pure a => rfl
  | suspend u k ih =>
    simp only [Pending.bind]
    congr 1; funext r; exact ih r

instance : LawfulMonad (Pending es) := LawfulMonad.mk'
  (id_map := fun x => bind_pure x)
  (pure_bind := fun a f => rfl)
  (bind_assoc := fun x f g => bind_assoc x f g)

/-- Widening by one effect. Kyo gets this from subtyping; here it is a function. -/
def lift {e : Sig} : Pending es α → Pending (e :: es) α
  | .pure a      => .pure a
  | .suspend u k => .suspend (.inr u) (fun r => lift (k r))

/-- A computation with no effects left is just a value. -/
def run : Pending [] α → α
  | .pure a => a
  | .suspend u _ => Empty.elim u

end Pending

/-- Evidence that effect `e` occurs in the row `es`. Its instances come from
`Remove` (in `Ele.Row`), so raising and handling an effect agree. -/
class Member (e : Sig) (es : List Sig) where
  inj : e.Op → Union es
  ret : ∀ o, Union.Ret es (inj o) = e.Ret o

/-- Perform one operation of effect `e`. -/
def send (e : Sig) {es : List Sig} [m : Member e es] (o : e.Op) : Pending es (e.Ret o) :=
  .suspend (m.inj o) (fun r => .pure (cast (m.ret o) r))

/-- `All P x`: every way `x` can finish, whatever its operations answer,
ends in a value satisfying `P`. This is how a law about a handler's result
is stated when other effects are still pending: they may answer anything, and
the law must hold on every branch. -/
inductive Pending.All {es : List Sig} {α : Type} (P : α → Prop) : Pending es α → Prop where
  | pure {a : α} : P a → Pending.All P (.pure a)
  | suspend {u : Union es} {k : Union.Ret es u → Pending es α} :
      (∀ r, Pending.All P (k r)) → Pending.All P (.suspend u k)

/-- `All` through `bind`: if `x` always ends in `Q`, and `f` turns any value
in `Q` into a computation that always ends in `P`, so does `x.bind f`. -/
theorem Pending.All.bind {es : List Sig} {α β : Type} {Q : α → Prop} {P : β → Prop}
    {x : Pending es α} {f : α → Pending es β}
    (hx : Pending.All Q x) (hf : ∀ a, Q a → Pending.All P (f a)) : Pending.All P (x.bind f) := by
  induction hx with
  | pure h => exact hf _ h
  | suspend _ ih => exact .suspend ih

end Ele
