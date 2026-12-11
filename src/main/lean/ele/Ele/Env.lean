import Ele.Row

/-!
# Env: a read-only environment

Kyo's `Env[R]`, Haskell's `Reader`.
-/

namespace Ele

inductive EnvOp (ρ : Type) where
  | ask : EnvOp ρ

abbrev Env (ρ : Type) : Sig := { Op := EnvOp ρ, Ret := fun _ => ρ }

namespace Env
variable {ρ α β : Type} {es es' : List Sig}

def get [Member (Env ρ) es] : Pending es ρ :=
  send (Env ρ) .ask

/-- What `Env`'s handler does with an operation: answer `ask` with `r`. -/
def handler (r : ρ) {δ : Type} : (o : (Env ρ).Op) → ((Env ρ).Ret o → Pending es δ) → Pending es δ
  | .ask, k => k r

/-- Handle the environment by supplying `r`, wherever `Env ρ` is in the row. -/
def run [Remove (Env ρ) es es'] (r : ρ) (x : Pending es α) : Pending es' α :=
  x.handle (e := Env ρ) .pure (handler r)

/-- Law: reading the environment yields the value it was run with. -/
theorem run_get_bind [Remove (Env ρ) es es'] (r : ρ) (f : ρ → Pending es α) :
    run r ((get (ρ := ρ)).bind f) = run r (f r) :=
  Pending.handle_send_bind (e := Env ρ) .ask f _ _

/-- Law: running is a monad morphism, so it can be pushed through `bind`.
Follows from fusion (`handle_bind`) and from `Env`'s handler only passing
its continuation along (`handle_bind_ret`). -/
theorem run_bind [Remove (Env ρ) es es'] (r : ρ) (x : Pending es α) (f : α → Pending es β) :
    run r (x.bind f) = (run r x).bind (fun a => run r (f a)) :=
  (Pending.handle_bind (e := Env ρ) x f _ _).trans
    (Pending.handle_bind_ret (e := Env ρ) x .pure (fun a => run r (f a))
      (handler r) (fun o _ _ => by cases o; rfl)).symm

end Env
end Ele
