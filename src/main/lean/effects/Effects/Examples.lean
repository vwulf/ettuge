import Effects.Abort
import Effects.Env
import Effects.Var

/-!
# A program with three effects

The row lists the effects still to handle. Handlers peel them off from the
front, so the order of `run`s follows the order of the row.
-/

namespace Effects.Examples
open Effects

/-- Count one step, failing if the count passes the configured limit. -/
def step : Pending [Env Nat, Var Nat, Abort String] Nat := do
  let limit ← Env.get
  Var.update (· + 1)
  let n ← Var.get
  if n > limit then Abort.fail s!"count {n} over limit {limit}"
  pure n

def runStep (limit start : Nat) : Except String (Nat × Nat) :=
  step |> Env.run limit |> Var.run start |> Abort.run |> Pending.run

#guard runStep 5 0 matches .ok (1, 1)
#guard runStep 5 5 matches .error "count 6 over limit 5"

end Effects.Examples
