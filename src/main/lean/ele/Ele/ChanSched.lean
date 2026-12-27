import Ele.Moves
import Ele.TraceRules

/-!
# The scheduler with channels is one of the schedules that the model allows

`Chan.run` is `Async.run` with channels: a fiber that finds its channel empty, or
full, is put aside, and the operation that wakes it finishes both fibers' at once.
In the model a channel is one more effect, with the rule `chanRule`: a `recv` gets the
oldest value sent and not yet received, and a `send` finds room. This file proves
that `Chan.run` follows it.

- `chanTraced` is `Chan.run`, made to write down what each fiber did. `chan_run`: it
  has the same result.
- `chan_replays`: its trace replays on the model, with channels under `chanRule`, for
  every program and any fuel. So every law of `Ele.TraceLaws` holds for programs with
  channels too (`chan_finalizers_once` is one).
- `chan_ends`: some fuel is enough for every program.
- `chan_stuck`: a run that gives up is really stuck. Each fiber left waits for another one,
  for a value on a channel that is empty, for room on one that is full, or on a channel
  that was not made when it used it; and no two of them could serve each other.

The proof is the simulation of `Ele.TraceSched`, with the fibers put aside counted
among the queue's. A handoff is two events of the model: when a `send` finds a waiting
`recv`, the value is sent and then received, and when a `recv` finds a waiting `send` on
a full channel, it first makes room. A fiber is put aside with nothing written down:
like a sleep, its operation is finished when it wakes, or never.
-/

namespace Ele.Trace
open Async (Sched descendants busy)

variable {τ : Type} {es es₁ es₂ : List Sig} {α : Type}

/-! ## The rules for a row with channels -/

/-- Channels follow `chanRule`, wherever they are in the row; the other effects
follow `R`. -/
def Rules.chans (τ : Type) [BEq τ] [rc : Remove (Chan τ) es₁ es₂] (R : Rules es₂) : Rules es₁ where
  World := List (List τ × Option Nat) × R.World
  init := ([], R.init)
  step := fun (cs, w) i u v x => match rc.view u, rc.view v with
    | .hit o h, .hit o' h' => (chanRule cs i o o' (cast h' x)).map fun (cs, y) => ((cs, w), cast h.symm y)
    | .miss u' h, .miss v' h' => (R.step w i u' v' (cast h' x)).map fun (w, y) => ((cs, w), cast h.symm y)
    | _, _ => none

/-- At the head of the row, these are the rules that real runs are checked with. -/
theorem chans_cons {τ : Type} [BEq τ] (R : Rules es₂) : Rules.chans τ R = Rules.cons [] (chanRule (τ := τ)) R := by
  unfold Rules.chans Rules.cons
  congr 1
  funext s i u v x
  cases u <;> cases v <;> rfl

/-- Fiber `i` performed `o` on a channel, and got `y`. -/
def talked {τ : Type} [rc : Remove (Chan τ) es₁ es₂] (i : Nat) (o : ChanOp τ) (y : (Chan τ).Ret o) : Event es₁ :=
  .other i (rc.inj o) (cast (rc.inj_ret o).symm y)

