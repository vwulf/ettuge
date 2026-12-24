import Ele.Trace

/-!
# Laws of every run the model allows

What holds of any trace that replays (see `Ele.Trace`), whatever order the
fibers ran in. Each law follows a fiber `n` through the run: `step_fiber` says
what one event can do to it, and the rest is induction over the trace.
-/

namespace Ele.Trace
variable {es es' : List Sig} {α : Type}

/-! ## Kinds of events -/

/-- An operation of the program that an interruption can prevent: all but
`guard`. -/
def Event.acts : Event es → Bool
  | .op _ o _ => o != .guard
  | .other .. => true
  | _ => false

def Event.ends : Event es → Bool
  | .ended _ => true
  | _ => false

/-- Fiber `n` performs an operation that an interruption could have
prevented. -/
def Event.actsAs (n : Nat) (e : Event es) : Bool := e.who == n && e.acts

/-- Fiber `n` registers a finalizer. -/
def Event.guards (n : Nat) (e : Event es) : Bool := e.who == n && match e with
  | .op _ .guard _ => true
  | _ => false

/-- A finalizer of fiber `n` is started. -/
def Event.takes (n : Nat) (e : Event es) : Bool := e.who == n && match e with
  | .op _ .release _ | .finalize .. => true
  | _ => false

/-! ## What one event does to a fiber -/

/-- The body ran to its end: it was not cut short. -/
def Fiber.finished [r : Remove Async es es'] (f : Fiber es α) : Bool :=
  match f.comp with
  | .pure _ => true
  | .suspend u _ => match r.view u with
    | .hit .done _ => true
    | _ => false

/-- What event `e` can do to fiber `n`, taking it from `g` to `g'`. -/
structure Next [Remove Async es es'] (e : Event es') (n : Nat) (g g' : Fiber es α) : Prop where
  live    : e.who = n → g.ended = false
  acts    : e.actsAs n → g.stop ≠ .halted ∧ (g.stop = .asked → g'.stop = .halted)
  stops   : (g.stop ≠ .no → g'.stop ≠ .no) ∧ (g.stop = .halted → g'.stop = .halted)
  fins    : g'.fins.length + (e.takes n).toNat = g.fins.length + (e.guards n).toNat
  clock   : g.clock ≤ g'.clock
  final   : g'.final = g.final ∧ (g.final → g.stop = .no → g'.stop = .no)
  under   : g'.under = g.under
  ended   : g'.ended = true ↔ g.ended = true ∨ (e.who = n ∧ e.ends = true)
  closed  : e.who = n → e.ends = true → g'.fins = [] ∧ (g.stop = .no → g'.finished)
  still   : g.ended = true → g' = g

theorem tick_stop (f : Fiber es α) : f.tick.stop = if f.stop = .no then .no else .halted := rfl

/-- The same for the fiber that did it, before any interruption lands. -/
theorem move_next [r : Remove Async es es'] {R : Rules es'} {w : R.World} {seen : Nat} {f : Fiber es α}
    {e : Event es'} {m : Move es α R.World} (h : f.move R w seen e = some m) :
    Next e e.who f m.me ∧
    ∀ x g, m.child = some (x, g) → g.fins = [] ∧ g.ended = false ∧ g.under = e.who ∧ (g.final → g.stop = .no) ∧ e.ends = false := by
  cases e with
  | op i o x =>
    simp only [Fiber.move] at h
    split at h
    · cases h
    · split at h
      · cases h
      · next o' _ _ =>
        split at h
        · next hc =>
          obtain ⟨rfl, hmay⟩ := hc
          simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true', Bool.or_eq_true, beq_iff_eq, bne_iff_ne] at hmay
          obtain ⟨⟨_, hend⟩, hgo⟩ := hmay
          cases o <;> simp only [Fiber.act] at h <;>
            (try split at h) <;> (try cases h) <;>
            (refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;>
              simp_all [Event.who, Event.actsAs, Event.acts, Event.takes, Event.guards, Event.ends, Fiber.tick] <;>
              (try omega))
        · cases h
  | other i v x =>
    simp only [Fiber.move] at h
    split at h
    · cases h
    · split at h
      · cases h
      · split at h
        · next hmay =>
          simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true', Bool.or_eq_true, beq_iff_eq, bne_iff_ne] at hmay
          simp only [Option.map_eq_some_iff] at h
          obtain ⟨⟨w', y⟩, _, rfl⟩ := h
          refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;>
            simp_all [Event.who, Event.actsAs, Event.acts, Event.takes, Event.guards, Event.ends, Fiber.tick]
        · cases h
  | finalize i j =>
    simp only [Fiber.move] at h
    split at h
    · next hc =>
      split at h
      · cases h
      · cases h
        refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;>
          simp_all [Event.who, Event.actsAs, Event.acts, Event.takes, Event.guards, Event.ends]
    · cases h
  | ended i =>
    simp only [Fiber.move] at h
    split at h
    · next hc =>
      cases h
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.isEmpty_iff] at hc
      obtain ⟨⟨hend, hover⟩, hfins⟩ := hc
      refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;>
        simp_all [Event.who, Event.actsAs, Event.acts, Event.takes, Event.guards, Event.ends]
      intro hs
      unfold Fiber.over Async.over at hover
      unfold Fiber.finished
      split at hover
      · next hp => simp [hp]
      · next hp =>
        simp only [hp]
        split at hover <;> simp_all
    · cases h

theorem mark_eq (g : Fiber es α) (x : Stop) : g.mark x = g ∨
    (g.final = false ∧ g.ended = false ∧ g.stop ≠ .halted ∧ g.mark x = { g with stop := x }) := by
  unfold Fiber.mark
  split
  · exact .inl rfl
  · next h => simp only [Bool.or_eq_true, not_or, beq_iff_eq, Bool.not_eq_true] at h; exact .inr ⟨h.1.1, h.1.2, h.2, rfl⟩

/-- What `step` did, taken apart. -/
theorem step_cases [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'}
    (h : step R s e = some s') : ∃ f m s₁, s.fibers e.who = some f ∧ s.allows e = true ∧
      f.move R s.world (s.seen e) e = some m ∧
      State.enter { s with fibers := fun n => if n = e.who then some m.me else s.fibers n, world := m.world } m.child
        = some s₁ ∧ s' = s₁.stopping e := by
  unfold step at h
  split at h
  · cases h
  · next f hf =>
    split at h
    · next ha =>
      split at h
      · cases h
      · next m hm =>
        simp only [Option.map_eq_some_iff] at h
        obtain ⟨s₁, h1, h2⟩ := h
        exact ⟨f, m, s₁, hf, ha, hm, h1, h2.symm⟩
    · cases h

/-- Entering a new fiber leaves the others alone. -/
theorem enter_fibers {W : Type} {s s' : State es α W} {c : Option (Nat × Fiber es α)} (h : s.enter c = some s') (n : Nat) :
    s'.fibers n = s.fibers n ∨ (s.fibers n = none ∧ ∃ g, c = some (n, g) ∧ s'.fibers n = some g) := by
  unfold State.enter at h
  split at h
  · cases h; exact .inl rfl
  · next x g =>
    split at h
    · cases h
    · next hx =>
      cases h
      by_cases hn : n = x
      · subst hn; exact .inr ⟨hx, g, rfl, by simp⟩
      · exact .inl (by simp [hn])

/-- After the interruption, if the event is one, a fiber is as it was or
marked. -/
theorem stopping_fibers {W : Type} (s : State es α W) (e : Event es') (n : Nat) :
    (s.stopping e).fibers n = s.fibers n ∨
    ∃ i ids x, e = .op i (.interrupt ids) x ∧ (Async.descendants s.tree ids).contains n = true ∧
      (s.stopping e).fibers n = (s.fibers n).map (·.mark (if n = i then .halted else .asked)) := by
  unfold State.stopping
  split
  · next i ids x =>
    by_cases hc : (Async.descendants s.tree ids).contains n = true
    · exact .inr ⟨i, ids, x, rfl, hc, by simp only [hc, ite_true]⟩
    · left; simp only [hc]; cases s.fibers n <;> simp
  · exact .inl rfl

theorem Next.refl [Remove Async es es'] {e : Event es'} {n : Nat} (g : Fiber es α) (h : e.who ≠ n) : Next e n g g := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [h, beq_eq_false_iff_ne.2 h, Event.actsAs, Event.takes, Event.guards]

theorem Next.marked [r : Remove Async es es'] {i x n : Nat} {ids : List Nat} {g g₁ : Fiber es α}
    (h : Next (es' := es') (.op i (.interrupt ids) x) n g g₁) :
    Next (es' := es') (.op i (.interrupt ids) x) n g (g₁.mark (if n = i then .halted else .asked)) := by
  rcases mark_eq g₁ (if n = i then .halted else .asked) with he | ⟨hf, hend, hs, he⟩
  · rw [he]; exact h
  · rw [he]
    refine ⟨h.live, fun ha => ⟨(h.acts ha).1, fun hg => ?_⟩, ⟨fun _ => ?_, fun hg => ?_⟩, h.fins, h.clock,
      ⟨h.final.1, fun hg => ?_⟩, h.under, h.ended, fun _ hc => ?_, fun hg => ?_⟩
    · exact absurd ((h.acts ha).2 hg) hs
    · show (if n = i then Stop.halted else .asked) ≠ .no
      split <;> simp
    · exact absurd (h.stops.2 hg) hs
    · rw [h.final.1, hg] at hf; cases hf
    · cases hc
    · rw [h.still hg, hg] at hend; cases hend

/-- **What one event does to a fiber `n` that is there.** -/
theorem step_fiber [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'} {n : Nat}
    {g : Fiber es α} (h : step R s e = some s') (hg : s.fibers n = some g) :
    ∃ g', s'.fibers n = some g' ∧ Next e n g g' := by
  obtain ⟨f, m, s₁, hf, -, hm, he, rfl⟩ := step_cases h
  obtain ⟨g₁, h1, hn⟩ : ∃ g₁, s₁.fibers n = some g₁ ∧ Next e n g g₁ := by
    rcases enter_fibers he n with hs | ⟨hs, -⟩
    · by_cases hw : n = e.who
      · subst hw
        rw [hf] at hg; cases hg
        exact ⟨m.me, by rw [hs]; simp, (move_next hm).1⟩
      · exact ⟨g, by rw [hs]; simpa [hw] using hg, .refl g (Ne.symm hw)⟩
    · by_cases hw : n = e.who <;> simp_all
  rcases stopping_fibers s₁ e n with hs | ⟨i, ids, x, rfl, -, hs⟩
  · exact ⟨g₁, by rw [hs, h1], hn⟩
  · exact ⟨_, by rw [hs, h1]; rfl, hn.marked⟩

/-- **What one event does where there is no fiber `n`**: nothing, or `n`
starts, with no finalizers and under the fiber that did it. -/
theorem step_new [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'} {n : Nat}
    (h : step R s e = some s') (hg : s.fibers n = none) : e.who ≠ n ∧ (s'.fibers n = none ∨
      ∃ g, s'.fibers n = some g ∧ g.fins = [] ∧ g.ended = false ∧ g.under = e.who ∧ (g.final → g.stop = .no) ∧ e.ends = false) := by
  obtain ⟨f, m, s₁, hf, -, hm, he, rfl⟩ := step_cases h
  have hw : e.who ≠ n := fun hw => by rw [hw, hg] at hf; cases hf
  refine ⟨hw, ?_⟩
  have hw' : n ≠ e.who := Ne.symm hw
  rcases enter_fibers he n with h1 | ⟨-, g, hc, h1⟩
  · left
    have h1 : s₁.fibers n = none := by rw [h1]; simpa [hw'] using hg
    rcases stopping_fibers s₁ e n with hs | ⟨i, ids, x, -, -, hs⟩ <;> rw [hs, h1] <;> rfl
  · right
    obtain ⟨hf1, hf2, hf3, hf4, hf5⟩ := (move_next hm).2 _ _ hc
    rcases stopping_fibers s₁ e n with hs | ⟨i, ids, x, -, -, hs⟩
    · exact ⟨g, by rw [hs, h1], hf1, hf2, hf3, hf4, hf5⟩
    · refine ⟨g.mark (if n = i then .halted else .asked), by rw [hs, h1]; rfl, ?_⟩
      rcases mark_eq g (if n = i then .halted else .asked) with hk | ⟨hk1, -, -, hk⟩
      · rw [hk]; exact ⟨hf1, hf2, hf3, hf4, hf5⟩
      · rw [hk]; exact ⟨hf1, hf2, hf3, fun hc => (by rw [show g.final = true from hc] at hk1; cases hk1), hf5⟩

/-! ## Along a trace -/

theorem run_cons [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'} {tr : List (Event es')}
    (h : run R s (e :: tr) = some s') : ∃ s₁, step R s e = some s₁ ∧ run R s₁ tr = some s' := by
  simp only [run] at h
  split at h
  · cases h
  · next s₁ h1 => exact ⟨s₁, h1, h⟩

theorem run_append [Remove Async es es'] {R : Rules es'} (tr tr' : List (Event es')) :
    ∀ {s s' : State es α R.World}, run R s (tr ++ tr') = some s' →
      ∃ s₁, run R s tr = some s₁ ∧ run R s₁ tr' = some s' := by
  induction tr with
  | nil => intro s s' h; exact ⟨s, rfl, h⟩
  | cons e tr ih =>
    intro s s' h
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    obtain ⟨s₂, h3, h4⟩ := ih h2
    exact ⟨s₂, by simp only [run, h1, h3], h4⟩

/-- A fiber stays in the state, its clock never goes back, and once stopped it
stays stopped. -/
theorem run_fiber [Remove Async es es'] {R : Rules es'} (tr : List (Event es')) {n : Nat} :
    ∀ {s s' : State es α R.World} {g : Fiber es α}, run R s tr = some s' → s.fibers n = some g →
      ∃ g', s'.fibers n = some g' ∧ g.clock ≤ g'.clock ∧ g'.final = g.final ∧ (g.ended = true → g' = g) := by
  induction tr with
  | nil => intro s s' g h hg; cases h; exact ⟨g, hg, Nat.le_refl _, rfl, fun _ => rfl⟩
  | cons e tr ih =>
    intro s s' g h hg
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    obtain ⟨g₁, h3, hn⟩ := step_fiber h1 hg
    obtain ⟨g', h4, h5, h6, h7⟩ := ih h2 h3
    refine ⟨g', h4, Nat.le_trans hn.clock h5, h6.trans hn.final.1, fun he => ?_⟩
    have := hn.still he
    subst this
    exact h7 he

/-! ## Endings -/

/-- **A fiber that has ended does nothing more.** -/
theorem ended_silent [Remove Async es es'] {R : Rules es'} (tr : List (Event es')) {n : Nat} :
    ∀ {s s' : State es α R.World} {g : Fiber es α}, run R s tr = some s' → s.fibers n = some g → g.ended = true →
      ∀ e ∈ tr, e.who ≠ n := by
  induction tr with
  | nil => intro _ _ _ _ _ _ e he; cases he
  | cons e tr ih =>
    intro s s' g h hg hend e' he'
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    obtain ⟨g₁, h3, hn⟩ := step_fiber h1 hg
    rcases List.mem_cons.1 he' with rfl | he'
    · exact fun hw => by have := hn.live hw; rw [hend] at this; cases this
    · exact ih h2 h3 (hn.still hend ▸ hend) e' he'

/-- **`join` waits**: when it returns, every fiber it named has ended (or
was never started), so by `ended_silent` nothing of them happens later. -/
theorem joined_ended [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {i x : Nat} {ids : List Nat}
    (h : step R s (.op i (.join ids) x) = some s') : ∀ n ∈ ids, ∀ g, s.fibers n = some g → g.ended = true := by
  obtain ⟨-, -, -, -, ha, -⟩ := step_cases h
  intro n hn g hg
  have := List.all_eq_true.1 ha n hn
  simpa [State.gone, hg] using this

/-- **Finalizers run from the inside out**: when a fiber whose body is over
starts one, all that the fiber started has ended, the last finalizer included. -/
theorem finalizers_inside_out [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {i j : Nat}
    (h : step R s (.finalize i j) = some s') : ∀ n p, (n, p) ∈ s.tree → n ≠ i →
      ∀ g, s.fibers n = some g → g.under = i → g.ended = true := by
  obtain ⟨-, -, -, -, ha, -⟩ := step_cases h
  intro n p hp hn g hg hu
  have := List.all_eq_true.1 ha _ hp
  simpa [hg, hu, hn] using this

/-! ## Interruption -/

/-- Once halted, a fiber performs no operation; once asked to stop, at most
one. -/
theorem stopped_quiet [Remove Async es es'] {R : Rules es'} (tr : List (Event es')) {n : Nat} :
    ∀ {s s' : State es α R.World} {g : Fiber es α}, run R s tr = some s' → s.fibers n = some g → g.stop ≠ .no →
      tr.countP (·.actsAs n) ≤ if g.stop = .halted then 0 else 1 := by
  induction tr with
  | nil => intros; simp
  | cons e tr ih =>
    intro s s' g h hg hs
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    obtain ⟨g₁, h3, hn⟩ := step_fiber h1 hg
    have hr := ih h2 h3 (hn.stops.1 hs)
    rw [List.countP_cons]
    by_cases ha : e.actsAs n = true
    · have ⟨h5, h6⟩ := hn.acts ha
      have h7 : g.stop = .asked := by cases hc : g.stop <;> simp_all
      simp only [h6 h7, ite_true] at hr
      simp only [ha, ite_true, h5, ite_false]; omega
    · simp only [ha]
      by_cases hh : g.stop = .halted
      · simp only [hn.stops.2 hh, ite_true] at hr; simpa [hh] using hr
      · simp only [hh, ite_false]
        split at hr <;> simp <;> omega

/-- **An interrupted fiber finishes at most the operation it was in.** After
`interrupt ids`, each of those fibers and of their descendants, unless it is a
finalizer, performs at most one more operation in the whole run. (`guard`s,
which only save its finalizers, are not counted.) -/
theorem interrupt_quiet [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {i x : Nat} {ids : List Nat}
    {tr : List (Event es')} (h : run R s (.op i (.interrupt ids) x :: tr) = some s') {n : Nat} {g : Fiber es α}
    (hn : (Async.descendants s.tree ids).contains n = true) (hg : s.fibers n = some g) (hf : g.final = false) :
    tr.countP (·.actsAs n) ≤ 1 := by
  obtain ⟨s₂, h1, h2⟩ := run_cons h
  obtain ⟨f, m, s₁, hw, -, hm, he, rfl⟩ := step_cases h1
  have hc : m.child = none := by
    simp only [Fiber.move] at hm
    split at hm
    · cases hm
    · split at hm
      · cases hm
      · split at hm
        · next hc => obtain ⟨rfl, -⟩ := hc; simp only [Fiber.act] at hm; cases hm; rfl
        · cases hm
  rw [hc] at he
  cases he
  obtain ⟨g₁, h3, hnx⟩ := step_fiber h1 hg
  by_cases hend : g₁.ended = true
  · have := ended_silent tr h2 h3 hend
    rw [List.countP_eq_zero.2 fun e he ha => this e he (by simp [Event.actsAs] at ha; exact ha.1)]
    omega
  · have hs : g₁.stop ≠ .no := by
      have h4 := h3
      simp only [State.stopping] at h4
      simp only [hn, ite_true, Option.map_eq_some_iff] at h4
      obtain ⟨g₂, -, rfl⟩ := h4
      rcases mark_eq g₂ (if n = i then .halted else .asked) with hk | ⟨-, -, -, hk⟩
      · rw [hk] at hend hnx ⊢
        have hff := hnx.final.1
        rw [hf] at hff
        unfold Fiber.mark at hk
        simp only [hff, Bool.eq_false_iff.2 hend, Bool.false_or, beq_iff_eq] at hk
        split at hk
        · next hh => simp [hh]
        · rw [← hk]; show (if n = i then Stop.halted else .asked) ≠ .no; split <;> simp
      · rw [hk]; show (if n = i then Stop.halted else .asked) ≠ .no; split <;> simp
    have := stopped_quiet tr h2 h3 hs
    split at this <;> omega

/-! ## Clocks -/

theorem now_clock [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {n t : Nat}
    (h : step R s (.op n .now t) = some s') :
    ∃ g g', s.fibers n = some g ∧ s'.fibers n = some g' ∧ g.clock ≤ t ∧ g'.clock = t := by
  obtain ⟨f, m, s₁, hw, -, hm, he, rfl⟩ := step_cases h
  simp only [Fiber.move] at hm
  split at hm
  · cases hm
  · split at hm
    · cases hm
    · split at hm
      · next hc =>
        obtain ⟨rfl, -⟩ := hc
        simp only [Fiber.act] at hm
        split at hm
        · next hle => cases hm; cases he; exact ⟨f, _, hw, ite_eq_left rfl, hle, rfl⟩
        · cases hm
      · cases hm

theorem sleep_clock [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {n ms x : Nat}
    (h : step R s (.op n (.sleep ms) x) = some s') :
    ∃ g g', s.fibers n = some g ∧ s'.fibers n = some g' ∧ g'.clock = g.clock + ms := by
  obtain ⟨f, m, s₁, hw, -, hm, he, rfl⟩ := step_cases h
  simp only [Fiber.move] at hm
  split at hm
  · cases hm
  · split at hm
    · cases hm
    · split at hm
      · next hc =>
        obtain ⟨rfl, -⟩ := hc
        simp only [Fiber.act] at hm
        cases hm; cases he
        exact ⟨f, _, hw, ite_eq_left rfl, rfl⟩
      · cases hm

/-- **A sleep lasts as long as it was asked to**: between two readings of the
clock by the same fiber with a `sleep ms` in between, at least `ms`
milliseconds go by, whatever else happens. -/
theorem sleep_long [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {n ms t t' x : Nat}
    {a b c : List (Event es')}
    (h : run R s (a ++ .op n .now t :: b ++ .op n (.sleep ms) x :: c ++ [.op n .now t']) = some s') :
    t + ms ≤ t' := by
  obtain ⟨s₄, h, h9⟩ := run_append _ _ h
  obtain ⟨s₂, h, h5⟩ := run_append _ _ h
  obtain ⟨s₁, -, h1⟩ := run_append _ _ h
  obtain ⟨s₁', h1, h2⟩ := run_cons h1
  obtain ⟨s₃, h5, h6⟩ := run_cons h5
  obtain ⟨s₅, h9, -⟩ := run_cons h9
  obtain ⟨_, g1, -, hg1, -, e1⟩ := now_clock h1
  obtain ⟨g2, g3, hg2, hg3, e2⟩ := sleep_clock h5
  obtain ⟨g4, _, hg4, -, e4, -⟩ := now_clock h9
  obtain ⟨g2', q1, q2, -⟩ := run_fiber _ h2 hg1
  obtain ⟨g4', q3, q4, -⟩ := run_fiber _ h6 hg3
  rw [hg2] at q1; cases q1
  rw [hg4] at q3; cases q3
  omega

/-! ## Finalizers -/

/-- How many finalizers fiber `n` has that were not started yet. -/
def State.left {W : Type} (s : State es α W) (n : Nat) : Nat := match s.fibers n with
  | some g => g.fins.length
  | none => 0

theorem run_fins [Remove Async es es'] {R : Rules es'} (n : Nat) (tr : List (Event es')) :
    ∀ {s s' : State es α R.World}, run R s tr = some s' →
      s'.left n + tr.countP (·.takes n) = s.left n + tr.countP (·.guards n) := by
  induction tr with
  | nil => intro s s' h; cases h; rfl
  | cons e tr ih =>
    intro s s' h
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    have hr := ih h2
    have hs : s₁.left n + (e.takes n).toNat = s.left n + (e.guards n).toNat := by
      cases hg : s.fibers n with
      | some g =>
        obtain ⟨g₁, h3, hn⟩ := step_fiber h1 hg
        simpa [State.left, hg, h3] using hn.fins
      | none =>
        obtain ⟨hw, h3⟩ := step_new h1 hg
        have hw := beq_eq_false_iff_ne.2 hw
        have ht : e.takes n = false := by simp [Event.takes, hw]
        have hg' : e.guards n = false := by simp [Event.guards, hw]
        rcases h3 with h3 | ⟨g, h3, h4, -⟩
        · simp [State.left, hg, h3, ht, hg']
        · simp [State.left, hg, h3, h4, ht, hg']
    rw [List.countP_cons, List.countP_cons]
    cases ht : e.takes n <;> cases hg : e.guards n <;> simp [ht, hg] at hs ⊢ <;> omega

/-- What holds of every state of a run. -/
structure Sound [Remove Async es es'] {W : Type} (s : State es α W) : Prop where
  /-- A fiber that has ended has no finalizer left. -/
  fins : ∀ n g, s.fibers n = some g → g.ended = true → g.fins = []
  /-- A finalizer is never asked to stop. -/
  final : ∀ n g, s.fibers n = some g → g.final = true → g.stop = .no ∧ (g.ended = true → g.finished = true)
  tree : ∀ n g, s.fibers n = some g → ∃ p, (n, p) ∈ s.tree
  /-- A fiber that has ended waited for all it started. -/
  under : ∀ n g m k, s.fibers n = some g → g.ended = true → s.fibers m = some k → k.under = n → m ≠ n → k.ended = true

theorem sound_start [Remove Async es es'] (R : Rules es') (x : Pending es α) : Sound (start R x) := by
  have key : ∀ n g, (start R x).fibers n = some g → n = 0 ∧ g = { parent := 0, under := 0, comp := x } := by
    intro n g h
    simp only [start] at h
    split at h
    · next hn => cases h; exact ⟨hn, rfl⟩
    · cases h
  refine ⟨fun n g h hc => ?_, fun n g h hc => ?_, fun n g h => ?_, fun n g m k h hc => ?_⟩
  · obtain ⟨-, rfl⟩ := key n g h; rfl
  · obtain ⟨-, rfl⟩ := key n g h; cases hc
  · obtain ⟨rfl, -⟩ := key n g h; exact ⟨0, by simp [start]⟩
  · obtain ⟨-, rfl⟩ := key n g h; cases hc

theorem step_tree [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'}
    (h : step R s e = some s') (hs : ∀ n g, s.fibers n = some g → ∃ p, (n, p) ∈ s.tree) :
    ∀ n g, s'.fibers n = some g → ∃ p, (n, p) ∈ s'.tree := by
  obtain ⟨f, m, s₁, hf, -, hm, he, rfl⟩ := step_cases h
  have ht : (s₁.stopping e).tree = s₁.tree := by unfold State.stopping; split <;> rfl
  intro n g hg
  rw [ht]
  have h1 : ∃ g, s₁.fibers n = some g := by
    rcases stopping_fibers s₁ e n with hc | ⟨_, _, _, -, -, hc⟩ <;> rw [hc] at hg
    · exact ⟨g, hg⟩
    · simp only [Option.map_eq_some_iff] at hg; obtain ⟨g, hg, -⟩ := hg; exact ⟨g, hg⟩
  obtain ⟨g₁, h1⟩ := h1
  have old : ∀ g, (if n = e.who then some m.me else s.fibers n) = some g → ∃ p, (n, p) ∈ s.tree := by
    intro g hg
    split at hg
    · next hn => subst hn; exact hs _ _ hf
    · exact hs _ _ hg
  unfold State.enter at he
  split at he
  · cases he; exact old _ h1
  · next x c _ =>
    split at he
    · cases he
    · cases he
      by_cases hn : n = x
      · exact ⟨c.parent, by simp [hn]⟩
      · simp only [hn, ite_false] at h1
        obtain ⟨p, hp⟩ := old _ h1
        exact ⟨p, List.mem_cons_of_mem _ hp⟩

theorem step_sound [Remove Async es es'] {R : Rules es'} {s s' : State es α R.World} {e : Event es'}
    (h : step R s e = some s') (hs : Sound s) : Sound s' := by
  refine ⟨fun n g' hg' hend => ?_, fun n g' hg' hfin => ?_, step_tree h hs.tree, fun n g' m k' hg' hend hk' hu hne => ?_⟩
  · cases hg : s.fibers n with
    | some g =>
      obtain ⟨_, h1, hn⟩ := step_fiber h hg
      rw [hg'] at h1; cases h1
      rcases hn.ended.1 hend with ho | ⟨hw, he⟩
      · rw [hn.still ho]; exact hs.fins n g hg ho
      · exact (hn.closed hw he).1
    | none =>
      rcases (step_new h hg).2 with h1 | ⟨_, h1, h2, -⟩ <;> rw [hg'] at h1 <;> cases h1
      exact h2
  · cases hg : s.fibers n with
    | some g =>
      obtain ⟨_, h1, hn⟩ := step_fiber h hg
      rw [hg'] at h1; cases h1
      have hf : g.final = true := hn.final.1 ▸ hfin
      have ⟨h2, h3⟩ := hs.final n g hg hf
      refine ⟨hn.final.2 hf h2, fun hend => ?_⟩
      rcases hn.ended.1 hend with ho | ⟨hw, he⟩
      · rw [hn.still ho]; exact h3 ho
      · exact (hn.closed hw he).2 h2
    | none =>
      rcases (step_new h hg).2 with h1 | ⟨_, h1, h2, h3, h4, h5, -⟩ <;> rw [hg'] at h1 <;> cases h1
      exact ⟨h5 hfin, fun hc => by rw [h3] at hc; cases hc⟩
  · cases hg : s.fibers n with
    | none =>
      rcases (step_new h hg).2 with h1 | ⟨_, h1, -, h3, -⟩ <;> rw [hg'] at h1 <;> cases h1
      rw [h3] at hend; cases hend
    | some g =>
      obtain ⟨_, h1, hn⟩ := step_fiber h hg
      rw [hg'] at h1; cases h1
      cases hk : s.fibers m with
      | none =>
        rcases (step_new h hk).2 with h1 | ⟨_, h1, -, -, h4, -, h6⟩ <;> rw [hk'] at h1 <;> cases h1
        rcases hn.ended.1 hend with ho | ⟨-, he⟩
        · have := hn.live (h4.symm.trans hu); rw [ho] at this; cases this
        · rw [h6] at he; cases he
      | some k =>
        obtain ⟨_, h1, hn'⟩ := step_fiber h hk
        rw [hk'] at h1; cases h1
        refine hn'.ended.2 (.inl ?_)
        have hu : k.under = n := hn'.under ▸ hu
        rcases hn.ended.1 hend with ho | ⟨hw, he⟩
        · exact hs.under n g m k hg ho hk hu hne
        · obtain ⟨-, -, -, -, ha, -⟩ := step_cases h
          cases e <;> simp only [Event.ends, Bool.false_eq_true] at he
          simp only [Event.who] at hw
          subst hw
          obtain ⟨p, hp⟩ := hs.tree m k hk
          have := List.all_eq_true.1 ha _ hp
          simpa [hk, hu, hne] using this

theorem run_sound [Remove Async es es'] {R : Rules es'} (tr : List (Event es')) :
    ∀ {s s' : State es α R.World}, run R s tr = some s' → Sound s → Sound s' := by
  induction tr with
  | nil => intro s s' h hs; cases h; exact hs
  | cons e tr ih =>
    intro s s' h hs
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    exact ih h2 (step_sound h1 hs)

theorem complete_ended [Remove Async es es'] {W : Type} {s : State es α W} (hs : Sound s) (hc : s.complete = true)
    {n : Nat} {g : Fiber es α} (hg : s.fibers n = some g) : g.ended = true := by
  obtain ⟨p, hp⟩ := hs.tree n g hg
  simpa [State.gone, hg] using List.all_eq_true.1 hc _ hp

/-- **Every finalizer is started exactly once.** In a run in which every fiber
has ended, each fiber started as many finalizers as it registered; each start
takes the newest off its list, so none is started twice. -/
theorem finalizers_once [Remove Async es es'] {R : Rules es'} {x : Pending es α} {tr : List (Event es')}
    {s : State es α R.World} (h : replay R x tr = some s) (hc : s.complete = true) (n : Nat) :
    tr.countP (·.takes n) = tr.countP (·.guards n) := by
  have hs := run_sound tr h (sound_start R x)
  have h1 := run_fins n tr h
  have h2 : (start R x).left n = 0 := by
    by_cases hn : n = 0 <;> simp [State.left, start, hn]
  have h3 : s.left n = 0 := by
    simp only [State.left]
    split
    · next g hg => rw [hs.fins n g hg (complete_ended hs hc hg)]; rfl
    · rfl
  omega

/-- **A finalizer is never cut short**: one that has ended ran to its end. -/
theorem final_completes [Remove Async es es'] {R : Rules es'} {x : Pending es α} {tr : List (Event es')}
    {s : State es α R.World} (h : replay R x tr = some s) {n : Nat} {g : Fiber es α} (hg : s.fibers n = some g)
    (hf : g.final = true) (hend : g.ended = true) : g.finished = true :=
  ((run_sound tr h (sound_start R x)).final n g hg hf).2 hend

/-- **No fiber outlives the one that started it**: at any point of a run, if a
fiber has ended, so have all that it started, its finalizers included. -/
theorem ended_children [Remove Async es es'] {R : Rules es'} {x : Pending es α} {tr : List (Event es')}
    {s : State es α R.World} (h : replay R x tr = some s) {n m : Nat} {g k : Fiber es α} (hg : s.fibers n = some g)
    (hend : g.ended = true) (hk : s.fibers m = some k) (hu : k.under = n) (hne : m ≠ n) : k.ended = true :=
  (run_sound tr h (sound_start R x)).under n g m k hg hend hk hu hne

end Ele.Trace
