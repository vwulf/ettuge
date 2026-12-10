import Effects.Core

/-!
# Var: mutable state

Kyo's `Var[S]`, Haskell's `State`. The operations return different types
(`get` returns the state, `set` returns nothing), which is why an effect's
return type is a function of the operation.
-/

namespace Effects

inductive VarOp (σ : Type) where
  | get : VarOp σ
  | set : σ → VarOp σ

abbrev Var (σ : Type) : Sig :=
  { Op := VarOp σ, Ret := fun | .get => σ | .set _ => Unit }

namespace Var
variable {σ α : Type} {es : List Sig}

def get [Member (Var σ) es] : Pending es σ := send (Var σ) .get
def set [Member (Var σ) es] (s : σ) : Pending es Unit := send (Var σ) (.set s)

def update [Member (Var σ) es] (f : σ → σ) : Pending es Unit :=
  (get (σ := σ)).bind (fun s => set (f s))

/-- Handle the state at the head of the row, starting from `s`;
returns the final state with the result. -/
def run (s : σ) : Pending (Var σ :: es) α → Pending es (σ × α)
  | .pure a                       => .pure (s, a)
  | .suspend (.inl .get) k        => run s (k s)
  | .suspend (.inl (.set s')) k   => run s' (k ())
  | .suspend (.inr u) k           => .suspend u (fun r => run s (k r))

/-- Law (observed through `run`): get after set returns what was set. -/
theorem run_set_get (s t : σ) (k : σ → Pending (Var σ :: es) α) :
    run s ((set t).bind (fun _ => (get (σ := σ)).bind k)) = run t (k t) := rfl

end Var
end Effects
