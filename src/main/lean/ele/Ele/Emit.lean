import Ele.Row

/-!
# Emit: streaming output

Kyo's `Emit[V]`, Haskell's `Writer`. A computation emits values of type `ω`
as it runs; a handler decides what to do with them: collect them (`run`),
act on each one (`runForeach`), or drop them (`runDiscard`).
-/

namespace Ele

inductive EmitOp (ω : Type) where
  | emit : ω → EmitOp ω

abbrev Emit (ω : Type) : Sig := { Op := EmitOp ω, Ret := fun _ => Unit }

namespace Emit
variable {ω α β : Type} {es es' : List Sig}

/-- Emit one value. -/
def emit [Member (Emit ω) es] (w : ω) : Pending es Unit :=
  send (Emit ω) (.emit w)

/-- Collect the emitted values, continuing from `acc` (newest first). -/
def runFrom [Remove (Emit ω) es es'] (acc : List ω) (x : Pending es α) :
    Pending es' (List ω × α) :=
  Pending.handleS (e := Emit ω) (fun acc a => .pure (acc.reverse, a))
    (fun acc o k => match o with | .emit w => k (w :: acc) ())
    acc x

/-- Collect the emitted values, in the order they were emitted. -/
def run [Remove (Emit ω) es es'] (x : Pending es α) : Pending es' (List ω × α) :=
  runFrom [] x

/-- Act on each emitted value as it is emitted. -/
def runForeach [Remove (Emit ω) es es'] (f : ω → Pending es' Unit) (x : Pending es α) :
    Pending es' α :=
  x.handle (e := Emit ω) .pure (fun o k => match o with | .emit w => (f w).bind k)

/-- Drop the emitted values. Nothing else says which `Emit` is meant, so its
type is given explicitly, as with `Abort.run ε`. -/
def runDiscard (ω : Type) [Remove (Emit ω) es es'] (x : Pending es α) : Pending es' α :=
  runForeach (ω := ω) (fun _ => .pure ()) x

/-! ## Laws, for any row containing `Emit ω` -/

/-- Collecting: an emitted value joins the output and the rest continues. -/
theorem runFrom_emit_bind [Remove (Emit ω) es es'] (acc : List ω) (w : ω)
    (k : Unit → Pending es α) :
    runFrom acc ((emit w).bind k) = runFrom (w :: acc) (k ()) :=
  Pending.handleS_send_bind (e := Emit ω) acc (.emit w) k _ _

/-- Acting on each value: the action runs, then the rest. -/
theorem runForeach_emit_bind [Remove (Emit ω) es es'] (f : ω → Pending es' Unit) (w : ω)
    (k : Unit → Pending es α) :
    runForeach f ((emit w).bind k) = (f w).bind (fun _ => runForeach f (k ())) :=
  Pending.handle_send_bind (e := Emit ω) (.emit w) k _ _

end Emit
end Ele
