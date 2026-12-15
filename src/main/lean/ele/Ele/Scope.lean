import Ele.Abort

/-!
# Scope: finalizers registered anywhere in a block

Kyo's `Resource.ensure` inside `Resource.run`, ZIO's `Scope`. A block
registers finalizers as it goes (`Scope.ensure`); closing the scope
(`Scope.run`) runs them all, newest first, whether the block succeeded or
failed.

## The finalizers' row

A finalizer is a computation, so it has a row. It cannot be the block's own
row: that row contains `Scope`, which would then have to mention itself. So
`Scope fs` carries the row `fs` its finalizers run in, which is also the row
left once the scope is closed.

## Failures and the record of finalizers

A failure discards everything after it, including what a handler further out
would have returned. If the scope were closed first and failures handled
afterwards, the list of finalizers registered before a failure would be lost
with the rest. So `Scope.run ε` first turns `ε` failures into values
(`Abort.run ε`), then closes the scope, so every finalizer registered before a
failure is still known. It reports how the block ended as an `Except ε α`.
-/

namespace Ele

inductive ScopeOp (fs : List Sig) where
  | ensure : Pending fs Unit → ScopeOp fs

/-- A scope whose finalizers run in the row `fs`. -/
abbrev Scope (fs : List Sig) : Sig := { Op := ScopeOp fs, Ret := fun _ => Unit }

namespace Scope
variable {fs es es₁ : List Sig} {ε α β : Type}

/-- Register a finalizer for the enclosing scope. -/
def ensure [Member (Scope fs) es] (fin : Pending fs Unit) : Pending es Unit :=
  send (Scope fs) (.ensure fin)

/-- Run finalizers in list order (the list is kept newest first). -/
def runAll : List (Pending fs Unit) → Pending fs Unit
  | []        => .pure ()
  | f :: rest => f.bind fun _ => runAll rest

/-- Close the scope: run the block with `ε` failures turned into values,
collecting finalizers, then run every finalizer, newest first. The result
says how the block ended. -/
def run (ε : Type) (fs : List Sig) [Remove (Abort ε) es es₁] [Remove (Scope fs) es₁ fs]
    (x : Pending es α) : Pending fs (Except ε α) :=
  Pending.handleS (e := Scope fs)
    (fun fins r => (runAll fins).bind fun _ => .pure r)
    (fun fins o k => match o with | .ensure f => k (f :: fins) ())
    [] (Abort.run ε x)

/-- Register finalizers in list order: the first is registered first, so it
runs last. -/
def ensureAll [Member (Scope fs) es] : List (Pending fs Unit) → Pending es Unit
  | []        => .pure ()
  | f :: rest => (ensure f).bind fun _ => ensureAll rest

/-- Acquire a resource and register its release with the enclosing scope:
Kyo's `Resource.acquireRelease` inside `Resource.run`. The release runs
when the scope closes, newest first, after success or an `ε` failure, and
also when a timeout abandons the rest of the block. -/
def acquire [Member (Scope fs) es] (acq : Pending es α) (release : α → Pending fs Unit) :
    Pending es α :=
  acq.bind fun a => (ensure (release a)).bind fun _ => .pure a

/-! ## Laws

Stated for the row `Scope fs :: Abort ε :: fs`: a block that may register
finalizers and fail, whose finalizers run in what remains. -/

section Laws
variable (fs : List Sig)

/-- On success, the finalizer runs and the block's value is returned. -/
theorem run_ensure_pure (f : Pending fs Unit) (a : α) :
    run ε fs ((ensure f).bind (fun _ => .pure a) : Pending (Scope fs :: Abort ε :: fs) α) =
      f.bind (fun _ => .pure (.ok a)) := by
  show (runAll [f]).bind (fun _ => Pending.pure (Except.ok a : Except ε α)) = _
  simp [runAll, Pending.bind_assoc]

