import Effects.Core

/-!
# Abort: typed failure

Kyo's `Abort[E]`. Failing never returns, so the operation's result type is
`Empty`: there is no value to give the continuation.
-/

namespace Effects

inductive AbortOp (ε : Type) where
  | fail : ε → AbortOp ε

abbrev Abort (ε : Type) : Sig := { Op := AbortOp ε, Ret := fun _ => Empty }

namespace Abort
variable {ε α β : Type} {es : List Sig}

def fail [Member (Abort ε) es] (e : ε) : Pending es α :=
  (send (Abort ε) (.fail e)).bind (fun x => Empty.elim x)

/-- Handle the failure at the head of the row, turning it into a value. -/
def run : Pending (Abort ε :: es) α → Pending es (Except ε α)
  | .pure a                   => .pure (.ok a)
  | .suspend (.inl (.fail e)) _ => .pure (.error e)
  | .suspend (.inr u) k       => .suspend u (fun r => run (k r))

/-- Law: a failure discards the rest of the computation. -/
theorem run_fail_bind (e : ε) (k : α → Pending (Abort ε :: es) β) :
    run ((fail e : Pending (Abort ε :: es) α).bind k) = .pure (.error e) := rfl

/-- Law: a computation that does not fail succeeds. -/
theorem run_pure (a : α) :
    run (.pure a : Pending (Abort ε :: es) α) = .pure (.ok a) := rfl

end Abort
end Effects
