import Ele.Row

/-!
# Abort: typed errors

Kyo's `Abort[E]`. A computation that can fail with an error of type `ε` has
`Abort ε` in its row, so the error type is part of its type. Several error
types can be pending at once (`Abort ParseError`, `Abort HttpError`, ...),
each handled where it makes sense.

Failing never returns, so the operation's result type is `Empty`: there is no
value to give the continuation.

| Operation | Row before | Row after | Kyo |
|---|---|---|---|
| `fail e` | has `Abort ε` | same | `Abort.fail` |
| `run ε x` | has `Abort ε` | without it | `Abort.run` |
| `recover h x` | has `Abort ε` | without it | `Abort.recover` |
| `tryCatch x h` | has `Abort ε` | same | `Abort.catching` (sort of) |
| `mapError f x` | has `Abort ε` | `Abort ε'` instead | `Abort.run` + `Abort.fail` |

`Pending es` is also a `MonadExceptOf ε` for every `Abort ε` in its row, so
Lean's own `throw`, `throwThe`, `try ... catch` and `tryCatchThe` work too.
-/

namespace Ele

inductive AbortOp (ε : Type) where
  | fail : ε → AbortOp ε

abbrev Abort (ε : Type) : Sig := { Op := AbortOp ε, Ret := fun _ => Empty }

namespace Abort
variable {ε ε' α β : Type} {es es' : List Sig}

/-- Fail with error `e`. -/
def fail [Member (Abort ε) es] (e : ε) : Pending es α :=
  (send (Abort ε) (.fail e)).bind (fun x => Empty.elim x)

/-- Lift an `Except` into the row: its error becomes a typed failure. -/
def get [Member (Abort ε) es] : Except ε α → Pending es α
  | .ok a    => .pure a
  | .error e => fail e

