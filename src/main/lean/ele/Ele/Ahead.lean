import Ele.Row
import Ele.Interrupt

/-!
# Ahead: starting slow work before its result is asked for

A program that will need some values soon, from a drive or a network, says so
with a *hint*, goes on, and asks for them later. In between, other threads get
them. `Ahead κ β` does that for any action `κ → IO β`.

* A hint starts a task for each key it names, unless one is there. At most `cap`
  results are kept, begun or done. When there is no room, the oldest is dropped,
  and not begun if no thread has started on it. With `cap = 0` hints do nothing.
* `get k` takes the result of `k`'s task, and waits for it if need be. If no thread
  has started on it, `get` does the work itself: waking a thread can take longer
  than a short read. If there is no task, or it failed, `get` does the work, so an
  error is always that of the caller's own attempt.
* Each result is handed out once, so a value is as fresh as its hint. Call
  `forget` when the value behind a key changes.

Any number of threads may use one `Ahead`. A fiber that is interrupted stops
waiting (`Ele.Interrupt`).

**As an effect.** A program written with `Fetch κ β` (`Fetch.hint`, `Fetch.get`)
does not know who answers. `Fetch.run` answers from any function and ignores hints,
`Ahead.io` works ahead. `run_hint` says that hints change nothing but the time.

`push_size` proves the bound on what is kept. That a task and `get` never both do
the work rests on `IO.Ref` being atomic, and is tested.
-/

namespace Ele

/-! ## In `IO` -/

/-- A piece of work that is being done, or is done and waiting to be asked for.
Whoever sets `claimed` first does the work, the task or a `get`. The task returns
`none` if it was not the first. -/
structure Ahead.Job (κ β : Type) where
  key : κ
  claimed : IO.Ref Bool
  task : Task (Except IO.Error (Option β))

/-- What has happened so far. -/
structure Ahead.Counts where
  /-- Values asked for. -/
  gets : Nat := 0
  /-- Of these: a hint had come before, and the value was already there. -/
  ready : Nat := 0
  /-- A hint had come, and `get` waited for the rest of the work. -/
  waited : Nat := 0
  /-- A hint had come, but no thread had started, so `get` did the work. -/
  taken : Nat := 0
  /-- Jobs that hints started. -/
  started : Nat := 0
  /-- Of these: dropped before anyone asked for them. -/
  dropped : Nat := 0
  deriving Repr, Inhabited, BEq

/-- The jobs, the oldest first. -/
structure Ahead.State (κ β : Type) where
  jobs : Array (Ahead.Job κ β) := #[]
  counts : Ahead.Counts := {}

/-- `act`, with up to `cap` of its results got ahead of time. -/
structure Ahead (κ β : Type) where
  act : κ → IO β
  cap : Nat
  state : IO.Ref (Ahead.State κ β)

namespace Ahead
variable {κ β : Type}

/-- Add a job. If there is no room the oldest goes, and is returned. -/
def State.push (cap : Nat) (s : State κ β) (j : Job κ β) : Option (Job κ β) × State κ β :=
  let full := cap ≤ s.jobs.size
  let old := if full then s.jobs[0]? else none
  (old, { jobs := (if full then s.jobs.eraseIdxIfInBounds 0 else s.jobs).push j
          counts := { s.counts with
            started := s.counts.started + 1, dropped := s.counts.dropped + (if full then 1 else 0) } })

/-- **At most `cap` results are kept.** -/
theorem push_size {cap : Nat} (h0 : 0 < cap) {s : State κ β} (h : s.jobs.size ≤ cap) (j : Job κ β) :
    (s.push cap j).2.jobs.size ≤ cap := by
  simp only [State.push, Array.size_push]
  split
  · unfold Array.eraseIdxIfInBounds; split
    · simp only [Array.size_eraseIdx]; omega
    · omega
  · omega

/-- Take out the job for a key. -/
def State.take [BEq κ] (s : State κ β) (k : κ) : Option (Job κ β) × State κ β :=
  match s.jobs.findIdx? (·.key == k) with
  | some i => (s.jobs[i]?, { s with jobs := s.jobs.eraseIdxIfInBounds i })
  | none => (none, s)

theorem take_size [BEq κ] (s : State κ β) (k : κ) : (s.take k).2.jobs.size ≤ s.jobs.size := by
  unfold State.take
  split
  · unfold Array.eraseIdxIfInBounds; split <;> simp
  · exact Nat.le_refl _

