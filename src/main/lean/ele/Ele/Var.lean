import Ele.Row

/-!
# Var: mutable state

Kyo's `Var[S]`, Haskell's `State`. The operations return different types
(`get` returns the state, `set` returns nothing), which is why an effect's
return type is a function of the operation.
-/

namespace Ele

inductive VarOp (σ : Type) where
  | get : VarOp σ
  | set : σ → VarOp σ
  | update : (σ → σ) → VarOp σ
  /-- Update, and give back the new state, in one atomic step. -/
  | updateGet : (σ → σ) → VarOp σ

abbrev Var (σ : Type) : Sig :=
  { Op := VarOp σ, Ret := fun | .get => σ | .set _ => Unit | .update _ => Unit | .updateGet _ => σ }

namespace Var
variable {σ α : Type} {es es' : List Sig}

def get [Member (Var σ) es] : Pending es σ := send (Var σ) .get
def set [Member (Var σ) es] (s : σ) : Pending es Unit := send (Var σ) (.set s)

/-- Update the state in one step. On the pure scheduler, `get` then `set`
would do, since fibers only switch at `yield`; on real threads it would lose
updates, so `update` is its own operation and the `IO` runner makes it
atomic. -/
def update [Member (Var σ) es] (f : σ → σ) : Pending es Unit := send (Var σ) (.update f)

/-- Update the state and get the new one, in one atomic step (Kyo's
`AtomicRef.updateAndGet`): what a rate limiter or a counter shared by
fibers on real threads needs, since `update` then `get` could see another
fiber's update in between. -/
def updateGet [Member (Var σ) es] (f : σ → σ) : Pending es σ := send (Var σ) (.updateGet f)

/-- Handle the state, wherever `Var σ` is in the row, starting from `s`;
returns the final state with the result. -/
def run [Remove (Var σ) es es'] (s : σ) (x : Pending es α) : Pending es' (σ × α) :=
  Pending.handleS (e := Var σ) (fun s a => .pure (s, a))
    (fun s o k => match o with
      | .get    => k s s
      | .set s' => k s' ()
      | .update f => k (f s) ()
      | .updateGet f => k (f s) (f s))
    s x

/-- Law (observed through `run`): get after set returns what was set. -/
theorem run_set_get [Remove (Var σ) es es'] (s t : σ) (k : σ → Pending es α) :
    run s ((set t).bind (fun _ => (get (σ := σ)).bind k)) = run t (k t) :=
  (Pending.handleS_send_bind (e := Var σ) s (.set t) _ _ _).trans
    (Pending.handleS_send_bind (e := Var σ) t .get k _ _)

/-- Law: setting twice keeps only the second value. -/
theorem run_set_set [Remove (Var σ) es es'] (s t u : σ) (k : Unit → Pending es α) :
    run s ((set t).bind (fun _ => (set u).bind k)) = run u (k ()) :=
  (Pending.handleS_send_bind (e := Var σ) s (.set t) _ _ _).trans
    (Pending.handleS_send_bind (e := Var σ) t (.set u) k _ _)

/-- Law: `update` applies its function to the state. -/
theorem run_update [Remove (Var σ) es es'] (s : σ) (f : σ → σ) (k : Unit → Pending es α) :
    run s ((update f).bind k) = run (f s) (k ()) :=
  Pending.handleS_send_bind (e := Var σ) s (.update f) k _ _

end Var
end Ele