/-- Handle errors of type `ε`, wherever `Abort ε` is in the row, turning them
into a value. The error type is given explicitly, as in Kyo's `Abort.run[E]`. -/
def run (ε : Type) [Remove (Abort ε) es es'] (x : Pending es α) : Pending es' (Except ε α) :=
  x.handle (e := Abort ε) (fun a => .pure (.ok a)) (fun (o : AbortOp ε) _ => match o with | .fail e => .pure (.error e))

/-- Handle errors of type `ε` with `h`, removing `Abort ε` from the row. -/
def recover [Remove (Abort ε) es es'] (h : ε → Pending es' α) (x : Pending es α) : Pending es' α :=
  x.handle (e := Abort ε) .pure (fun (o : AbortOp ε) _ => match o with | .fail e => h e)

/-- Catch errors of type `ε` with `h`, keeping `Abort ε` in the row, so the
handler may fail again. This is `MonadExcept.tryCatch`. -/
def tryCatch [Remove (Abort ε) es es'] (x : Pending es α) (h : ε → Pending es α) : Pending es α :=
  (Pending.weaken (e := Abort ε) (run ε x)).bind fun
    | .ok a    => .pure a
    | .error e => h e

/-- Change the error type: errors of type `ε` become errors of type `ε'`. -/
def mapError [Remove (Abort ε) es es'] [Member (Abort ε') es'] (f : ε → ε')
    (x : Pending es α) : Pending es' α :=
  recover (fun e => fail (f e)) x

/-- Lift an `Option`: `none` becomes the failure `e`. -/
def fromOption [Member (Abort ε) es] (e : ε) : Option α → Pending es α
  | some a => .pure a
  | none   => fail e

/-- Try `x`; if it fails with an `ε` error, run `y` instead. `y` may fail
again, so `Abort ε` stays in the row. ZIO's `orElse`, and the base of a
fallback cascade (one provider, then another). The error type is named,
as in `run ε`. -/
def orElse (ε : Type) [Remove (Abort ε) es es'] (x : Pending es α) (y : Pending es α) : Pending es α :=
  tryCatch (ε := ε) x (fun _ => y)

/-- Handle both outcomes at once, removing `Abort ε`: ZIO's `fold`. -/
def fold [Remove (Abort ε) es es'] (onError : ε → β) (onOk : α → β) (x : Pending es α) :
    Pending es' β :=
  (run ε x).bind fun
    | .ok a    => .pure (onOk a)
    | .error e => .pure (onError e)

/-- Handle every `ε` error with `h`: ZIO's `catchAll`, the same as
`recover`. -/
abbrev catchAll [Remove (Abort ε) es es'] (h : ε → Pending es' α) (x : Pending es α) :
    Pending es' α :=
  recover h x

/-- Keep a result only if it passes `p`; otherwise fail with `e a`: ZIO's
`filterOrFail`. -/
def filter [Member (Abort ε) es] (p : α → Bool) (e : α → ε) (x : Pending es α) : Pending es α :=
  x.bind fun a => if p a then .pure a else fail (e a)

set_option synthInstance.checkSynthOrder false in
/-- `ε` is only a semi-output of `MonadExceptOf`, so Lean cannot prove in
advance that it is known when the instance is used; with several `Abort`s in
the row, name the error type with `throwThe ε` / `tryCatchThe ε`. -/
instance [Remove (Abort ε) es es'] : MonadExceptOf ε (Pending es) where
  throw    := fail
  tryCatch := tryCatch

/-! ## Laws

These hold for any row containing `Abort ε`, not only when it is at the head:
the coherence between raising (`Member`) and handling (`Remove`) is what
makes them provable. -/

section Laws
variable [r : Remove (Abort ε) es es']

private theorem handle_fail {γ : Type} (e : ε) (k : α → Pending es β)
    (ret : β → Pending es' γ)
    (op : (o : (Abort ε).Op) → ((Abort ε).Ret o → Pending es' γ) → Pending es' γ) :
    ((fail e : Pending es α).bind k).handle ret op = op (.fail e) (fun x => Empty.elim x) := by
  simp only [fail, send, Pending.bind, Pending.handle, Member.inj, r.view_inj]
  congr 1; funext x; exact Empty.elim x

/-- A failure discards the rest of the computation. -/
theorem run_fail_bind (e : ε) (k : α → Pending es β) :
    run ε ((fail e : Pending es α).bind k) = .pure (.error e) :=
  handle_fail e k _ _

/-- A computation that does not fail succeeds. -/
theorem run_pure (a : α) : run ε (.pure a : Pending es α) = .pure (.ok a) := rfl

/-- `recover` hands a failure to the handler. -/
theorem recover_fail (h : ε → Pending es' α) (e : ε) :
    recover h (fail e : Pending es α) = h e := by
  have := handle_fail (es := es) e (fun a => (Pending.pure a : Pending es α)) Pending.pure
    (fun (o : AbortOp ε) _ => match o with | .fail e => h e)
  simpa [recover, Pending.bind_pure] using this

/-- `tryCatch` hands a failure to the handler. -/
theorem tryCatch_fail (h : ε → Pending es α) (e : ε) :
    tryCatch (fail e : Pending es α) h = h e := by
  have := run_fail_bind (es := es) (α := α) e .pure
  simp only [Pending.bind_pure] at this
  simp only [tryCatch, this]
  rfl

/-- A failure absorbs whatever was to follow it. -/
theorem fail_bind (e : ε) (k : α → Pending es β) :
    (fail e : Pending es α).bind k = fail e := by
  simp only [fail, Pending.bind_assoc]
  congr 1; funext x; exact Empty.elim x

/-- `tryCatch` hands a failure to the handler, discarding what followed it. -/
theorem tryCatch_fail_bind (h : ε → Pending es β) (e : ε) (k : α → Pending es β) :
    tryCatch ((fail e : Pending es α).bind k) h = h e := by
  rw [fail_bind]; exact tryCatch_fail h e

/-- `tryCatch` leaves a success alone. -/
theorem tryCatch_pure (h : ε → Pending es α) (a : α) :
    tryCatch (.pure a : Pending es α) h = .pure a := rfl

/-- `mapError` changes the error and nothing else. -/
theorem mapError_fail [Member (Abort ε') es'] (f : ε → ε') (e : ε) :
    mapError f (fail e : Pending es α) = fail (f e) :=
  recover_fail _ e

/-- `orElse` runs the fallback when the first computation fails. -/
theorem orElse_fail (e : ε) (y : Pending es α) : orElse ε (fail e : Pending es α) y = y :=
  tryCatch_fail _ e

/-- `orElse` keeps a success. -/
theorem orElse_pure (a : α) (y : Pending es α) : orElse ε (.pure a : Pending es α) y = .pure a := rfl

/-- `fold` of a failure is the error branch. -/
theorem fold_fail {β : Type} (f : ε → β) (g : α → β) (e : ε) :
    fold f g (fail e : Pending es α) = .pure (f e) := by
  have := run_fail_bind (es := es) (α := α) e .pure
  simp only [Pending.bind_pure] at this
  simp only [fold, this]; rfl

/-- `fold` of a success is the success branch. -/
theorem fold_pure {β : Type} (f : ε → β) (g : α → β) (a : α) :
    fold f g (.pure a : Pending es α) = .pure (g a) := rfl

/-- `filter` fails exactly when the predicate does. -/
theorem filter_pure (p : α → Bool) (e : α → ε) (a : α) :
    filter p e (.pure a : Pending es α) = if p a then .pure a else fail (e a) := rfl

end Laws
end Abort
end Ele