/-- On failure, the finalizer registered before the failure still runs, and
the failure is reported. -/
theorem run_ensure_fail (f : Pending fs Unit) (e : ε) (k : β → Pending (Scope fs :: Abort ε :: fs) α) :
    run ε fs ((ensure f).bind (fun _ => (Abort.fail e).bind k)) = f.bind (fun _ => .pure (.error e)) := by
  show (runAll [f]).bind (fun _ => Pending.pure (Except.error e : Except ε α)) = _
  simp [runAll, Pending.bind_assoc]

/-- Finalizers run newest first. -/
theorem run_ensure_ensure (f g : Pending fs Unit) (a : α) :
    run ε fs ((ensure f).bind (fun _ => (ensure g).bind (fun _ => .pure a))
      : Pending (Scope fs :: Abort ε :: fs) α) =
      g.bind (fun _ => f.bind (fun _ => .pure (.ok a))) := by
  show (runAll [g, f]).bind (fun _ => Pending.pure (Except.ok a : Except ε α)) = _
  simp [runAll, Pending.bind_assoc]

/-- The scope's state machine, before closing: what `run` does with a block,
given the finalizers registered so far. -/
private abbrev go (ε : Type) (fs : List Sig) (fins : List (Pending fs Unit))
    (x : Pending (Scope fs :: Abort ε :: fs) α) : Pending fs (Except ε α) :=
  Pending.handleS (e := Scope fs)
    (fun fins r => (runAll fins).bind fun _ => .pure r)
    (fun fins o k => match o with | .ensure f => k (f :: fins) ())
    fins (Abort.run ε x)

private theorem go_ensure_bind (fins : List (Pending fs Unit)) (f : Pending fs Unit)
    (k : Unit → Pending (Scope fs :: Abort ε :: fs) α) :
    go ε fs fins ((ensure f).bind k) = go ε fs (f :: fins) (k ()) := rfl

private theorem go_ensureAll_bind (l fins : List (Pending fs Unit))
    (k : Unit → Pending (Scope fs :: Abort ε :: fs) α) :
    go ε fs fins ((ensureAll l).bind k) = go ε fs (l.reverse ++ fins) (k ()) := by
  induction l generalizing fins with
  | nil => rfl
  | cons f rest ih =>
    simp only [ensureAll, Pending.bind_assoc]
    rw [go_ensure_bind, ih]
    simp

private theorem go_pure (fins : List (Pending fs Unit)) (a : α) :
    go ε fs fins (.pure a) = (runAll fins).bind fun _ => .pure (.ok a) := rfl

private theorem go_fail_bind (fins : List (Pending fs Unit)) (e : ε)
    (k : β → Pending (Scope fs :: Abort ε :: fs) α) :
    go ε fs fins ((Abort.fail e).bind k) = (runAll fins).bind fun _ => .pure (.error e) := by
  rw [Abort.fail_bind]; rfl

/-- **Each resource is released exactly once, in reverse order, on
success.** Finalizers registered in the order `l` run once each, in the
order `l.reverse`, then the block's value is returned. -/
theorem run_ensureAll_pure (l : List (Pending fs Unit)) (a : α) :
    run ε fs ((ensureAll l).bind (fun _ => .pure a) : Pending (Scope fs :: Abort ε :: fs) α) =
      (runAll l.reverse).bind (fun _ => .pure (.ok a)) := by
  show go ε fs [] _ = _
  rw [go_ensureAll_bind, go_pure, List.append_nil]

/-- **Each resource is released exactly once, in reverse order, on
failure**, and the failure is reported. -/
theorem run_ensureAll_fail (l : List (Pending fs Unit)) (e : ε)
    (k : β → Pending (Scope fs :: Abort ε :: fs) α) :
    run ε fs ((ensureAll l).bind (fun _ => (Abort.fail e).bind k)) =
      (runAll l.reverse).bind (fun _ => .pure (.error e)) := by
  show go ε fs [] _ = _
  rw [go_ensureAll_bind, go_fail_bind, List.append_nil]

end Laws
end Scope
end Ele
