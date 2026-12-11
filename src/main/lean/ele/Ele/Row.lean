import Ele.Core

/-!
# Handling an effect wherever it sits in the row

`Remove e es es'` says: taking effect `e` out of the row `es` leaves `es'`.
It lets a handler deal with `e` wherever it occurs, which is what Kyo's
`Abort.run[E]` does, instead of only at the head of the row.

An operation of the full row is then either an operation of `e` (a *hit*), or
an operation of the remaining row (a *miss*). Either way the proof `h` records
that its result type is unchanged, so the continuation can be reused.
-/

namespace Ele

/-- Where an operation of `es` lands once `e` is taken out of the row. -/
inductive View (e : Sig) (es es' : List Sig) (u : Union es) : Type where
  | hit  (o : e.Op) (h : Union.Ret es u = e.Ret o)
  | miss (u' : Union es') (h : Union.Ret es u = Union.Ret es' u')

/-- Taking effect `e` out of the row `es` leaves `es'`. Found by instance search. -/
class Remove (e : Sig) (es : List Sig) (es' : outParam (List Sig)) where
  view  : (u : Union es) → View e es es' u
  /-- Inject an operation of `e` into the full row. -/
  inj : e.Op → Union es
  inj_ret : ∀ o, Union.Ret es (inj o) = e.Ret o
  /-- Coherence: an injected operation is seen as a hit. This is what makes
  "raise then catch" laws provable for any row. -/
  view_inj : ∀ o, view (inj o) = .hit o (inj_ret o)
  /-- Put an operation of the remaining row back into the full row. -/
  embed : Union es' → Union es
  embed_ret : ∀ u', Union.Ret es (embed u') = Union.Ret es' u'

instance (priority := high) Remove.head {e : Sig} {es : List Sig} : Remove e (e :: es) es where
  view
    | .inl o => .hit o rfl
    | .inr u => .miss u rfl
  inj := .inl
  inj_ret _ := rfl
  view_inj _ := rfl
  embed := .inr
  embed_ret _ := rfl

instance Remove.tail {e e' : Sig} {es rest : List Sig} [r : Remove e es rest] :
    Remove e (e' :: es) (e' :: rest) where
  view
    | .inl o => .miss (.inl o) rfl
    | .inr u => match r.view u with
      | .hit o h  => .hit o h
      | .miss u' h => .miss (.inr u') h
  inj o := .inr (r.inj o)
  inj_ret o := r.inj_ret o
  view_inj o := by simp only [r.view_inj o]
  embed
    | .inl o  => .inl o
    | .inr u' => .inr (r.embed u')
  embed_ret
    | .inl _  => rfl
    | .inr u' => r.embed_ret u'

/-- Membership comes from removal, so raising and catching use the same
evidence. -/
instance (priority := low) Remove.toMember {e : Sig} {es es' : List Sig} [r : Remove e es es'] :
    Member e es where
  inj := r.inj
  ret := r.inj_ret

namespace Pending
variable {e : Sig} {es es' : List Sig} {α β : Type}

/-- The general handler: interpret effect `e` wherever it is in the row.

`ret` handles a finished value; `op` handles one operation of `e`, given the
continuation (already handled). Everything else passes through unchanged.
Every effect's `run` is an instance of this fold. -/
def handle [r : Remove e es es'] (ret : α → Pending es' β)
    (op : (o : e.Op) → (e.Ret o → Pending es' β) → Pending es' β) :
    Pending es α → Pending es' β
  | .pure a => ret a
  | .suspend u k =>
    match r.view u with
    | .hit o h   => op o (fun x => handle ret op (k (cast h.symm x)))
    | .miss u' h => .suspend u' (fun x => handle ret op (k (cast h.symm x)))

/-- `handle` with a state threaded through it, for effects such as `Var`
whose interpretation depends on what earlier operations did. `op` receives
the current state and a continuation that takes the next state. -/
def handleS [r : Remove e es es'] {σ : Type} (ret : σ → α → Pending es' β)
    (op : σ → (o : e.Op) → (σ → e.Ret o → Pending es' β) → Pending es' β) :
    σ → Pending es α → Pending es' β
  | s, .pure a => ret s a
  | s, .suspend u k =>
    match r.view u with
    | .hit o h   => op s o (fun s' x => handleS ret op s' (k (cast h.symm x)))
    | .miss u' h => .suspend u' (fun x => handleS ret op s (k (cast h.symm x)))

/-- The basic law of handling: sending an operation of `e` and continuing
with `f`, then handling `e`, is the handler applied to that operation. Every
effect's own laws are instances of this. -/
theorem handle_send_bind [r : Remove e es es'] (o : e.Op) (f : e.Ret o → Pending es α)
    (ret : α → Pending es' β) (op : (o : e.Op) → (e.Ret o → Pending es' β) → Pending es' β) :
    ((send e o).bind f).handle ret op = op o (fun x => (f x).handle ret op) := by
  simp [send, Pending.bind, Pending.handle, Member.inj, r.view_inj]

/-- The same law for `handleS`. -/
theorem handleS_send_bind [r : Remove e es es'] {σ : Type} (s : σ) (o : e.Op)
    (f : e.Ret o → Pending es α) (ret : σ → α → Pending es' β)
    (op : σ → (o : e.Op) → (σ → e.Ret o → Pending es' β) → Pending es' β) :
    handleS ret op s ((send e o).bind f) = op s o (fun s' x => handleS ret op s' (f x)) := by
  simp [send, Pending.bind, handleS, Member.inj, r.view_inj]

/-- Fusion: handling a sequenced computation is handling the first part with
a `ret` that handles the rest. -/
theorem handle_bind {γ : Type} [r : Remove e es es'] (x : Pending es α) (f : α → Pending es β)
    (ret : β → Pending es' γ) (op : (o : e.Op) → (e.Ret o → Pending es' γ) → Pending es' γ) :
    (x.bind f).handle ret op = x.handle (fun a => (f a).handle ret op) op := by
  induction x with
  | pure a => rfl
  | suspend u k ih =>
    simp only [Pending.bind, Pending.handle]
    rcases hv : r.view u with ⟨o, h⟩ | ⟨u', h⟩ <;> simp only [ih]

/-- When a handler's operations commute with `bind` (they only pass the
continuation along), handling then sequencing is handling with a sequenced
`ret`. -/
theorem handle_bind_ret {γ : Type} [r : Remove e es es'] (x : Pending es α)
    (ret : α → Pending es' β) (g : β → Pending es' γ)
    (op : {δ : Type} → (o : e.Op) → (e.Ret o → Pending es' δ) → Pending es' δ)
    (hop : ∀ {δ ε : Type} (o : e.Op) (k : e.Ret o → Pending es' δ) (g : δ → Pending es' ε),
      (op o k).bind g = op o (fun x => (k x).bind g)) :
    (x.handle ret op).bind g = x.handle (fun a => (ret a).bind g) op := by
  induction x with
  | pure a => rfl
  | suspend u k ih =>
    simp only [Pending.handle]
    rcases hv : r.view u with ⟨o, h⟩ | ⟨u', h⟩
    · simp only [hop, ih]
    · simp only [Pending.bind, ih]

/-- Put a computation back into the full row: the inverse direction of
`handle`, used to re-raise after catching. -/
def weaken [r : Remove e es es'] : Pending es' α → Pending es α
  | .pure a      => .pure a
  | .suspend u k => .suspend (r.embed u) (fun x => weaken (k (cast (r.embed_ret u) x)))

end Pending
end Ele
