import Effects.Core

/-!
# Env: a read-only environment

Kyo's `Env[R]`, Haskell's `Reader`.
-/

namespace Effects

inductive EnvOp (ρ : Type) where
  | ask : EnvOp ρ

abbrev Env (ρ : Type) : Sig := { Op := EnvOp ρ, Ret := fun _ => ρ }

namespace Env
variable {ρ α β : Type} {es : List Sig}

def get [Member (Env ρ) es] : Pending es ρ :=
  send (Env ρ) .ask

/-- Handle the environment at the head of the row by supplying `r`. -/
def run (r : ρ) : Pending (Env ρ :: es) α → Pending es α
  | .pure a                 => .pure a
  | .suspend (.inl .ask) k  => run r (k r)
  | .suspend (.inr u) k     => .suspend u (fun x => run r (k x))

/-- Law: reading the environment yields the value it was run with. -/
theorem run_get_bind (r : ρ) (f : ρ → Pending (Env ρ :: es) α) :
    run r ((get (ρ := ρ)).bind f) = run r (f r) := rfl

/-- Law: running is a monad morphism, so it can be pushed through `bind`. -/
theorem run_bind (r : ρ) (x : Pending (Env ρ :: es) α) (f : α → Pending (Env ρ :: es) β) :
    run r (x.bind f) = (run r x).bind (fun a => run r (f a)) := by
  induction x with
  | pure a => rfl
  | suspend u k ih =>
    match u with
    | .inl .ask => exact ih r
    | .inr u =>
      simp only [Pending.bind, run]
      congr 1; funext x; exact ih x

end Env
end Effects