theorem chans_step [BEq τ] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {cs cs' : List (List τ × Option Nat)} {w : R.World} {i : Nat}
    {u : Union es₁} {o o' : ChanOp τ} {h : Union.Ret es₁ u = (Chan τ).Ret o} (hv : rc.view u = .hit o h) {y : (Chan τ).Ret o'}
    {z : (Chan τ).Ret o} (hr : chanRule cs i o o' y = some (cs', z)) :
    (Rules.chans τ R).step (cs, w) i u (rc.inj o') (cast (rc.inj_ret o').symm y) = some ((cs', w), cast h.symm z) := by
  simp [Rules.chans, hv, rc.view_inj, hr]

/-! ## The trace of a run with channels -/

/-- What fiber `f`, at the front, and the one that it wakes do, when `f` performs `o`. -/
def talking {τ : Type} [rc : Remove (Chan τ) es₁ es₂] (s : Chan.State es τ α) (f : Async.Fiber es α) : ChanOp τ → List (Event es₁)
  | .make => [talked (τ := τ) f.id .make ⟨s.bufs.length⟩]
  | .makeBounded cap => [talked (τ := τ) f.id (.makeBounded cap) ⟨s.bufs.length⟩]
  | .send c v => match s.bufs[c.id]? with
    | none => []
    | some (buf, cap) => match Chan.takeWaiter c s.waiting with
      | some (w, _) => [talked (τ := τ) f.id (.send c v) (), talked (τ := τ) w.fiber.id (.recv w.chan) v]
      | none => if cap.any (buf.length ≥ ·) then [] else [talked (τ := τ) f.id (.send c v) ()]
  | .recv c => match s.bufs[c.id]? with
    | none => []
    | some (buf, _) => match buf, Chan.takeSender c s.senders with
      | v :: _, some (w, _) => [talked (τ := τ) f.id (.recv c) v, talked (τ := τ) w.fiber.id (.send w.chan w.value) ()]
      | v :: _, none => [talked (τ := τ) f.id (.recv c) v]
      | [], some (w, _) => [talked (τ := τ) w.fiber.id (.send w.chan w.value) (), talked (τ := τ) f.id (.recv c) w.value]
      | [], none => []

/-- `Chan.step`, with the other effects performed by `A`, writing down what each
fiber does. -/
def chanSched [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) :
    Nat → Chan.State es τ α → R.World → List (Event es₁) × Outcome α
  | 0, s, _ => match s.sched.queue with
    | [] => ([], if s.parked.isEmpty then .done s.sched.res else .stuck s.sched.res)
    | _ :: _ => ([], .outOfFuel)
  | n + 1, s, w =>
    match s.sched.queue with
    | [] => ([], if s.parked.isEmpty then .done s.sched.res else .stuck s.sched.res)
    | f :: rest =>
      if f.blocked s.sched.now (s.sched.queue ++ s.parked) then
        match s.sched.pass s.parked with
        | some sched => chanSched A n { s with sched } w
        | none => ([], .stuck s.sched.result)
      else if f.over then
        let (tr, x) := chanSched A n { s with sched := s.sched.close f rest } w
        (closing s.sched f :: tr, x)
      else match f.comp with
        | .pure _ => ([], .outOfFuel)
        | .suspend u k =>
          match ra.view u with
          | .hit o h =>
            let (tr, x) := chanSched A n
              ({ s with sched := (s.sched.act f rest o fun x => k (cast h.symm x)).1 }.unpark (s.sched.act f rest o fun x => k (cast h.symm x)).2) w
            (doing s.sched f o ++ tr, x)
          | .miss u₁ h₁ =>
            match rc.view u₁ with
            | .hit o h₂ =>
              let (tr, x) := chanSched A n (s.act f rest o fun x => k (cast h₁.symm (cast h₂.symm x))) w
              (talking s f o ++ tr, x)
            | .miss u₂ h₂ =>
              match A.ans w u₂ with
              | none => ([], .failed)
              | some (w', y) =>
                let (tr, x) := chanSched A n (s.queue ({ f with comp := k (cast h₁.symm (cast h₂.symm y)) } :: rest)) w'
                (.other f.id u₁ (cast h₂.symm y) :: tr, x)

/-- **`chanSched` is the scheduler**: it ends as `Chan.step` does. -/
theorem chanSched_step [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat) :
    ∀ (s : Chan.State es τ α) (w : R.World), A.run w (Chan.step n s) = (chanSched A n s w).2.back := by
  induction n with
  | zero => intro s w; cases hq : s.sched.queue <;> simp only [Chan.step, chanSched, hq] <;> first | rfl | (split <;> rfl)
  | succ n ih =>
    intro s w
    cases hq : s.sched.queue with
    | nil => simp only [Chan.step, chanSched, hq]; split <;> rfl
    | cons f rest =>
      simp only [Chan.step, chanSched, hq]
      split
      · cases s.sched.pass s.parked with
        | none => rfl
        | some s' => exact ih _ _
      · split
        · exact ih _ _
        · next ho =>
          cases hc : f.comp with
          | pure a => exact absurd (over_pure hc) ho
          | suspend u k =>
            simp only
            cases hv : ra.view u with
            | hit o h => exact ih _ _
            | miss u₁ h₁ =>
              simp only
              cases hv' : rc.view u₁ with
              | hit o h₂ => exact ih _ _
              | miss u₂ h₂ =>
                simp only [Answers.run]
                cases A.ans w u₂ with
                | none => rfl
                | some y => exact ih _ _

/-! ## Fibers put aside -/

theorem interrupt_nil (P : List (Async.Fiber es α)) : P.map (·.interrupt []) = P := by
  simp [Async.Fiber.interrupt]

/-- The queue and those put aside, as one queue. -/
def whole (s : Chan.State es τ α) : Sched es α := { s.sched with queue := s.sched.queue ++ s.parked }

/-- `Sched.act` with more fibers behind does the same, and interrupts those too. -/
theorem act_more (s : Sched es α) (f : Async.Fiber es α) (rest P : List (Async.Fiber es α)) (o : AsyncOp)
    (k : Async.Ret o → Pending es α) :
    ∃ q, (Async.Sched.act { s with queue := s.queue ++ P } f (rest ++ P) o k).1 = { (s.act f rest o k).1 with queue := q } ∧
      q.Perm ((s.act f rest o k).1.queue ++ P.map (·.interrupt (s.act f rest o k).2)) := by
  have p1 : ∀ (a b : Async.Fiber es α), (a :: (rest ++ P) ++ [b]).Perm (a :: rest ++ [b] ++ P) := fun a b => by
    simpa using (List.perm_append_comm (l₁ := P) (l₂ := [b])).append_left rest
  have p2 : ∀ b : Async.Fiber es α, (rest ++ P ++ [b]).Perm (rest ++ [b] ++ P) := fun b => by
    simpa using (List.perm_append_comm (l₁ := P) (l₂ := [b])).append_left rest
  cases o with
  | fork | spawn => exact ⟨_, rfl, by rw [show (s.act f rest _ k).2 = [] from rfl, interrupt_nil]; exact p1 _ _⟩
  | yield => exact ⟨_, rfl, by rw [show (s.act f rest _ k).2 = [] from rfl, interrupt_nil]; exact p2 _⟩
  | sleep ms =>
    cases hw : f.wake <;> simp only [Async.Sched.act, hw, interrupt_nil]
    · exact ⟨_, rfl, p2 _⟩
    · exact ⟨_, rfl, .refl _⟩
  | now | awaitAll | join | guard => exact ⟨_, rfl, by rw [show (s.act f rest _ k).2 = [] from rfl, interrupt_nil]; exact .refl _⟩
  | interrupt ids => exact ⟨_, rfl, by simp [Async.Sched.act]⟩
  | done =>
    simp only [Async.Sched.act, Async.Sched.close, interrupt_nil]
    cases f.fins
    · exact ⟨_, rfl, .refl _⟩
    · exact ⟨_, rfl, p1 _ _⟩
  | release =>
    cases hf : f.fins <;> simp only [Async.Sched.act, hf, interrupt_nil]
    · exact ⟨_, rfl, .refl _⟩
    · exact ⟨_, rfl, .refl _⟩

theorem close_more (s : Sched es α) (f : Async.Fiber es α) (rest P : List (Async.Fiber es α)) :
    ∃ q, Async.Sched.close { s with queue := s.queue ++ P } f (rest ++ P) = { s.close f rest with queue := q } ∧
      q.Perm ((s.close f rest).queue ++ P) := by
  simp only [Async.Sched.close]
  cases f.fins
  · exact ⟨_, rfl, .refl _⟩
  · exact ⟨_, rfl, by simpa using (List.perm_append_comm (l₁ := P) (l₂ := [_])).append_left rest⟩

theorem split_hit (gone : List Nat) (P : List (Async.Fiber es α)) :
    (P.map (·.interrupt gone)).Perm
      ((P.filter fun f => gone.contains f.id && !f.final).map (·.interrupt gone) ++ P.filter fun f => !(gone.contains f.id && !f.final)) := by
  induction P with
  | nil => exact .refl _
  | cons f P ih =>
    by_cases h : (gone.contains f.id && !f.final) = true
    · simp only [List.map_cons, List.filter_cons, h, ite_true, Bool.not_true, Bool.false_eq_true, ite_false, List.cons_append]
      exact ih.cons _
    · have h : (gone.contains f.id && !f.final) = false := by simpa using h
      have hf : f.interrupt gone = f := by simp only [Async.Fiber.interrupt, h, Bool.false_eq_true, ite_false]
      simp only [List.map_cons, List.filter_cons, h, Bool.false_eq_true, ite_false, Bool.not_false, ite_true, hf]
      exact (ih.cons _).trans List.perm_middle.symm

/-- Those that an interruption stops leave their channels. -/
theorem unpark_perm (s : Chan.State es τ α) (gone : List Nat) :
    ∃ q, (s.unpark gone).sched = { s.sched with queue := q } ∧
      (q ++ (s.unpark gone).parked).Perm (s.sched.queue ++ s.parked.map (·.interrupt gone)) := by
  unfold Chan.State.unpark
  split
  · next h =>
    have : gone = [] := by simpa using h
    subst this
    exact ⟨_, rfl, by rw [interrupt_nil]⟩
  · refine ⟨_, rfl, ?_⟩
    have : ∀ p : Async.Fiber es α → Bool, (({ s with
        waiting := s.waiting.filter (p ·.fiber), senders := s.senders.filter (p ·.fiber), lost := s.lost.filter p } : Chan.State es τ α)).parked =
        s.parked.filter p := by
      intro p
      simp [Chan.State.parked, List.filter_append, List.filter_map, Function.comp_def]
    have h2 := this fun f => !(gone.contains f.id && !f.final)
    refine .trans (.of_eq ?_) ((split_hit gone s.parked).symm.append_left _)
    rw [← h2]
    simp [Chan.State.parked]

theorem takeWaiter_some {c : ChanId τ} : ∀ {ws ws' : List (Chan.Waiter es τ α)} {w : Chan.Waiter es τ α},
    Chan.takeWaiter c ws = some (w, ws') → ws.Perm (w :: ws') ∧ w.chan = c
  | [], _, _, h => nomatch h
  | v :: ws, ws', w, h => by
    simp only [Chan.takeWaiter] at h
    split at h
    · next hc => cases h; exact ⟨.refl _, by cases hv : v.chan; cases c; simp_all⟩
    · obtain ⟨⟨w₁, ws₁⟩, h1, h2⟩ := Option.map_eq_some_iff.1 h
      cases h2
      obtain ⟨h3, h4⟩ := takeWaiter_some h1
      exact ⟨(h3.cons _).trans (.swap _ _ _), h4⟩

theorem takeWaiter_none {c : ChanId τ} : ∀ {ws : List (Chan.Waiter es τ α)}, Chan.takeWaiter c ws = none → ∀ w ∈ ws, w.chan.id ≠ c.id
  | [], _ => fun _ h => nomatch h
  | v :: ws, h => by
    simp only [Chan.takeWaiter] at h
    split at h
    · cases h
    · next hc =>
      intro w hw
      rcases List.mem_cons.1 hw with rfl | hw
      · simpa using hc
      · exact takeWaiter_none (Option.map_eq_none_iff.1 h) w hw

theorem takeSender_some {c : ChanId τ} : ∀ {ws ws' : List (Chan.Sender es τ α)} {w : Chan.Sender es τ α},
    Chan.takeSender c ws = some (w, ws') → ws.Perm (w :: ws') ∧ w.chan = c
  | [], _, _, h => nomatch h
  | v :: ws, ws', w, h => by
    simp only [Chan.takeSender] at h
    split at h
    · next hc => cases h; exact ⟨.refl _, by cases hv : v.chan; cases c; simp_all⟩
    · obtain ⟨⟨w₁, ws₁⟩, h1, h2⟩ := Option.map_eq_some_iff.1 h
      cases h2
      obtain ⟨h3, h4⟩ := takeSender_some h1
      exact ⟨(h3.cons _).trans (.swap _ _ _), h4⟩

theorem takeSender_none {c : ChanId τ} : ∀ {ws : List (Chan.Sender es τ α)}, Chan.takeSender c ws = none → ∀ w ∈ ws, w.chan.id ≠ c.id
  | [], _ => fun _ h => nomatch h
  | v :: ws, h => by
    simp only [Chan.takeSender] at h
    split at h
    · cases h
    · next hc =>
      intro w hw
      rcases List.mem_cons.1 hw with rfl | hw
      · simpa using hc
      · exact takeSender_none (Option.map_eq_none_iff.1 h) w hw

/-! ## The simulation -/

/-- What is left of `f` is the channel operation `o`, continued by `k`, and it was not
interrupted. -/
def Asks [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] (f : Async.Fiber es α) (o : ChanOp τ) (k : (Chan τ).Ret o → Pending es α) : Prop :=
  ∃ u k₀ u₁ h₁ h₂, f.comp = .suspend u k₀ ∧ ra.view u = .miss u₁ h₁ ∧ rc.view u₁ = .hit o h₂ ∧
    (k = fun x => k₀ (cast h₁.symm (cast h₂.symm x))) ∧ f.stopped = false

/-- **Who waits, waits for a reason.** What is true of the channels between two steps. -/
structure Waits [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] (s : Chan.State es τ α) : Prop where
  /-- A fiber that waits to receive is at a `recv` on a channel that is empty. -/
  recvs : ∀ w ∈ s.waiting, Asks (es₁ := es₁) (es₂ := es₂) w.fiber (.recv w.chan) w.resume ∧ ∃ cap, s.bufs[w.chan.id]? = some ([], cap)
  /-- One that waits to send is at a `send` on a channel that is full. -/
  sends : ∀ w ∈ s.senders, Asks (es₁ := es₁) (es₂ := es₂) w.fiber (.send w.chan w.value) w.resume ∧
    ∃ buf cap, s.bufs[w.chan.id]? = some (buf, some cap) ∧ cap ≤ buf.length
  /-- One that is lost is at an operation on a channel that was not made. -/
  losts : ∀ f ∈ s.lost, ∃ (o : ChanOp τ) (k : (Chan τ).Ret o → Pending es α), Asks (es₁ := es₁) (es₂ := es₂) f o k
  /-- No channel holds more than its capacity. -/
  room  : ∀ (i : Nat) (buf : List τ) (cap : Nat), s.bufs[i]? = some (buf, some cap) → buf.length ≤ cap
  /-- No two of them could serve each other. -/
  apart : ∀ v ∈ s.waiting, ∀ w ∈ s.senders, v.chan.id ≠ w.chan.id

/-- The scheduler's state `s` and the model's state `t` are the same. -/
structure Fits [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {W : Type} (s : Chan.State es τ α)
    (t : State es α (List (List τ × Option Nat) × W)) : Prop where
  sim   : Sim (whole s) t
  bufs  : t.world.1 = s.bufs
  waits : Waits (es₁ := es₁) (es₂ := es₂) s
  awake : Awake (whole s).queue

/-- `s'` has less work left than `s`, or the same with one fiber more put aside. -/
def Down (s' s : Chan.State es τ α) : Prop :=
  Dec (work (whole s').queue) (work (whole s).queue) ∨
    (work (whole s').queue).Perm (work (whole s).queue) ∧ s'.sched.queue.length < s.sched.queue.length

theorem Awake.perm {q q' : List (Async.Fiber es α)} (h : Awake q) (hp : q'.Perm q) : Awake q' := fun g hg => h g (hp.mem_iff.1 hg)

/-- A fiber performs a channel operation, on the model. -/
theorem Asks.speak [BEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Sched es α}
    {t : State es α (Rules.chans τ R).World} (h : Sim s t) (ha : Awake s.queue) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : (f :: rest).Perm s.queue) {o o' : ChanOp τ} {k : (Chan τ).Ret o → Pending es α} (hf : Asks (es₁ := es₁) (es₂ := es₂) f o k)
    {cs : List (List τ × Option Nat)} {y : (Chan τ).Ret o'} {z : (Chan τ).Ret o} (hr : chanRule t.world.1 f.id o o' y = some (cs, z)) :
    ∃ t', step (Rules.chans τ R) t (talked (τ := τ) f.id o' y) = some t' ∧ Sim { s with queue := { f with comp := k z } :: rest } t' ∧
      t'.world = (cs, t.world.2) ∧ Awake ({ f with comp := k z } :: rest) ∧ Dec (work ({ f with comp := k z } :: rest)) (work s.queue) ∧
      Steps (es₁ := es₁) s { s with queue := { f with comp := k z } :: rest } := by
  obtain ⟨u, k₀, u₁, h₁, h₂, hc, hv, hv', rfl, hst⟩ := hf
  have ho : f.over = false := by simp [Async.Fiber.over, Async.over, hc, hv, hst]
  obtain ⟨t', h3, h4, h5⟩ := (h.move hq (Nat.le_refl _)).perform (R := Rules.chans τ R) rfl ho hc hv (chans_step (w := t.world.2) hv' hr)
  refine ⟨t', h3, h4, h5, ?_, ?_, (Moves.perm _ hq).steps.tail (.say _ rfl ho hc hv)⟩
  · intro g hg
    have ha := ha.perm hq
    rcases List.mem_cons.1 hg with rfl | hg
    · exact ha f List.mem_cons_self
    · exact ha g (List.mem_cons_of_mem _ hg)
  · exact (dec_next (new := []) (f' := { f with comp := k₀ (cast h₁.symm (cast h₂.symm z)) }) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)).perm
      (work_perm hq) (.refl _)

/-! ## One step -/

theorem set_same {β : Type} {l : List β} {i : Nat} {a : β} (h : l[i]? = some a) : l.set i a = l := by
  refine List.ext_getElem? fun j => ?_
  rw [List.getElem?_set]
  split
  · next he => subst he; obtain ⟨hl, -⟩ := List.getElem?_eq_some_iff.1 h; simpa [hl] using h.symm
  · rfl

/-- One channel's buffer changes, and some fibers go on. -/
theorem Waits.set [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {s : Chan.State es τ α} (h : Waits (es₁ := es₁) (es₂ := es₂) s)
    {c : Nat} {buf b : List τ} {cap : Option Nat} (hc : s.bufs[c]? = some (buf, cap)) (hr : ∀ n, cap = some n → b.length ≤ n)
    {ws : List (Chan.Waiter es τ α)} {ss : List (Chan.Sender es τ α)} (hw : ∀ w ∈ ws, w ∈ s.waiting ∧ (w.chan.id = c → b = []))
    (hs : ∀ w ∈ ss, w ∈ s.senders ∧ (w.chan.id = c → buf.length ≤ b.length)) (x : Sched es α) :
    Waits (es₁ := es₁) (es₂ := es₂) (⟨x, ws, ss, s.lost, s.bufs.set c (b, cap)⟩ : Chan.State es τ α) := by
  obtain ⟨hl, -⟩ := List.getElem?_eq_some_iff.1 hc
  have get : ∀ j, (s.bufs.set c (b, cap))[j]? = if c = j then some (b, cap) else s.bufs[j]? := fun j => by
    rw [List.getElem?_set]; split <;> simp_all
  refine ⟨fun w hm => ?_, fun w hm => ?_, h.losts, fun i b' n hi => ?_, fun v hv w hm => h.apart v (hw v hv).1 w (hs w hm).1⟩
  · obtain ⟨h1, h2⟩ := hw w hm
    obtain ⟨h3, cap', h4⟩ := h.recvs w h1
    refine ⟨h3, ?_⟩
    show ∃ cap', (s.bufs.set c (b, cap))[w.chan.id]? = some ([], cap')
    rw [get]
    split
    · next he => exact ⟨cap, by rw [h2 he.symm]⟩
    · exact ⟨cap', h4⟩
  · obtain ⟨h1, h2⟩ := hs w hm
    obtain ⟨h3, b', n, h4, h5⟩ := h.sends w h1
    refine ⟨h3, ?_⟩
    show ∃ b' n, (s.bufs.set c (b, cap))[w.chan.id]? = some (b', some n) ∧ n ≤ b'.length
    rw [get]
    split
    · next he =>
      rw [← he, hc] at h4
      cases h4
      exact ⟨b, n, rfl, Nat.le_trans h5 (h2 he.symm)⟩
    · exact ⟨b', n, h4, h5⟩
  · replace hi : (s.bufs.set c (b, cap))[i]? = some (b', some n) := hi
    rw [get] at hi
    split at hi
    · cases hi; exact hr n rfl
    · exact h.room i b' n hi

/-- A channel is made. -/
theorem Waits.make [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {s : Chan.State es τ α} (h : Waits (es₁ := es₁) (es₂ := es₂) s)
    (cap : Option Nat) (x : Sched es α) :
    Waits (es₁ := es₁) (es₂ := es₂) (⟨x, s.waiting, s.senders, s.lost, s.bufs ++ [([], cap)]⟩ : Chan.State es τ α) := by
  have get : ∀ {j b}, s.bufs[j]? = some b → (s.bufs ++ [([], cap)])[j]? = some b := fun {j b} hj => by
    rw [List.getElem?_append_left (List.getElem?_eq_some_iff.1 hj).1, hj]
  refine ⟨fun w hw => ?_, fun w hw => ?_, h.losts, fun i b n hi => ?_, h.apart⟩
  · obtain ⟨h1, c, h2⟩ := h.recvs w hw; exact ⟨h1, c, get h2⟩
  · obtain ⟨h1, b, n, h2, h3⟩ := h.sends w hw; exact ⟨h1, b, n, get h2, h3⟩
  · replace hi : (s.bufs ++ [([], cap)])[i]? = some (b, some n) := hi
    rw [List.getElem?_append] at hi
    split at hi
    · exact h.room i b n hi
    · rw [List.getElem?_singleton] at hi
      split at hi <;> cases hi
      exact Nat.zero_le _

theorem Waits.unpark [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {s : Chan.State es τ α} (h : Waits (es₁ := es₁) (es₂ := es₂) s)
    (gone : List Nat) : Waits (es₁ := es₁) (es₂ := es₂) (s.unpark gone) := by
  unfold Chan.State.unpark
  split
  · exact h
  · exact ⟨fun w hw => h.recvs w (List.mem_filter.1 hw).1, fun w hw => h.sends w (List.mem_filter.1 hw).1,
      fun f hf => h.losts f (List.mem_filter.1 hf).1, h.room,
      fun v hv w hw => h.apart v (List.mem_filter.1 hv).1 w (List.mem_filter.1 hw).1⟩

/-- `s'` is what the model has after the events `tr`. -/
def Leads [BEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] (R : Rules es₂) (s : Chan.State es τ α)
    (t : State es α (List (List τ × Option Nat) × R.World)) (tr : List (Event es₁)) (s' : Chan.State es τ α) (w : R.World) : Prop :=
  ∃ t' : State es α (List (List τ × Option Nat) × R.World), run (Rules.chans τ R) t tr = some t' ∧ t'.world.2 = w ∧ Fits (es₁ := es₁) (es₂ := es₂) s' t' ∧ Down s' s ∧
    Steps (es₁ := es₁) (whole s) (whole s')

/-- One event, by the first fiber. -/
theorem Fits.one [BEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {o : ChanOp τ} {k : (Chan τ).Ret o → Pending es α} (hf : Asks (es₁ := es₁) (es₂ := es₂) f o k)
    {y : (Chan τ).Ret o} {s' : Chan.State es τ α} (hr : chanRule s.bufs f.id o o y = some (s'.bufs, y))
    (h1 : s'.sched = { s.sched with queue := { f with comp := k y } :: rest }) (h2 : s'.parked = s.parked)
    (hw : Waits (es₁ := es₁) (es₂ := es₂) s') : Leads (es₁ := es₁) R s t [talked f.id o y] s' t.world.2 := by
  have hq' : (f :: (rest ++ s.parked)).Perm (whole s).queue := by simp [whole, hq]
  rw [← h.bufs] at hr
  obtain ⟨t', e1, e2, e3, e4, e5, e6⟩ := hf.speak (R := R) h.sim h.awake hq' hr
  have e : whole s' = { whole s with queue := { f with comp := k y } :: (rest ++ s.parked) } := by simp [whole, h1, h2]
  exact ⟨t', run_one e1, by rw [e3], ⟨by rw [e]; exact e2, by rw [e3], hw, by rw [e]; exact e4⟩, .inl (by rw [e]; exact e5), by rw [e]; exact e6⟩

/-- Two events: `f₁` first, then `f₂`, of which one is the first fiber and the other was
put aside. -/
theorem Fits.two [BEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t)
    {f₁ f₂ : Async.Fiber es α} {o₁ o₂ : ChanOp τ} {k₁ : (Chan τ).Ret o₁ → Pending es α} {k₂ : (Chan τ).Ret o₂ → Pending es α}
    (ha : Asks (es₁ := es₁) (es₂ := es₂) f₁ o₁ k₁) (hb : Asks (es₁ := es₁) (es₂ := es₂) f₂ o₂ k₂)
    {q : List (Async.Fiber es α)} (hp : (f₁ :: f₂ :: q).Perm (whole s).queue)
    {y₁ : (Chan τ).Ret o₁} {y₂ : (Chan τ).Ret o₂} (cs : List (List τ × Option Nat)) {s' : Chan.State es τ α}
    (hr₁ : chanRule s.bufs f₁.id o₁ o₁ y₁ = some (cs, y₁)) (hr₂ : chanRule cs f₂.id o₂ o₂ y₂ = some (s'.bufs, y₂))
    (hs : { s'.sched with queue := s.sched.queue } = s.sched)
    (hp' : (s'.sched.queue ++ s'.parked).Perm ({ f₂ with comp := k₂ y₂ } :: { f₁ with comp := k₁ y₁ } :: q))
    (hw : Waits (es₁ := es₁) (es₂ := es₂) s') :
    Leads (es₁ := es₁) R s t [talked f₁.id o₁ y₁, talked f₂.id o₂ y₂] s' t.world.2 := by
  rw [← h.bufs] at hr₁
  obtain ⟨t₁, e1, e2, e3, e4, e5, e6⟩ := ha.speak (R := R) h.sim h.awake hp hr₁
  have hr₂' : chanRule t₁.world.1 f₂.id o₂ o₂ y₂ = some (s'.bufs, y₂) := by rw [e3]; exact hr₂
  obtain ⟨t₂, d1, d2, d3, d4, d5, d6⟩ := hb.speak (R := R) e2 e4 (List.Perm.swap _ _ q) hr₂'
  have e : whole s' = { whole s with queue := s'.sched.queue ++ s'.parked } := by
    have := congrArg (fun x : Sched es α => { x with queue := s'.sched.queue ++ s'.parked }) hs
    exact this
  refine ⟨t₂, (run_trans [_] [_] (run_one e1)).trans (run_one d1), by rw [d3, e3], ⟨?_, by rw [d3], hw, d4.perm hp'⟩, .inl ?_, ?_⟩
  · rw [e]; exact d2.move hp' (Nat.le_refl _)
  · exact Dec.perm (d5.trans e5) (.refl _) (work_perm hp').symm
  · rw [e]; exact (e6.trans d6).tail (.perm _ hp')

/-- None: the first fiber is put aside. -/
theorem Fits.aside [BEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {s' : Chan.State es τ α} (h1 : s'.sched = { s.sched with queue := rest })
    (h2 : s'.parked.Perm (f :: s.parked)) (h3 : s'.bufs = s.bufs) (hw : Waits (es₁ := es₁) (es₂ := es₂) s') :
    Leads (es₁ := es₁) R s t [] s' t.world.2 := by
  have hq' : (f :: (rest ++ s.parked)).Perm (whole s).queue := by simp [whole, hq]
  have hp : (whole s').queue.Perm (whole s).queue := by
    refine .trans ?_ hq'
    simp only [whole, h1]
    exact (h2.append_left rest).trans List.perm_middle
  have e : whole s' = { whole s with queue := (whole s').queue } := by simp [whole, h1]
  exact ⟨t, rfl, rfl, ⟨by rw [e]; exact h.sim.move hp (Nat.le_refl _), by rw [h3]; exact h.bufs, hw, h.awake.perm hp⟩,
    .inr ⟨work_perm hp, by rw [h1, hq]; exact Nat.lt_succ_self _⟩, by rw [e]; exact (Moves.perm _ hp).steps⟩

/-- A channel that was never made. -/
theorem Fits.lose [BEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {o : ChanOp τ} {k : (Chan τ).Ret o → Pending es α} (hf : Asks (es₁ := es₁) (es₂ := es₂) f o k) :
    Leads (es₁ := es₁) R s t [] { s.queue rest with lost := s.lost ++ [f] } t.world.2 := by
  have hw := h.waits
  refine h.aside hq rfl ?_ rfl ⟨hw.recvs, hw.sends, fun g hg => ?_, hw.room, hw.apart⟩
  · show (s.waiting.map (·.fiber) ++ s.senders.map (·.fiber) ++ (s.lost ++ [f])).Perm _
    rw [← List.append_assoc]
    exact List.perm_append_comm
  · rcases List.mem_append.1 hg with hg | hg
    · exact hw.losts g hg
    · rw [List.mem_singleton.1 hg]; exact ⟨o, k, hf⟩

/-- A `send`, in each case. -/
theorem Fits.send [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {c : ChanId τ} {v : τ} {k : (Chan τ).Ret (.send c v) → Pending es α}
    (hf : Asks (es₁ := es₁) (es₂ := es₂) f (.send c v) k) : Leads (es₁ := es₁) R s t (talking s f (.send c v)) (s.act f rest (.send c v) k) t.world.2 := by
  have hq' : (f :: (rest ++ s.parked)).Perm (whole s).queue := by simp [whole, hq]
  have hw := h.waits
  simp only [talking, Chan.State.act]
  cases hc : s.bufs[c.id]? with
  | none => exact h.lose hq hf
  | some b =>
    obtain ⟨buf, cap⟩ := b
    obtain ⟨hl, -⟩ := List.getElem?_eq_some_iff.1 hc
    simp only
    cases ht : Chan.takeWaiter c s.waiting with
    | some r =>
      obtain ⟨w, ws⟩ := r
      obtain ⟨hp, rfl⟩ := takeWaiter_some ht
      obtain ⟨ha, cap', hc'⟩ := hw.recvs w (hp.mem_iff.2 List.mem_cons_self)
      rw [hc] at hc'; cases hc'
      refine h.two (f₁ := f) (f₂ := w.fiber) (o₁ := .send w.chan v) (o₂ := .recv w.chan) (cs := s.bufs.set w.chan.id ([v], cap)) (k₁ := k) (k₂ := w.resume) (y₁ := ()) (y₂ := v)
        (q := rest ++ (ws.map (·.fiber) ++ s.senders.map (·.fiber) ++ s.lost)) hf ha ?_ ?_ ?_ ?hs ?_ ?_
      case hs => rfl
      · refine .trans ?_ hq'
        refine .cons _ (List.perm_middle.symm.trans (List.Perm.append_left rest ?_))
        exact ((hp.map (·.fiber)).append_right _ |>.append_right _).symm
      · simp only [chanRule, hc]
        simp; cases cap <;> simp; omega
      · simp [chanRule, hl]
        exact set_same hc
      · simp only [Chan.State.queue, Chan.State.parked]
        refine .trans ?_ (.swap _ _ _)
        simp only [List.cons_append, List.append_assoc, List.nil_append]
        exact .cons _ List.perm_middle
      · have := hw.set hc (b := []) (fun _ _ => Nat.zero_le _) (ws := ws) (ss := s.senders)
          (fun w' hm => ⟨hp.mem_iff.2 (List.mem_cons_of_mem _ hm), fun _ => rfl⟩) (fun w' hm => ⟨hm, fun _ => Nat.le_refl _⟩)
        rw [set_same hc] at this
        exact this _
    | none =>
      have hnw := takeWaiter_none ht
      simp only
      split
      · next hfull =>
        cases cap with
        | none => cases hfull
        | some n =>
        have hfull : n ≤ buf.length := by simpa using hfull
        refine h.aside hq rfl ?_ rfl ⟨hw.recvs, fun w hm => ?_, hw.losts, hw.room, fun v' hv w hm => ?_⟩
        · simp only [Chan.State.parked, List.map_append, List.map_cons, List.map_nil, List.append_assoc, Chan.State.queue]
          rw [← List.append_assoc]
          refine .trans List.perm_middle ?_
          simp
        · rcases List.mem_append.1 hm with hm | hm
          · exact hw.sends w hm
          · rw [List.mem_singleton.1 hm]; exact ⟨hf, buf, n, hc, hfull⟩
        · rcases List.mem_append.1 hm with hm | hm
          · exact hw.apart v' hv w hm
          · rw [List.mem_singleton.1 hm]; exact hnw v' hv
      · next hfull =>
        have hlt : ∀ n, cap = some n → buf.length < n := fun n hn => by subst hn; simpa using hfull
        refine h.one hq hf (y := ()) ?_ rfl rfl ?_
        · simp only [chanRule, hc]
          simp
          cases cap with
          | none => rfl
          | some a => have := hlt a rfl; simp; omega
        · refine hw.set hc (fun n hn => ?_) (fun w hm => ⟨hm, fun he => absurd he (hnw w hm)⟩) (fun w hm => ⟨hm, fun _ => by simp⟩) _
          have := hlt n hn; simp; omega

/-- A `recv`, in each case. -/
theorem Fits.recv [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {c : ChanId τ} {k : (Chan τ).Ret (.recv c) → Pending es α}
    (hf : Asks (es₁ := es₁) (es₂ := es₂) f (.recv c) k) : Leads (es₁ := es₁) R s t (talking s f (.recv c)) (s.act f rest (.recv c) k) t.world.2 := by
  have hq' : (f :: (rest ++ s.parked)).Perm (whole s).queue := by simp [whole, hq]
  have hw := h.waits
  simp only [talking, Chan.State.act]
  cases hc : s.bufs[c.id]? with
  | none => exact h.lose hq hf
  | some b =>
    obtain ⟨buf, cap⟩ := b
    obtain ⟨hl, -⟩ := List.getElem?_eq_some_iff.1 hc
    simp only
    cases ht : Chan.takeSender c s.senders with
    | some r =>
      obtain ⟨w, ws⟩ := r
      obtain ⟨hp, rfl⟩ := takeSender_some ht
      obtain ⟨ha, b', n, hc', hn⟩ := hw.sends w (hp.mem_iff.2 List.mem_cons_self)
      rw [hc] at hc'; cases hc'
      have hroom := hw.room _ _ _ hc
      have hnw : ∀ v ∈ s.waiting, v.chan.id ≠ w.chan.id := fun v hv => hw.apart v hv w (hp.mem_iff.2 List.mem_cons_self)
      have hpp : (f :: w.fiber :: (rest ++ (s.waiting.map (·.fiber) ++ ws.map (·.fiber) ++ s.lost))).Perm (whole s).queue := by
        refine .trans ?_ hq'
        refine .cons _ (List.perm_middle.symm.trans (List.Perm.append_left rest ?_))
        refine .trans ?_ ((hp.map (·.fiber)).append_left (s.waiting.map (·.fiber)) |>.append_right s.lost).symm
        simp only [List.map_cons, List.append_assoc, List.cons_append]
        exact List.perm_middle.symm
      cases buf with
      | cons v vs =>
        simp only
        simp only [List.length_cons] at hroom hn
        refine h.two (f₁ := f) (f₂ := w.fiber) (o₁ := .recv w.chan) (o₂ := .send w.chan w.value) (cs := s.bufs.set w.chan.id (vs, some n)) (k₁ := k) (k₂ := w.resume) (y₁ := v) (y₂ := ()) hf ha hpp ?_ ?_ ?hs ?_ ?_
        case hs => rfl
        · simp [chanRule, hc]
        · simp [chanRule, hl]; omega
        · simp only [Chan.State.queue, Chan.State.parked]
          refine .trans ?_ (.swap _ _ _)
          simp only [List.cons_append, List.append_assoc, List.nil_append]
          exact .cons _ List.perm_middle
        · refine hw.set hc (fun m hm => ?_) (fun w' hm => ⟨hm, fun he => absurd he (hnw w' hm)⟩)
            (fun w' hm => ⟨hp.mem_iff.2 (List.mem_cons_of_mem _ hm), fun _ => by simp⟩) _
          cases hm; simpa using hroom
      | nil =>
        simp only
        refine h.two (f₁ := w.fiber) (f₂ := f) (o₁ := .send w.chan w.value) (o₂ := .recv w.chan) (cs := s.bufs.set w.chan.id ([w.value], some n)) (k₁ := w.resume) (k₂ := k) (y₁ := ()) (y₂ := w.value) ha hf
          ((List.Perm.swap _ _ _).trans hpp) ?_ ?_ ?hs ?_ ?_
        case hs => rfl
        · simp [chanRule, hc]
        · simp [chanRule, hl]
          exact set_same hc
        · simp only [Chan.State.queue, Chan.State.parked]
          simp only [List.cons_append, List.append_assoc, List.nil_append]
          exact .cons _ List.perm_middle
        · have := hw.set hc (b := []) (fun _ _ => Nat.zero_le _) (ws := s.waiting) (ss := ws)
            (fun w' hm => ⟨hm, fun _ => rfl⟩) (fun w' hm => ⟨hp.mem_iff.2 (List.mem_cons_of_mem _ hm), fun _ => Nat.le_refl _⟩)
          rw [set_same hc] at this
          exact this _
    | none =>
      have hns := takeSender_none ht
      cases buf with
      | cons v vs =>
        simp only
        refine h.one hq hf (y := v) (by simp [chanRule, hc]) rfl rfl ?_
        refine hw.set hc (fun n hn => ?_) (fun w hm => ⟨hm, fun he => ?_⟩) (fun w hm => ⟨hm, fun he => absurd he (hns w hm)⟩) _
        · subst hn; have := hw.room _ _ _ hc; simp at this; omega
        · obtain ⟨-, cap', h'⟩ := hw.recvs w hm
          rw [he, hc] at h'; cases h'
      | nil =>
        simp only
        refine h.aside hq rfl ?_ rfl ⟨fun w hm => ?_, hw.sends, hw.losts, hw.room, fun v' hv w hm => ?_⟩
        · simp only [Chan.State.parked, List.map_append, List.map_cons, List.map_nil, List.append_assoc, Chan.State.queue]
          exact List.perm_middle
        · rcases List.mem_append.1 hm with hm | hm
          · exact hw.recvs w hm
          · rw [List.mem_singleton.1 hm]; exact ⟨hf, cap, hc⟩
        · rcases List.mem_append.1 hv with hv | hv
          · exact hw.apart v' hv w hm
          · rw [List.mem_singleton.1 hv]; exact fun he => hns w hm he.symm

/-- Performing an operation on a channel. -/
theorem Fits.talk [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (hq : s.sched.queue = f :: rest) {o : ChanOp τ} {k : (Chan τ).Ret o → Pending es α}
    (hf : Asks (es₁ := es₁) (es₂ := es₂) f o k) : Leads (es₁ := es₁) R s t (talking s f o) (s.act f rest o k) t.world.2 := by
  cases o with
  | make => exact h.one hq hf (y := ⟨s.bufs.length⟩) (by simp [chanRule, Chan.State.act, Chan.State.queue]) rfl rfl (h.waits.make _ _)
  | makeBounded cap => exact h.one hq hf (y := ⟨s.bufs.length⟩) (by simp [chanRule, Chan.State.act, Chan.State.queue]) rfl rfl (h.waits.make _ _)
  | send c v => exact h.send hq hf
  | recv c => exact h.recv hq hf

theorem chans_other [BEq τ] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (cs : List (List τ × Option Nat)) (w : R.World)
    (i : Nat) {u₁ : Union es₁} {u₂ : Union es₂} {h₂ : Union.Ret es₁ u₁ = Union.Ret es₂ u₂} (hv : rc.view u₁ = .miss u₂ h₂)
    {w' : R.World} {y : Union.Ret es₂ u₂} (ha : A.ans w u₂ = some (w', y)) :
    (Rules.chans τ R).step (cs, w) i u₁ u₁ (cast h₂.symm y) = some ((cs, w'), cast h₂.symm y) := by
  simp [Rules.chans, hv, A.ok ha]

/-- The first fiber can go on, and does. -/
theorem Fits.advance [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R)
    {s : Chan.State es τ α} {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.sched.queue = f :: rest)
    (hb : f.blocked s.sched.now (s.sched.queue ++ s.parked) = false) :
    (∀ n, chanSched (ra := ra) (rc := rc) A (n + 1) s t.world.2 = ([], .failed)) ∨
    ∃ tr s' w, Leads (es₁ := es₁) R s t tr s' w ∧ ∀ n, chanSched (ra := ra) (rc := rc) A (n + 1) s t.world.2 =
      (tr ++ (chanSched (ra := ra) (rc := rc) A n s' w).1, (chanSched (ra := ra) (rc := rc) A n s' w).2) := by
  have hq' : (whole s).queue = f :: (rest ++ s.parked) := by simp [whole, hq]
  have hb₁ := hb
  rw [hq] at hb₁
  by_cases ho : f.over = true
  · have hbusy : busy (whole s).queue f.id = false := by
      simp only [Async.Fiber.blocked, Bool.or_eq_false_iff, Async.Fiber.waits, ho, ite_true] at hb
      exact hb.2
    obtain ⟨t₁, h1, h2, h3⟩ := h.sim.close (R := Rules.chans τ R) hq' ho hbusy
    obtain ⟨q, h4, h5⟩ := close_more s.sched f rest s.parked
    have h4 : (whole s).close f (rest ++ s.parked) = { s.sched.close f rest with queue := q } := h4
    have hd := dec_close (whole s) f _ hq'
    have ha := awake_close (whole s) f _ (hq' ▸ h.awake)
    have hm := Moves.close (es₁ := es₁) hq' ho hbusy
    rw [h4] at h2 hd ha hm
    refine .inr ⟨[closing s.sched f], { s with sched := s.sched.close f rest }, t.world.2,
      ⟨t₁, run_one h1, by rw [h3], ⟨h2.move h5.symm (Nat.le_refl _), by rw [h3]; exact h.bufs,
        ⟨h.waits.recvs, h.waits.sends, h.waits.losts, h.waits.room, h.waits.apart⟩, ha.perm h5.symm⟩, .inl (hd.perm (.refl _) (work_perm h5)),
        hm.steps.tail (.perm _ h5.symm)⟩, fun n => ?_⟩
    simp only [chanSched, hq, hb₁, ho, Bool.false_eq_true, ite_false, ite_true]
    rfl
  · have ho : f.over = false := by simpa using ho
    cases hc : f.comp with
    | pure a => rw [over_pure hc] at ho; cases ho
    | suspend u k =>
      cases hv : ra.view u with
      | hit o hr =>
        obtain ⟨t₁, h1, h2, h3⟩ := h.sim.act (R := Rules.chans τ R) hq' ho hb hc hv
        obtain ⟨q, h4, h5⟩ := act_more s.sched f rest s.parked o fun x => k (cast hr.symm x)
        have h4 : ((whole s).act f (rest ++ s.parked) o fun x => k (cast hr.symm x)).1 =
          { (s.sched.act f rest o fun x => k (cast hr.symm x)).1 with queue := q } := h4
        have hd := dec_act (whole s) f _ hq' ho hb hc hv
        have ha := awake_act (whole s) f _ (hq' ▸ h.awake) hq' o (fun x => k (cast hr.symm x))
          fun ms he => by subst he; simpa [Async.Fiber.over, Async.over, hc, hv] using ho
        have hm := Moves.act (es₁ := es₁) hq' ho hb hc hv
        rw [h4] at h2 hd ha hm
        obtain ⟨q', h6, h7⟩ := unpark_perm { s with sched := (s.sched.act f rest o fun x => k (cast hr.symm x)).1 }
          (s.sched.act f rest o fun x => k (cast hr.symm x)).2
        have hp := h7.trans h5.symm
        have e : whole (({ s with sched := (s.sched.act f rest o fun x => k (cast hr.symm x)).1 } : Chan.State es τ α).unpark
            (s.sched.act f rest o fun x => k (cast hr.symm x)).2) = { (s.sched.act f rest o fun x => k (cast hr.symm x)).1 with
              queue := q' ++ (({ s with sched := (s.sched.act f rest o fun x => k (cast hr.symm x)).1 } : Chan.State es τ α).unpark
                (s.sched.act f rest o fun x => k (cast hr.symm x)).2).parked } := by
          unfold whole; rw [h6]
        have hw : Waits (es₁ := es₁) (es₂ := es₂) ({ s with sched := (s.sched.act f rest o fun x => k (cast hr.symm x)).1 } : Chan.State es τ α) :=
          ⟨h.waits.recvs, h.waits.sends, h.waits.losts, h.waits.room, h.waits.apart⟩
        refine .inr ⟨doing s.sched f o, ({ s with sched := (s.sched.act f rest o fun x => k (cast hr.symm x)).1 } : Chan.State es τ α).unpark
          (s.sched.act f rest o fun x => k (cast hr.symm x)).2, t.world.2, ⟨t₁, ?_, by rw [h3], ⟨?_, ?_, hw.unpark _, ?_⟩, .inl ?_, ?_⟩, fun n => ?_⟩
        · exact h1
        · rw [e]; exact h2.move hp (Nat.le_refl _)
        · rw [h3, h.bufs]; unfold Chan.State.unpark; split <;> rfl
        · rw [e]; exact ha.perm hp
        · rw [e]; exact hd.perm (.refl _) (work_perm hp).symm
        · rw [e]; exact hm.steps.tail (.perm _ hp)
        · simp only [chanSched, hq, hb₁, ho, Bool.false_eq_true, ite_false, hc, hv]
      | miss u₁ h₁ =>
        cases hv' : rc.view u₁ with
        | hit o h₂ =>
          have hst : f.stopped = false := by simpa [Async.Fiber.over, Async.over, hc, hv] using ho
          have := h.talk hq (o := o) (k := fun x => k (cast h₁.symm (cast h₂.symm x))) ⟨u, k, u₁, h₁, h₂, hc, hv, hv', rfl, hst⟩
          refine .inr ⟨_, _, _, this, fun n => ?_⟩
          simp only [chanSched, hq, hb₁, ho, Bool.false_eq_true, ite_false, hc, hv, hv']
        | miss u₂ h₂ =>
          cases hy : A.ans t.world.2 u₂ with
          | none => exact .inl fun n => by simp only [chanSched, hq, hb₁, ho, Bool.false_eq_true, ite_false, hc, hv, hv', hy]
          | some y =>
          obtain ⟨t₁, h1, h2, h3⟩ := h.sim.perform (R := Rules.chans τ R) hq' ho hc hv (chans_other A t.world.1 t.world.2 f.id hv' hy)
          have e : whole (s.queue ({ f with comp := k (cast h₁.symm (cast h₂.symm y.2)) } :: rest)) =
            { whole s with queue := { f with comp := k (cast h₁.symm (cast h₂.symm y.2)) } :: (rest ++ s.parked) } := rfl
          refine .inr ⟨[_], s.queue ({ f with comp := k (cast h₁.symm (cast h₂.symm y.2)) } :: rest), y.1,
            ⟨t₁, run_one h1, by rw [h3], ⟨by rw [e]; exact h2, by rw [h3]; exact h.bufs,
              ⟨h.waits.recvs, h.waits.sends, h.waits.losts, h.waits.room, h.waits.apart⟩, ?_⟩, .inl ?_, (Moves.say _ hq' ho hc hv).steps⟩, fun n => ?_⟩
          · intro g hg
            have ha := h.awake
            rw [hq'] at ha
            rcases List.mem_cons.1 hg with rfl | hg
            · exact ha f List.mem_cons_self
            · exact ha g (List.mem_cons_of_mem _ hg)
          · rw [e, hq']
            exact dec_next (new := []) (f' := { f with comp := k (cast h₁.symm (cast h₂.symm y.2)) }) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
          · simp only [chanSched, hq, hb₁, ho, Bool.false_eq_true, ite_false, hc, hv, hv', hy]
            rfl

/-- Passing over the blocked fibers changes nothing for the model. -/
theorem Fits.pass [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {W : Type} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × W)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {x : Sched es α}
    (hp : s.sched.pass s.parked = some x) : Fits (es₁ := es₁) (es₂ := es₂) { s with sched := x } t := by
  have mv : ∀ {q : List (Async.Fiber es α)} {now : Nat}, q.Perm s.sched.queue → s.sched.now ≤ now →
      Fits (es₁ := es₁) (es₂ := es₂) { s with sched := { s.sched with queue := q, now } } t := fun {q now} hq hn =>
    ⟨h.sim.move (hq.append_right _) hn, h.bufs, ⟨h.waits.recvs, h.waits.sends, h.waits.losts, h.waits.room, h.waits.apart⟩,
      h.awake.perm (hq.append_right _)⟩
  unfold Async.Sched.pass Async.Sched.passAmong at hp
  split at hp
  · simp only [Option.map_eq_some_iff] at hp
    obtain ⟨τ, -, rfl⟩ := hp
    exact mv (.refl _) (Nat.le_max_left _ _)
  · next g post hd =>
    cases hp
    refine mv ?_ (Nat.le_refl _)
    rw [← hd]
    exact List.perm_append_comm.trans (.of_eq List.takeWhile_append_dropWhile)

/-- It is a step of the scheduler that has all fibers in its queue. -/
theorem Fits.pass_steps [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {W : Type} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × W)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) {x : Sched es α}
    (hp : s.sched.pass s.parked = some x) : Steps (es₁ := es₁) (whole s) (whole { s with sched := x }) := by
  refine (pass_moves (fun g hg => ?_) hp).steps
  have ⟨u, k, u₁, h₁, hc, hv⟩ : ∃ u k u₁ h, g.comp = .suspend u k ∧ ra.view u = .miss u₁ h := by
    have asks : ∀ {o : ChanOp τ} {k}, Asks (es₁ := es₁) (es₂ := es₂) g o k → ∃ u k u₁ h, g.comp = .suspend u k ∧ ra.view u = .miss u₁ h :=
      fun ⟨u, k, u₁, h₁, _, hc, hv, _⟩ => ⟨u, k, u₁, h₁, hc, hv⟩
    simp only [Chan.State.parked, List.mem_append, List.mem_map] at hg
    rcases hg with (⟨w, hw, rfl⟩ | ⟨w, hw, rfl⟩) | hg
    · exact asks (h.waits.recvs w hw).1
    · exact asks (h.waits.sends w hw).1
    · obtain ⟨o, k, ha⟩ := h.waits.losts g hg; exact asks ha
  refine ⟨?_, u, k, u₁, h₁, hc, hv⟩
  obtain ⟨m, -, hs⟩ := h.sim.live g (List.mem_append_right _ hg)
  cases hw : g.wake with
  | none => rfl
  | some z =>
    obtain ⟨u', k', ms, hr, hc', hv', -⟩ := hs.wake z hw
    rw [hc] at hc'; cases hc'; rw [hv] at hv'; cases hv'

/-! ## A whole run -/

/-- What is true when a run stops. If it is stuck, no fiber in the queue sleeps, and
each waits for another one; the rest are put aside, with the reasons that `Waits` gives. -/
def Outcome.fitsChan [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {W : Type} (s : Chan.State es τ α)
    (t : State es α (List (List τ × Option Nat) × W)) : Outcome α → Prop
  | .done x => t.complete = true ∧ t.result = x
  | .stuck x => Fits (es₁ := es₁) (es₂ := es₂) s t ∧ s.sched.result = x ∧
      ∀ g ∈ s.sched.queue, g.wake = none ∧ g.waits (s.sched.queue ++ s.parked) = true
  | .failed | .outOfFuel => True

theorem pass_none_among [Remove Async es es₁] {s : Sched es α} {P : List (Async.Fiber es α)} (h : s.pass P = none) :
    ∀ g ∈ s.queue, g.wake = none ∧ g.waits (s.queue ++ P) = true := by
  unfold Async.Sched.pass Async.Sched.passAmong at h
  split at h
  · next hd =>
    intro g hg
    have hw : g.wake = none := by
      rw [Option.map_eq_none_iff, List.min?_eq_none_iff, List.filterMap_eq_nil_iff] at h
      exact h g hg
    have := dropWhile_eq_nil.1 hd g hg
    exact ⟨hw, by simpa [Async.Fiber.blocked, hw] using this⟩
  · cases h

/-- The queue is empty. -/
theorem Fits.empty [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {W : Type} {s : Chan.State es τ α}
    {t : State es α (List (List τ × Option Nat) × W)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) (hq : s.sched.queue = []) :
    Outcome.fitsChan (es₁ := es₁) (es₂ := es₂) s t (if s.parked.isEmpty then .done s.sched.res else .stuck s.sched.res) := by
  split
  · next he => exact h.sim.done (by simp [whole, hq, List.isEmpty_iff.1 he])
  · exact ⟨h, by simp [Async.Sched.result, hq], by simp [hq]⟩

theorem Fits.run [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat) :
    ∀ {s : Chan.State es τ α} {t : State es α (List (List τ × Option Nat) × R.World)}, Fits (es₁ := es₁) (es₂ := es₂) s t →
      ∃ s' t', Trace.run (Rules.chans τ R) t (chanSched (ra := ra) (rc := rc) A n s t.world.2).1 = some t' ∧
        (chanSched (ra := ra) (rc := rc) A n s t.world.2).2.fitsChan (es₁ := es₁) (es₂ := es₂) s' t' ∧
        Steps (es₁ := es₁) (whole s) (whole s') ∧
        ∀ a, (chanSched (ra := ra) (rc := rc) A n s t.world.2).2.result = some a → Gives (whole s') a := by
  have gives : ∀ {s : Chan.State es τ α} {a}, s.sched.result = some a → Gives (whole s) a := fun h =>
    (gives_result h).imp_right fun ⟨f, hf, h⟩ => ⟨f, List.mem_append_left _ hf, h⟩
  have ended : ∀ {s : Chan.State es τ α} {a}, (if s.parked.isEmpty then Outcome.done s.sched.res else .stuck s.sched.res).result = some a →
      Gives (whole s) a := fun h => .inl (by split at h <;> exact h)
  induction n with
  | zero =>
    intro s t h
    cases hq : s.sched.queue with
    | nil => simp only [chanSched, hq]; exact ⟨s, t, rfl, h.empty hq, .refl, fun a ha => ended ha⟩
    | cons f rest => simp only [chanSched, hq]; exact ⟨s, t, rfl, trivial, .refl, nofun⟩
  | succ n ih =>
    intro s t h
    cases hq : s.sched.queue with
    | nil => simp only [chanSched, hq]; exact ⟨s, t, rfl, h.empty hq, .refl, fun a ha => ended ha⟩
    | cons f rest =>
      by_cases hb : f.blocked s.sched.now (s.sched.queue ++ s.parked) = true
      · have hb' := hb
        rw [hq] at hb'
        simp only [chanSched, hq, hb', ite_true]
        cases hp : s.sched.pass s.parked with
        | none => exact ⟨s, t, rfl, ⟨h, rfl, pass_none_among hp⟩, .refl, fun a ha => gives ha⟩
        | some x =>
          obtain ⟨s', t', h1, h2, h3, h4⟩ := ih (h.pass hp)
          exact ⟨s', t', h1, h2, (h.pass_steps hp).trans h3, h4⟩
      · rcases h.advance A hq (by simpa using hb) with h4 | ⟨tr, s', w, ⟨t₁, h1, h2, h3, -, h7⟩, h4⟩
        · rw [h4]; exact ⟨s, t, rfl, trivial, .refl, nofun⟩
        obtain ⟨s'', t', h5, h6, h8, h9⟩ := ih h3
        rw [h2] at h5 h6 h9
        rw [h4]
        exact ⟨s'', t', (run_trans _ _ h1).trans h5, h6, h7.trans h8, h9⟩

/-- `Chan.run`, with the other effects performed by `A`: what each fiber did, and
how the run stopped. -/
def chanTraced (τ : Type) [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (fuel : Nat)
    (x : Pending es α) : List (Event es₁) × Outcome α :=
  chanSched (τ := τ) A fuel { sched := { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } } R.init

/-- `chanTraced` is `Chan.run`. -/
theorem chan_run [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat) (x : Pending es α) :
    A.run R.init (Chan.run τ n x) = (chanTraced τ A n x).2.back := chanSched_step A n _ _

theorem chan_start [BEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] (R : Rules es₂) (x : Pending es α) :
    Fits (es₁ := es₁) (es₂ := es₂) (τ := τ) { sched := { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } }
      (start (Rules.chans τ R) x : State es α (Rules.chans (es₁ := es₁) τ R).World) where
  sim := sim_start (Rules.chans (es₁ := es₁) τ R) x
  bufs := rfl
  waits := ⟨by simp, by simp, by simp, by simp, by simp⟩
  awake g hg := by rw [List.mem_singleton.1 hg]; exact fun _ => rfl

/-- **The scheduler with channels is one of the schedules that the model allows.** For
every program, any fuel, and other effects performed by anything that follows the rules,
the trace of `Chan.run` replays, with channels under `chanRule`. So every law of
`Ele.TraceLaws` holds for it. If every fiber ended, so has every one of the model, with the
same result; and if the run is stuck, `s` says who waits and why. -/
theorem chan_replays [BEq τ] [ReflBEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat)
    (x : Pending es α) :
    ∃ (s : Chan.State es τ α) (t : State es α (Rules.chans (es₁ := es₁) τ R).World),
      replay (Rules.chans τ R) x (chanTraced (es₁ := es₁) τ A n x).1 = some t ∧
        (chanTraced (es₁ := es₁) τ A n x).2.fitsChan (es₁ := es₁) (es₂ := es₂) s t :=
  let ⟨s, t, h1, h2, _⟩ := (chan_start R x).run A n
  ⟨s, t, h1, h2⟩

/-- **A run of `Chan.run` is steps of `Moves`**, of the scheduler that has the fibers put
aside in its queue too. What it gives is what the main fiber gave at the end of them. -/
theorem chan_steps [BEq τ] [ReflBEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat)
    (x : Pending es α) :
    ∃ s, Steps (es₁ := es₁) { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } s ∧
      ∀ a, (chanTraced (es₁ := es₁) τ A n x).2.result = some a → Gives s a :=
  let ⟨s, _, _, _, h3, h4⟩ := (chan_start (es₁ := es₁) (τ := τ) R x).run A n
  ⟨whole s, h3, h4⟩

/-- So here, too, every finalizer is started exactly once in a run that comes to its
end. -/
theorem chan_finalizers_once [BEq τ] [ReflBEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat)
    (x : Pending es α) {r : Option α} (h : (chanTraced (es₁ := es₁) τ A n x).2 = .done r) (i : Nat) :
    (chanTraced (es₁ := es₁) τ A n x).1.countP (·.takes i) = (chanTraced (es₁ := es₁) τ A n x).1.countP (·.guards i) := by
  obtain ⟨s, t, h1, h2⟩ := chan_replays (τ := τ) (es₁ := es₁) A n x
  rw [h] at h2
  exact finalizers_once h1 h2.1 i

/-- **A run that is stuck really is.** Each fiber left waits: for another fiber; to
receive, on a channel that is empty; to send, on one that is full; or on a channel that
was not made when it used it. And no two of them could serve each other. -/
theorem chan_stuck [BEq τ] [ReflBEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat)
    (x : Pending es α) {r : Option α} (h : (chanTraced (es₁ := es₁) τ A n x).2 = .stuck r) :
    ∃ s : Chan.State es τ α, s.sched.result = r ∧
      (∀ f ∈ s.sched.queue, f.wake = none ∧ f.waits (s.sched.queue ++ s.parked) = true) ∧
      (∀ w ∈ s.waiting, ∃ cap, s.bufs[w.chan.id]? = some ([], cap)) ∧
      (∀ w ∈ s.senders, ∃ buf, s.bufs[w.chan.id]? = some (buf, some buf.length)) ∧
      (∀ v ∈ s.waiting, ∀ w ∈ s.senders, v.chan.id ≠ w.chan.id) := by
  obtain ⟨s, t, -, h2⟩ := chan_replays (τ := τ) (es₁ := es₁) A n x
  rw [h] at h2
  obtain ⟨hf, hr, hg⟩ := h2
  refine ⟨s, hr, hg, fun w hw => (hf.waits.recvs w hw).2, fun w hw => ?_, hf.waits.apart⟩
  obtain ⟨-, buf, cap, h1, h2⟩ := hf.waits.sends w hw
  exact ⟨buf, by rw [h1, Nat.le_antisymm h2 (hf.waits.room _ _ _ h1)]⟩

/-! ## Every run comes to a stop -/

/-- **No program with channels runs for ever**, whatever the channels hold and
whoever waits on them. -/
theorem Fits.ends [BEq τ] [ReflBEq τ] [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R)
    {s : Chan.State es τ α} {t : State es α (List (List τ × Option Nat) × R.World)} (h : Fits (es₁ := es₁) (es₂ := es₂) s t) :
    ∃ n, (chanSched (ra := ra) (rc := rc) A n s t.world.2).2 ≠ .outOfFuel := by
  have wf : WellFounded (Dec (es := es) (α := α)) := ⟨fun l => ((Shrink.wf smaller_wf).apply l).transGen⟩
  generalize hl : work (whole s).queue = l
  induction wf.apply l generalizing s t with
  | intro l _ ih =>
  subst hl
  -- A fiber put aside leaves the work as it was, and the queue shorter.
  have aside : ∀ (m : Nat) {s' : Chan.State es τ α} {t' : State es α (List (List τ × Option Nat) × R.World)},
      Fits (es₁ := es₁) (es₂ := es₂) s' t' → (work (whole s').queue).Perm (work (whole s).queue) → s'.sched.queue.length = m →
      ∃ n, (chanSched (ra := ra) (rc := rc) A n s' t'.world.2).2 ≠ .outOfFuel := by
    intro m
    induction m using Nat.strongRecOn with
    | ind m ihm =>
    intro s' t' h hp hm
    -- If the first fiber can go on, it does.
    have go : ∀ {s₁ : Chan.State es τ α} {f rest}, Fits (es₁ := es₁) (es₂ := es₂) s₁ t' → (work (whole s₁).queue).Perm (work (whole s).queue) →
        s₁.sched.queue.length = m → s₁.sched.queue = f :: rest → f.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked) = false →
        ∃ n, (chanSched (ra := ra) (rc := rc) A n s₁ t'.world.2).2 ≠ .outOfFuel := by
      intro s₁ f rest h hp hm hq hb
      rcases h.advance A hq hb with h5 | ⟨tr, s₂, w, ⟨t₂, -, h2, h3, h4⟩, h5⟩
      · exact ⟨1, by rw [h5]; exact nofun⟩
      have : ∃ n, (chanSched (ra := ra) (rc := rc) A n s₂ t₂.world.2).2 ≠ .outOfFuel := by
        rcases h4 with h4 | ⟨h4, h6⟩
        · exact ih _ (h4.perm hp (.refl _)) h3 rfl
        · exact ihm _ (hm ▸ h6) h3 (h4.trans hp) rfl
      obtain ⟨n, hn⟩ := this
      exact ⟨n + 1, by rw [h5, ← h2]; exact hn⟩
    -- If any can, it gets its turn.
    have some_go : ∀ {s₁ : Chan.State es τ α}, Fits (es₁ := es₁) (es₂ := es₂) s₁ t' → (work (whole s₁).queue).Perm (work (whole s).queue) →
        s₁.sched.queue.length = m → (∃ g ∈ s₁.sched.queue, g.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked) = false) →
        ∃ n, (chanSched (ra := ra) (rc := rc) A n s₁ t'.world.2).2 ≠ .outOfFuel := by
      intro s₁ h hp hm ⟨g, hg, hb⟩
      have hfind : ∃ g', s₁.sched.queue.find? (fun g => !g.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked)) = some g' := by
        rw [← Option.isSome_iff_exists, List.find?_isSome]; exact ⟨g, hg, by simp [hb]⟩
      obtain ⟨g', hg'⟩ := hfind
      obtain ⟨hb', pre, post, hq, hpre⟩ := List.find?_eq_some_iff_append.1 hg'
      have hb' : g'.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked) = false := by simpa using hb'
      have hpre : ∀ f ∈ pre, f.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked) = true := fun f hf => by simpa using hpre f hf
      cases pre with
      | nil => exact go h hp hm hq hb'
      | cons f pre =>
        have hperm : (g' :: post ++ f :: pre).Perm s₁.sched.queue := by rw [hq]; exact List.perm_append_comm
        have hd := dropWhile_append (p := (·.blocked s₁.sched.now (s₁.sched.queue ++ s₁.parked))) (f :: pre) post hpre hb'
        rw [← hq] at hd
        have hpass : s₁.sched.pass s₁.parked = some { s₁.sched with queue := g' :: post ++ f :: pre } := by
          simp only [Async.Sched.pass, Async.Sched.passAmong, hd.1, hd.2]
        obtain ⟨n, hn⟩ := go (h.pass hpass) ((work_perm (hperm.append_right _)).trans hp) (hperm.length_eq.trans hm) rfl
          (by rw [blocked_perm _ (hperm.append_right _)]; exact hb')
        have hf := hpre f List.mem_cons_self
        have hq' : s₁.sched.queue = f :: (pre ++ g' :: post) := hq
        rw [hq'] at hf
        exact ⟨n + 1, by simp only [chanSched, hq', hf, ite_true, hpass]; exact hn⟩
    cases hq : s'.sched.queue with
    | nil => exact ⟨0, by simp only [chanSched, hq]; split <;> simp⟩
    | cons f rest =>
      by_cases hall : s'.sched.queue.all (·.blocked s'.sched.now (s'.sched.queue ++ s'.parked)) = true
      · have hf := List.all_eq_true.1 hall f (by rw [hq]; exact List.mem_cons_self)
        rw [hq] at hf
        have hdrop : s'.sched.queue.dropWhile (·.blocked s'.sched.now (s'.sched.queue ++ s'.parked)) = [] :=
          dropWhile_eq_nil.2 (List.all_eq_true.1 hall)
        cases hmin : (s'.sched.queue.filterMap (·.wake)).min? with
        | none =>
          have e : s'.sched.pass s'.parked = none := by simp only [Async.Sched.pass, Async.Sched.passAmong, hdrop, hmin, Option.map_none]
          exact ⟨1, by simp only [chanSched, hq, hf, ite_true, e]; exact nofun⟩
        | some z =>
          -- Time moves on, and one of the sleepers wakes.
          have hmem := List.min?_mem hmin
          obtain ⟨g, hg, hw⟩ := List.mem_filterMap.1 hmem
          have hg' : g ∈ (whole s').queue := List.mem_append_left _ hg
          obtain ⟨m, -, hs⟩ := h.sim.live g hg'
          obtain ⟨u, k, ms, hr, hc, hv, -⟩ := hs.wake z hw
          have hst : g.stopped = false := by
            cases hst : g.stopped with
            | false => rfl
            | true => rw [h.awake g hg' hst] at hw; cases hw
          have e : s'.sched.pass s'.parked = some { s'.sched with now := max s'.sched.now z } := by
            simp only [Async.Sched.pass, Async.Sched.passAmong, hdrop, hmin, Option.map_some]
          have hgo : g.blocked (max s'.sched.now z) (s'.sched.queue ++ s'.parked) = false := by
            simp [Async.Fiber.blocked, Async.Fiber.waits, Async.Fiber.over, Async.over, hc, hv, hw, hst, Nat.le_max_right]
          obtain ⟨n, hn⟩ := some_go (h.pass e) hp hm ⟨g, hg, hgo⟩
          exact ⟨n + 1, by simpa only [chanSched, hq, hf, ite_true, e] using hn⟩
      · obtain ⟨g, hg, hb⟩ := List.all_eq_false.1 (by simpa using hall :
          s'.sched.queue.all (·.blocked s'.sched.now (s'.sched.queue ++ s'.parked)) = false)
        exact some_go h hp hm ⟨g, hg, by simpa using hb⟩
  exact aside _ h (.refl _) rfl

/-- More fuel than enough changes nothing. -/
theorem chanSched_more [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (n : Nat) :
    ∀ (s : Chan.State es τ α) (w : R.World), (chanSched A n s w).2 ≠ .outOfFuel → chanSched A (n + 1) s w = chanSched A n s w := by
  induction n with
  | zero =>
    intro s w h
    cases hq : s.sched.queue with
    | nil => simp [chanSched, hq]
    | cons f rest => simp [chanSched, hq] at h
  | succ n ih =>
    intro s w h
    cases hq : s.sched.queue with
    | nil => simp [chanSched, hq]
    | cons f rest =>
      rw [chanSched.eq_def A (n + 1 + 1), chanSched.eq_def A (n + 1)]
      rw [chanSched.eq_def A (n + 1)] at h
      simp only [hq] at h ⊢
      split
      · next hb =>
        simp only [hb, ite_true] at h
        cases hp : s.sched.pass s.parked with
        | none => rfl
        | some s' => simp only [hp] at h ⊢; exact ih _ _ h
      · next hb =>
        simp only [hb] at h
        split
        · next ho => simp only [ho, ite_true] at h; rw [ih _ _ h]
        · next ho =>
          simp only [ho] at h
          cases hc : f.comp with
          | pure a => rfl
          | suspend u k =>
            simp only [hc] at h ⊢
            cases hv : ra.view u with
            | hit o hr => simp only [hv] at h ⊢; rw [ih _ _ h]
            | miss u₁ h₁ =>
              simp only [hv] at h ⊢
              cases hv' : rc.view u₁ with
              | hit o h₂ => simp only [hv'] at h ⊢; rw [ih _ _ h]
              | miss u₂ h₂ =>
                simp only [hv'] at h ⊢
                cases hy : A.ans w u₂ with
                | none => rfl
                | some y => simp only [hy] at h ⊢; rw [ih _ _ h]

/-- For every program some amount of fuel is enough, and any more changes nothing. Then
every fiber has ended, or the run is stuck, and `chan_stuck` says why, or a typed failure
went past the scheduler and ended it. -/
theorem chan_ends [BEq τ] [ReflBEq τ] [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] {R : Rules es₂} (A : Answers R) (x : Pending es α) :
    ∃ n, (chanTraced (es₁ := es₁) τ A n x).2 ≠ .outOfFuel ∧ ∀ m, chanTraced (es₁ := es₁) τ A (n + m) x = chanTraced (es₁ := es₁) τ A n x := by
  obtain ⟨n, hn⟩ := (chan_start (es₁ := es₁) (τ := τ) R x).ends A
  refine ⟨n, hn, fun m => ?_⟩
  induction m with
  | zero => rfl
  | succ m ih => exact (chanSched_more A (n + m) _ _ (by rw [show chanSched A (n + m) _ _ = _ from ih]; exact hn)).trans ih

end Ele.Trace