def new (cap : Nat) (act : κ → IO β) : BaseIO (Ahead κ β) := return { act, cap, state := ← IO.mkRef {} }

/-- True for the first caller only. -/
private def claim (r : IO.Ref Bool) : BaseIO Bool := r.modifyGet fun was => (!was, true)

private def count (a : Ahead κ β) (f : Counts → Counts) : BaseIO Unit :=
  a.state.modify fun s => { s with counts := f s.counts }

/-- Start on the values for `ks`, in that order. Returns at once. -/
def hint [BEq κ] (a : Ahead κ β) (ks : List κ) : BaseIO Unit := do
  if a.cap = 0 then return
  for k in ks do
    unless (← a.state.get).jobs.any (·.key == k) do
      let claimed ← IO.mkRef false
      let task ← IO.asTask do if ← claim claimed then some <$> a.act k else pure none
      -- What is dropped need not be done, if no thread has started.
      if let some old ← a.state.modifyGet (·.push a.cap { key := k, claimed, task }) then
        let _ ← claim old.claimed

/-- The value for `k`. -/
def get [BEq κ] (a : Ahead κ β) (k : κ) : IO β := do
  let job ← a.state.modifyGet (·.take k)
  match job with
  | none => a.count (fun c => { c with gets := c.gets + 1 }); a.act k
  | some j =>
    let ready ← IO.hasFinished j.task
    if ← claim j.claimed then
      a.count fun c => { c with gets := c.gets + 1, taken := c.taken + 1 }
      a.act k
    else
      a.count fun c => if ready then { c with gets := c.gets + 1, ready := c.ready + 1 }
        else { c with gets := c.gets + 1, waited := c.waited + 1 }
      match ← Interrupt.wait j.task with
      | .ok (some b) => pure b
      | _ => a.act k

/-- Drop what was got ahead for `k`, because it has changed. -/
def forget [BEq κ] (a : Ahead κ β) (k : κ) : BaseIO Unit := do
  if let some j ← a.state.modifyGet (·.take k) then let _ ← claim j.claimed

/-- How many results are kept now, begun or done. -/
def size (a : Ahead κ β) : BaseIO Nat := return (← a.state.get).jobs.size

def counts (a : Ahead κ β) : BaseIO Counts := return (← a.state.get).counts

end Ahead

/-! ## As an effect -/

inductive FetchOp (κ : Type) where
  | hint (ks : List κ)
  | get (k : κ)

/-- Values by key, from somewhere slow. -/
abbrev Fetch (κ β : Type) : Sig := { Op := FetchOp κ, Ret := fun | .hint _ => Unit | .get _ => β }

/-- Answer with an `Ahead`, on real threads. -/
def Ahead.io {κ β : Type} [BEq κ] (a : Ahead κ β) : (o : (Fetch κ β).Op) → IO ((Fetch κ β).Ret o)
  | .hint ks => a.hint ks
  | .get k => a.get k

namespace Fetch
variable {κ β α : Type} {es es' : List Sig}

/-- These values will be asked for soon. -/
def hint (β : Type) [Member (Fetch κ β) es] (ks : List κ) : Pending es Unit := send (Fetch κ β) (.hint ks)
def get [Member (Fetch κ β) es] (k : κ) : Pending es β := send (Fetch κ β) (.get k)

/-- Get each value with `f` when it is asked for. -/
def run [Remove (Fetch κ β) es es'] (f : κ → Pending es' β) (x : Pending es α) : Pending es' α :=
  Pending.handleS (e := Fetch κ β) (fun _ a => .pure a)
    (fun _ o k => match o with
      | .hint _ => k () ()
      | .get key => (f key).bind (k ())) () x

/-- **A hint changes nothing**: with it or without, the program is the same. -/
theorem run_hint [Remove (Fetch κ β) es es'] (f : κ → Pending es' β) (ks : List κ) (x : Unit → Pending es α) :
    run f ((hint β ks).bind x) = run f (x ()) :=
  Pending.handleS_send_bind (e := Fetch κ β) () (.hint ks) x _ _

theorem run_get [Remove (Fetch κ β) es es'] (f : κ → Pending es' β) (k : κ) (x : β → Pending es α) :
    run f ((get k).bind x) = (f k).bind fun b => run f (x b) :=
  Pending.handleS_send_bind (e := Fetch κ β) () (.get k) x _ _

end Fetch
end Ele
