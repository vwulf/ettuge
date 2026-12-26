import Ele.Progress

/-!
# What a scheduler does, whatever it leaves out

`Async.run` and `Chan.run` are different programs that move the fibers in the same
ways. `Moves` lists the ways. A property of the fibers and the clock that every one of
them keeps holds all through a run of either: `sched_steps` for `Async.run`, and
`chan_steps` in `Ele.ChanSched`.
-/

namespace Ele.Trace
open Async (Sched descendants busy)

variable {es es₁ : List Sig} {α : Type}

/-! ## One step of a scheduler -/

/-- What both schedulers do in a step, with the fibers that wait on channels counted in the
queue. -/
inductive Moves [ra : Remove Async es es₁] : Sched es α → Sched es α → Prop where
  | perm {s} (q : List (Async.Fiber es α)) : q.Perm s.queue → Moves s { s with queue := q }
  | close {s f rest} : s.queue = f :: rest → f.over = true → busy s.queue f.id = false → Moves s (s.close f rest)
  | act {s f rest u k o h} : s.queue = f :: rest → f.over = false → f.blocked s.now s.queue = false → f.comp = .suspend u k →
      ra.view u = .hit o h → Moves s (s.act f rest o fun x => k (cast h.symm x)).1
  | say {s f rest u k u₁ h} (y : Union.Ret es u) : s.queue = f :: rest → f.over = false → f.comp = .suspend u k → ra.view u = .miss u₁ h →
      Moves s { s with queue := { f with comp := k y } :: rest }
  /-- Time moves when every fiber is blocked, or waits on a channel. -/
  | wait {s} (z : Nat) : (∀ g ∈ s.queue, g.blocked s.now s.queue = true ∨ ∃ u k u₁ h, g.comp = .suspend u k ∧ ra.view u = .miss u₁ h) →
      (∃ g ∈ s.queue, g.wake = some z) → (∀ g ∈ s.queue, ∀ w, g.wake = some w → z ≤ w) → Moves s { s with now := max s.now z }

/-- The first fiber has its turn. -/
def Turn [ra : Remove Async es es₁] (s : Sched es α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) (s' : Sched es α) : Prop :=
  (f.over = true ∧ busy s.queue f.id = false ∧ s' = s.close f rest) ∨
  (∃ u k o h, f.over = false ∧ f.blocked s.now s.queue = false ∧ f.comp = .suspend u k ∧ ra.view u = .hit o h ∧
    s' = (s.act f rest o fun x => k (cast h.symm x)).1) ∨
  (∃ u k u₁ h y, f.over = false ∧ f.comp = .suspend u k ∧ ra.view u = .miss u₁ h ∧ s' = { s with queue := { f with comp := k y } :: rest })

theorem Moves.split [ra : Remove Async es es₁] {s s' : Sched es α} (h : Moves (es₁ := es₁) s s') :
    (∃ q : List (Async.Fiber es α), q.Perm s.queue ∧ s' = { s with queue := q }) ∨
    (∃ z, (∀ g ∈ s.queue, g.blocked s.now s.queue = true ∨ ∃ u k u₁ h, g.comp = .suspend u k ∧ ra.view u = .miss u₁ h) ∧
      (∀ g ∈ s.queue, ∀ w, g.wake = some w → z ≤ w) ∧ s' = { s with now := max s.now z }) ∨
    ∃ f rest, s.queue = f :: rest ∧ Turn (es₁ := es₁) s f rest s' := by
  cases h with
  | perm q h => exact .inl ⟨q, h, rfl⟩
  | wait z h1 _ h2 => exact .inr (.inl ⟨z, h1, h2, rfl⟩)
  | close h1 h2 h3 => exact .inr (.inr ⟨_, _, h1, .inl ⟨h2, h3, rfl⟩⟩)
  | act h1 h2 h3 h4 h5 => exact .inr (.inr ⟨_, _, h1, .inr (.inl ⟨_, _, _, _, h2, h3, h4, h5, rfl⟩)⟩)
  | say y h1 h2 h3 h4 => exact .inr (.inr ⟨_, _, h1, .inr (.inr ⟨_, _, _, _, y, h2, h3, h4, rfl⟩)⟩)

theorem Turn.next_le [ra : Remove Async es es₁] {s s' : Sched es α} {f : Async.Fiber es α} {rest : List (Async.Fiber es α)}
    (h : Turn (es₁ := es₁) s f rest s') : s.next ≤ s'.next := by
  rcases h with ⟨_, _, rfl⟩ | ⟨u, k, o, hr, _, _, _, _, rfl⟩ | ⟨u, k, u₁, hr, y, _, _, _, rfl⟩
  · unfold Async.Sched.close; split <;> simp
  · cases o <;> simp only [Async.Sched.act, Async.Sched.close] <;> (try split) <;> simp
  · exact Nat.le_refl _

/-! ## Many steps -/

/-- Any number of steps. -/
inductive Steps [Remove Async es es₁] (s : Sched es α) : Sched es α → Prop where
  | refl : Steps s s
  | tail {s' s''} : Steps s s' → Moves (es₁ := es₁) s' s'' → Steps s s''

theorem Steps.trans [Remove Async es es₁] {s s' s'' : Sched es α} (h : Steps (es₁ := es₁) s s') (h' : Steps (es₁ := es₁) s' s'') :
    Steps (es₁ := es₁) s s'' := by
  induction h' with
  | refl => exact h
  | tail _ hm ih => exact .tail ih hm

theorem Moves.steps [Remove Async es es₁] {s s' : Sched es α} (h : Moves (es₁ := es₁) s s') : Steps (es₁ := es₁) s s' := .tail .refl h

/-- What every step keeps, many steps keep. -/
theorem Steps.keep [Remove Async es es₁] {I : Sched es α → Prop} (hI : ∀ {s s'}, I s → Moves (es₁ := es₁) s s' → I s') {s s' : Sched es α}
    (h : Steps (es₁ := es₁) s s') (hs : I s) : I s' := by
  induction h with
  | refl => exact hs
  | tail _ hm ih => exact hI ih hm

/-- The main fiber has ended with `a`, or is about to. -/
def Gives (s : Sched es α) (a : α) : Prop := s.res = some a ∨ ∃ f ∈ s.queue, f.id = 0 ∧ f.comp = .pure a

theorem gives_result {s : Sched es α} {a : α} (h : s.result = some a) : Gives s a := by
  unfold Async.Sched.result at h
  cases hr : s.res with
  | some b => rw [hr] at h; exact .inl (hr.trans h)
  | none =>
    rw [hr] at h
    obtain ⟨f, hf, h⟩ := List.exists_of_findSome?_eq_some (show s.queue.findSome? _ = some a from h)
    refine .inr ⟨f, hf, ?_⟩
    split at h
    · next hc => split at h
                 · next hi => cases h; exact ⟨hi, hc⟩
                 · cases h
    · cases h

/-- To pass over the fibers that are blocked is a step. `P` are those put aside. -/
theorem pass_moves [ra : Remove Async es es₁] {s x : Sched es α} {P : List (Async.Fiber es α)}
    (hP : ∀ g ∈ P, g.wake = none ∧ ∃ u k u₁ h, g.comp = .suspend u k ∧ ra.view u = .miss u₁ h) (h : s.pass P = some x) :
    Moves (es₁ := es₁) { s with queue := s.queue ++ P } { x with queue := x.queue ++ P } := by
  unfold Async.Sched.pass Async.Sched.passAmong at h
  split at h
  · next hd =>
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨z, hz, rfl⟩ := h
    obtain ⟨hz, hmin⟩ := List.min?_eq_some_iff.1 hz
    refine .wait (s := { s with queue := s.queue ++ P }) z (fun g hg => ?_) ?_ (fun g hg w hw => ?_)
    · rcases List.mem_append.1 hg with hg | hg
      · exact .inl (dropWhile_eq_nil.1 hd g hg)
      · exact .inr (hP g hg).2
    · obtain ⟨g, hg, hw⟩ := List.mem_filterMap.1 hz
      exact ⟨g, List.mem_append_left _ hg, hw⟩
    · rcases List.mem_append.1 hg with hg | hg
      · exact hmin w (List.mem_filterMap.2 ⟨g, hg, hw⟩)
      · rw [(hP g hg).1] at hw; cases hw
  · next g post hd =>
    cases h
    refine .perm (s := { s with queue := s.queue ++ P }) _ (List.Perm.append_right _ ?_)
    rw [← hd]
    exact List.perm_append_comm.trans (.of_eq List.takeWhile_append_dropWhile)

/-- **A run of `Async.run` is such steps**, and what it gives is what the main fiber
gave at the end of them. -/
theorem sched_steps [r : Remove Async es es₁] {R : Rules es₁} (A : Answers R) (n : Nat) : ∀ (s : Sched es α) (w : R.World),
    ∃ s', Steps (es₁ := es₁) s s' ∧ ∀ a, (sched A n s w).2.result = some a → Gives s' a := by
  induction n with
  | zero =>
    intro s w
    refine ⟨s, .refl, fun a h => ?_⟩
    simp only [sched] at h
    split at h
    · exact .inl h
    · cases h
  | succ n ih =>
    intro s w
    have next : ∀ {s'' : Sched es α} {w'}, Moves (es₁ := es₁) s s'' → ∃ s', Steps (es₁ := es₁) s s' ∧
        ∀ a, (sched A n s'' w').2.result = some a → Gives s' a := fun {s'' w'} hm => by
      obtain ⟨s', h1, h2⟩ := ih s'' w'
      exact ⟨s', hm.steps.trans h1, h2⟩
    cases hq : s.queue with
    | nil => simp only [sched, hq]; exact ⟨s, .refl, fun a h => .inl h⟩
    | cons f rest =>
      by_cases hb : f.blocked s.now (f :: rest) = true
      · simp only [sched, hq, hb, ite_true]
        cases hp : s.pass [] with
        | none => exact ⟨s, .refl, fun a h => gives_result h⟩
        | some x => exact next (by simpa using pass_moves (es₁ := es₁) (P := []) nofun hp)
      · have hb : f.blocked s.now (f :: rest) = false := by simpa using hb
        by_cases ho : f.over = true
        · simp only [sched, hq, hb, ho, Bool.false_eq_true, ite_false, ite_true]
          refine next (.close hq ho ?_)
          simp only [Async.Fiber.blocked, Bool.or_eq_false_iff, Async.Fiber.waits, ho, ite_true] at hb
          rw [hq]; exact hb.2
        · have ho : f.over = false := by simpa using ho
          cases hc : f.comp with
          | pure a => rw [over_pure hc] at ho; cases ho
          | suspend u k =>
            cases hv : r.view u with
            | hit o h =>
              simp only [sched, hq, hb, ho, Bool.false_eq_true, ite_false, hc, hv]
              exact next (.act hq ho (by rw [hq]; exact hb) hc hv)
            | miss u₁ h =>
              simp only [sched, hq, hb, ho, Bool.false_eq_true, ite_false, hc, hv]
              cases A.ans w u₁ with
              | none => exact ⟨s, .refl, nofun⟩
              | some y => exact next (.say _ hq ho hc hv)

end Ele.Trace
