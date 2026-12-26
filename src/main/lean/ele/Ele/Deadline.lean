import Ele.Permits

/-!
# A timeout ends by its deadline

`Async.timeout ε ms x` is a race of two fibers: one runs `x`, and the timer sleeps `ms`
milliseconds and interrupts it. The caller waits for `x` to end, and `x` may start fibers of
its own, catch failures, clean up, and wait for others. This file proves, for whole runs of
`Async.run` and of `Chan.run`, that whatever `x` does, no more than `ms` milliseconds have
passed when the timeout returns.

- `Stoppable x`: the condition on `x`. It interrupts only fibers that it started, and its
  finalizers neither sleep nor fail. A finalizer cannot be interrupted, so the timeout does
  wait for one that sleeps (`cleaned_after_timeout` in `Ele.Timeout` returns after 55 of
  50 ms). The rules `Mild.bind`, `Mild.fork`, `Mild.ensuring`, `Mild.timeout` … build it up
  along a program.
- `timeout_by_deadline`, `timeout_by_deadline_chan`: the theorem, for each scheduler.
- `Phase`: the proof. It is an invariant of `Moves`, the steps that both schedulers take.
  While the timer sleeps, time cannot pass its waking time, which is `ms` at the latest. When
  it wakes, it goes on at once, and interrupts every fiber of `x` that could still sleep:
  each is below the first one in the tree of fibers, or is a finalizer. After that nobody
  sleeps, so time stands still while the rest is cleaned up. If `x` ends first, none of its
  fibers is left, and the caller interrupts the timer.

Time is the scheduler's clock, which moves only when every fiber is blocked. So this is
about what a program waits for. How long the real runtime takes to compute is measured, not
proved. The theorem is about the results a run gives: one that never returns, because a
finalizer waits for something that never comes, gives none.
-/

namespace Ele.Trace
open Async (Sched descendants busy)

variable {es es₁ es₂ : List Sig} {α : Type}

/-! ## Who an interruption reaches -/

/-- `n` is `i`, or was started by one that is below `i`. -/
inductive Below (tree : List (Nat × Nat)) (i : Nat) : Nat → Prop where
  | self : Below tree i i
  | child {n p} : (n, p) ∈ tree → Below tree i p → Below tree i n

theorem Below.more {tree tree' : List (Nat × Nat)} {i n : Nat} (h : Below tree i n) (ht : ∀ e ∈ tree, e ∈ tree') : Below tree' i n := by
  induction h with
  | self => exact .self
  | child h1 _ ih => exact .child (ht _ h1) ih

theorem countP_lt {β : Type} {p q : β → Bool} : ∀ {l : List β}, (∀ x ∈ l, p x = true → q x = true) → (∃ x ∈ l, q x = true ∧ p x = false) →
    l.countP p < l.countP q
  | [], _, ⟨_, h, _⟩ => nomatch h
  | a :: l, h, ⟨x, hx, h1, h2⟩ => by
    have hle : l.countP p ≤ l.countP q := List.countP_mono_left fun x hx => h x (List.mem_cons_of_mem _ hx)
    rw [List.countP_cons, List.countP_cons]
    rcases List.mem_cons.1 hx with rfl | hx
    · simp [h1, h2]; omega
    · have := countP_lt (fun x hx => h x (List.mem_cons_of_mem _ hx)) ⟨x, hx, h1, h2⟩
      have := h a List.mem_cons_self
      cases hp : p a <;> cases hq : q a <;> simp_all <;> omega

theorem grow_mem (tree : List (Nat × Nat)) : ∀ (n : Nat) (acc : List Nat), ∀ i ∈ acc, i ∈ descendants.grow tree n acc
  | 0, _, _, h => h
  | n + 1, acc, i, h => by
    unfold descendants.grow
    split
    · exact h
    · exact grow_mem tree n _ i (List.mem_append_left _ h)

theorem grow_closed (tree : List (Nat × Nat)) : ∀ (n : Nat) (acc : List Nat), tree.countP (fun e => !acc.contains e.1) ≤ n →
    ∀ e ∈ tree, e.2 ∈ descendants.grow tree n acc → e.1 ∈ descendants.grow tree n acc
  | 0, acc, h, e, he, _ => by
    have := List.countP_eq_zero.1 (Nat.le_zero.1 h) e he
    simpa [descendants.grow] using this
  | n + 1, acc, h, e, he, hp => by
    unfold descendants.grow at hp ⊢
    split at hp
    · next hnil =>
      rw [List.map_eq_nil_iff, List.filter_eq_nil_iff] at hnil
      have := hnil e he
      simp only [Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true', not_and, Bool.not_eq_false] at this
      simpa using this hp
    · next hne =>
      simp only
      refine grow_closed tree n _ ?_ e he hp
      refine Nat.le_of_lt_succ (Nat.lt_of_lt_of_le (countP_lt (fun x _ hx => ?_) ?_) h)
      · simp only [List.contains_append, Bool.not_or, Bool.and_eq_true] at hx; exact hx.1
      · obtain ⟨a, ha⟩ := List.exists_mem_of_ne_nil _ hne
        obtain ⟨x, hx, rfl⟩ := List.mem_map.1 ha
        have h1 := (List.mem_filter.1 hx).2
        simp only [Bool.and_eq_true] at h1
        exact ⟨x, (List.mem_filter.1 hx).1, h1.2, by
          simp only [List.contains_append, Bool.not_or, Bool.and_eq_false_iff, Bool.not_eq_false']
          exact .inr (List.contains_iff_mem.2 ha)⟩

/-- An interruption of `i` reaches every fiber below it. -/
theorem descendants_below {tree : List (Nat × Nat)} {i n : Nat} {ids : List Nat} (hi : i ∈ ids) (h : Below tree i n) :
    n ∈ descendants tree ids := by
  induction h with
  | self => exact grow_mem _ _ _ _ hi
  | child h1 _ ih => exact grow_closed _ _ _ List.countP_le_length _ h1 ih

/-- It reaches none of `out`, if it names none of them, and others started none of them. -/
theorem descendants_out {tree : List (Nat × Nat)} {out : Nat → Prop} (ht : ∀ e ∈ tree, out e.1 → out e.2) {ids : List Nat}
    (hi : ∀ i ∈ ids, ¬ out i) : ∀ n ∈ descendants tree ids, ¬ out n := by
  have : ∀ (n : Nat) (acc : List Nat), (∀ i ∈ acc, ¬ out i) → ∀ i ∈ descendants.grow tree n acc, ¬ out i := by
    intro n
    induction n with
    | zero => exact fun _ h => h
    | succ n ih =>
      intro acc h
      unfold descendants.grow
      split
      · exact h
      · refine ih _ fun i hi => ?_
        rcases List.mem_append.1 hi with hi | hi
        · exact h i hi
        · obtain ⟨x, hx, rfl⟩ := List.mem_map.1 hi
          obtain ⟨h1, h2⟩ := List.mem_filter.1 hx
          simp only [Bool.and_eq_true, List.contains_iff_mem] at h2
          exact fun ho => h _ h2.1 (ht _ h1 ho)
  exact this _ _ hi

/-! ## Programs that a timeout can stop -/

/-- What `spawn` and `release` say about the new fiber: it is none of `out`. -/
def fresh (out : Nat → Prop) : (o : AsyncOp) → Async.Ret o → Prop
  | .spawn, y => ¬ out y.2
  | .release, y => ¬ out y
  | _, _ => True

/-- The program fails with nothing that a caller could catch, and unless `r`, it ends in
`done` and never returns. -/
inductive Sure [ra : Remove Async es es₁] (r : Bool) : Pending es α → Prop where
  | pure (a : α) : r = true → Sure r (.pure a)
  | done {u k h} : ra.view u = .hit .done h → Sure r (.suspend u k)
  | step {u k} : Nonempty (Union.Ret es u) → (∀ y, Sure r (k y)) → Sure r (.suspend u k)

/-- The program names none of `out` in an `interrupt`, its finalizers do not sleep, and
unless `b`, nor does it. -/
inductive Mild [ra : Remove Async es es₁] (out : Nat → Prop) : Bool → Pending es α → Prop where
  | pure {b} (a : α) : Mild out b (.pure a)
  | async {b u k o h} : ra.view u = .hit o h → o ≠ .guard → (∀ ids, o = .interrupt ids → ∀ i ∈ ids, ¬ out i) →
      (b = false → ∀ ms, o ≠ .sleep ms) → (∀ y, fresh out o (cast h y) → Mild out b (k y)) → Mild out b (.suspend u k)
  | guard {b u k h} : ra.view u = .hit .guard h → Mild out b (k (cast h.symm false)) → Mild out false (k (cast h.symm true)) →
      Sure (es₁ := es₁) false (k (cast h.symm true)) →
      Mild out b (.suspend u k)
  | other {b u k u₁ h₁} : ra.view u = .miss u₁ h₁ → (∀ y, Mild out b (k y)) → Mild out b (.suspend u k)

theorem Mild.up [ra : Remove Async es es₁] {out : Nat → Prop} {b : Bool} {x : Pending es α} (h : Mild (es₁ := es₁) out b x) :
    Mild (es₁ := es₁) out true x := by
  induction h with
  | pure a => exact .pure a
  | async h1 h2 h3 _ _ ih => exact .async h1 h2 h3 nofun ih
  | guard h1 _ h2 h3 ih _ => exact .guard h1 ih h2 h3
  | other h1 _ ih => exact .other h1 ih

/-! ## The fibers of the program that has the limit -/

/-- The two fibers that the program must not interrupt: the caller, 0, and the timer. -/
def outer (T : Nat) (n : Nat) : Prop := n = 0 ∨ n = T

/-- A fiber of the program itself, beside the timer `T`. -/
structure Inner [Remove Async es es₁] (T : Nat) (tree : List (Nat × Nat)) (q : List (Async.Fiber es α)) (g : Async.Fiber es α) : Prop where
  mild  : Mild (es₁ := es₁) (outer T) true g.comp
  fins  : ∀ c ∈ g.fins, Mild (es₁ := es₁) (outer T) false c
  /-- An interruption of the program's first fiber, 1, reaches it, or it never sleeps. -/
  kin   : (Below tree 1 g.id ∧ g.final = false) ∨ (Mild (es₁ := es₁) (outer T) false g.comp ∧ g.wake = none)
  awake : g.stopped = true → g.wake = none
  /-- Another one of the program waits for it. -/
  under : g.id = 1 ∨ (g.under < g.id ∧ ¬ outer T g.under ∧ ∃ h ∈ q, h.id = g.under)

structure Kin [Remove Async es es₁] (T : Nat) (s : Sched es α) : Prop where
  nodup : (s.queue.map (·.id)).Nodup
  lt    : ∀ g ∈ s.queue, g.id < s.next
  tree  : ∀ e ∈ s.tree, (outer T e.1 → outer T e.2) ∧ e.1 < s.next
  one   : 1 < s.next
  inner : ∀ g ∈ s.queue, ¬ outer T g.id → Inner (es₁ := es₁) T s.tree s.queue g

theorem Kin.perm [Remove Async es es₁] {T : Nat} {s s' : Sched es α} (h : Kin (es₁ := es₁) T s) (hq : s'.queue.Perm s.queue)
    (ht : s'.tree = s.tree) (hn : s'.next = s.next) : Kin (es₁ := es₁) T s' where
  nodup := (hq.map _).nodup_iff.2 h.nodup
  lt g hg := hn ▸ h.lt g (hq.mem_iff.1 hg)
  tree e he := by rw [hn]; exact h.tree e (ht ▸ he)
  one := hn ▸ h.one
  inner g hg ho := by
    have := h.inner g (hq.mem_iff.1 hg) ho
    rw [ht]
    exact ⟨this.mild, this.fins, this.kin, this.awake, this.under.imp_right fun ⟨h1, h2, k, hk, h3⟩ => ⟨h1, h2, k, hq.mem_iff.2 hk, h3⟩⟩

/-- The first fiber goes on as `f'`. -/
theorem Kin.next [Remove Async es es₁] {T : Nat} {s : Sched es α} (h : Kin (es₁ := es₁) T s) {f f' : Async.Fiber es α}
    {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (hi : f'.id = f.id) (hu : f'.under = f.under) (hl : f'.final = f.final)
    (hf : ¬ outer T f.id → Inner (es₁ := es₁) T s.tree s.queue f → Mild (es₁ := es₁) (outer T) true f'.comp ∧
      (∀ c ∈ f'.fins, Mild (es₁ := es₁) (outer T) false c) ∧
      ((Below s.tree 1 f.id ∧ f.final = false) ∨ (Mild (es₁ := es₁) (outer T) false f'.comp ∧ f'.wake = none)) ∧ (f'.stopped = true → f'.wake = none)) :
    Kin (es₁ := es₁) T { s with queue := f' :: rest } where
  nodup := by have := h.nodup; rw [hq] at this; simpa [hi] using this
  lt g hg := by
    rcases List.mem_cons.1 hg with rfl | hg
    · exact hi ▸ h.lt f (by rw [hq]; exact List.mem_cons_self)
    · exact h.lt g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
  tree := h.tree
  one := h.one
  inner g hg ho := by
    have wait : ∀ n, (∃ k ∈ s.queue, k.id = n) → ∃ k ∈ f' :: rest, k.id = n := by
      rintro n ⟨k, hk, rfl⟩
      rw [hq] at hk
      rcases List.mem_cons.1 hk with rfl | hk
      · exact ⟨f', List.mem_cons_self, hi⟩
      · exact ⟨k, List.mem_cons_of_mem _ hk, rfl⟩
    rcases List.mem_cons.1 hg with rfl | hg
    · rw [hi] at ho
      have hin := h.inner f (by rw [hq]; exact List.mem_cons_self) ho
      obtain ⟨h1, h2, h3, h4⟩ := hf ho hin
      exact ⟨h1, h2, by rw [hi, hl]; exact h3, h4, by rw [hi, hu]; exact hin.under.imp_right fun ⟨a, b, c⟩ => ⟨a, b, wait _ c⟩⟩
    · have hin := h.inner g (by rw [hq]; exact List.mem_cons_of_mem _ hg) ho
      exact ⟨hin.mild, hin.fins, hin.kin, hin.awake, hin.under.imp_right fun ⟨a, b, c⟩ => ⟨a, b, wait _ c⟩⟩

/-- A fiber starts. -/
theorem Kin.add [Remove Async es es₁] {T : Nat} {s : Sched es α} (h : Kin (es₁ := es₁) T s) {c : Async.Fiber es α} (hc : c.id = s.next) {p : Nat}
    (ht : outer T s.next → outer T p)
    (hin : ¬ outer T s.next → Mild (es₁ := es₁) (outer T) true c.comp ∧ (∀ x ∈ c.fins, Mild (es₁ := es₁) (outer T) false x) ∧
      ((Below s.tree 1 p ∧ c.final = false) ∨ (Mild (es₁ := es₁) (outer T) false c.comp ∧ c.wake = none)) ∧ (c.stopped = true → c.wake = none) ∧
      ¬ outer T c.under ∧ ∃ k ∈ s.queue, k.id = c.under) :
    Kin (es₁ := es₁) T { s with next := s.next + 1, tree := (s.next, p) :: s.tree, queue := c :: s.queue } where
  nodup := by
    simp only [List.map_cons, List.nodup_cons, List.mem_map, not_exists, not_and]
    exact ⟨fun g hg he => by have := h.lt g hg; omega, h.nodup⟩
  lt g hg := by
    show g.id < s.next + 1
    rcases List.mem_cons.1 hg with rfl | hg
    · omega
    · have := h.lt g hg; omega
  tree e he := by
    show _ ∧ e.1 < s.next + 1
    rcases List.mem_cons.1 he with rfl | he
    · exact ⟨ht, Nat.lt_succ_self _⟩
    · exact ⟨(h.tree e he).1, Nat.lt_succ_of_lt (h.tree e he).2⟩
  one := Nat.lt_succ_of_lt h.one
  inner g hg ho := by
    have more : ∀ {n}, Below s.tree 1 n → Below ((s.next, p) :: s.tree) 1 n := fun h => h.more fun _ => List.mem_cons_of_mem _
    rcases List.mem_cons.1 hg with rfl | hg
    · rw [hc] at ho
      obtain ⟨h1, h2, h3, h4, h5, k, hk, h6⟩ := hin ho
      exact ⟨h1, h2, h3.imp_left fun ⟨h, hl⟩ => ⟨by rw [hc]; exact .child List.mem_cons_self (more h), hl⟩, h4,
        .inr ⟨by have := h.lt k hk; omega, h5, k, List.mem_cons_of_mem _ hk, h6⟩⟩
    · have hin := h.inner g hg ho
      exact ⟨hin.mild, hin.fins, hin.kin.imp_left fun ⟨h, hl⟩ => ⟨more h, hl⟩, hin.awake,
        hin.under.imp_right fun ⟨a, b, k, hk, e⟩ => ⟨a, b, k, List.mem_cons_of_mem _ hk, e⟩⟩

/-- The first fiber ends. -/
theorem Kin.drop [Remove Async es es₁] {T : Nat} {s : Sched es α} (h : Kin (es₁ := es₁) T s) {f : Async.Fiber es α}
    {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (hb : busy s.queue f.id = false) (r : Option α) :
    Kin (es₁ := es₁) T { s with res := r, queue := rest } where
  nodup := by have := h.nodup; rw [hq] at this; exact (List.nodup_cons.1 this).2
  lt g hg := h.lt g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
  tree := h.tree
  one := h.one
  inner g hg ho := by
    have hg' : g ∈ s.queue := by rw [hq]; exact List.mem_cons_of_mem _ hg
    have hin := h.inner g hg' ho
    refine ⟨hin.mild, hin.fins, hin.kin, hin.awake, hin.under.imp_right fun ⟨a, b, k, hk, e⟩ => ⟨a, b, k, ?_, e⟩⟩
    rw [hq] at hk
    rcases List.mem_cons.1 hk with rfl | hk
    · exfalso
      have hne : g.id ≠ k.id := by omega
      have := List.any_eq_false.1 hb g hg'
      exact hne (by simpa [← e] using this)
    · exact hk

theorem interrupt_same (g : Async.Fiber es α) (gone : List Nat) : (g.interrupt gone).id = g.id ∧ (g.interrupt gone).under = g.under ∧
    (g.interrupt gone).comp = g.comp ∧ (g.interrupt gone).fins = g.fins ∧ (g.interrupt gone).final = g.final ∧ ((g.interrupt gone).wake = none ∨ (g.interrupt gone).wake = g.wake) ∧
    ((g.interrupt gone).stopped = true → (g.interrupt gone).wake = none ∨ g.stopped = true) := by
  unfold Async.Fiber.interrupt; split <;> simp; exact Or.inr

theorem Kin.interrupt [Remove Async es es₁] {T : Nat} {s : Sched es α} (h : Kin (es₁ := es₁) T s) (gone : List Nat) :
    Kin (es₁ := es₁) T { s with queue := s.queue.map (·.interrupt gone) } where
  nodup := by simpa [List.map_map, Function.comp_def, (interrupt_same _ gone).1] using h.nodup
  lt g hg := by
    obtain ⟨g, hg', rfl⟩ := List.mem_map.1 hg
    rw [(interrupt_same g gone).1]; exact h.lt g hg'
  tree := h.tree
  one := h.one
  inner g hg ho := by
    obtain ⟨g, hg', rfl⟩ := List.mem_map.1 hg
    obtain ⟨h1, h2, h3, h4, hl, h5, h6⟩ := interrupt_same g gone
    rw [h1] at ho
    have hin := h.inner g hg' ho
    refine ⟨h3 ▸ hin.mild, h4 ▸ hin.fins, ?_, fun hs => ?_, ?_⟩
    · rw [h1, h3, hl]; exact hin.kin.imp_right fun ⟨a, b⟩ => ⟨a, by rcases h5 with h5 | h5 <;> rw [h5]; exact b⟩
    · rcases h6 hs with h6 | h6
      · exact h6
      · rcases h5 with h5 | h5 <;> rw [h5]; exact hin.awake h6
    · rw [h1, h2]
      exact hin.under.imp_right fun ⟨a, b, k, hk, e⟩ => ⟨a, b, _, List.mem_map_of_mem hk, (interrupt_same k gone).1.trans e⟩

theorem head_or {T : Nat} {f g : Async.Fiber es α} {q : List (Async.Fiber es α)} {n m : Nat} (h : g ∈ f :: q) (hi : f.id = n) :
    g ∈ q ∨ g.id = n ∨ (g.id = m ∧ ¬ outer T m) := (List.mem_cons.1 h).symm.imp_right fun h => .inl (by rw [h]; exact hi)

/-- What a step of the program itself leaves alone. -/
structure Aside (T : Nat) (s s' : Sched es α) : Prop where
  now   : s'.now = s.now
  next  : s.next ≤ s'.next
  outer : ∀ g, outer T g.id → (g ∈ s'.queue ↔ g ∈ s.queue)

/-- A step by a fiber of the program. -/
theorem Kin.step [ra : Remove Async es es₁] {T : Nat} {s s' : Sched es α} (h : Kin (es₁ := es₁) T s) (hT : s'.next ≠ s.next → T ≠ s.next)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (ho : ¬ outer T f.id)
    (hs : Turn (es₁ := es₁) s f rest s') :
    Kin (es₁ := es₁) T s' ∧ Aside T s s' := by
  have hmem : f ∈ s.queue := by rw [hq]; exact List.mem_cons_self
  have hin := h.inner f hmem ho
  have hone := h.one
  have hnew : s'.next ≠ s.next → ¬ outer T s.next := fun hn he => by have := hT hn; rcases he with he | he <;> omega
  -- Fibers other than `f` and the new one are where they were.
  have keep : ∀ {q : List (Async.Fiber es α)}, (∀ g, g ∈ q → g ∈ rest ∨ g.id = f.id ∨ (g.id = s.next ∧ ¬ outer T s.next)) → (∀ g ∈ rest, g ∈ q) →
      ∀ g, outer T g.id → (g ∈ q ↔ g ∈ s.queue) := fun {q} h1 h2 g hg => by
    rw [hq]
    constructor
    · intro hm
      rcases h1 g hm with h1 | h1 | h1
      · exact List.mem_cons_of_mem _ h1
      · exact absurd (h1 ▸ hg) ho
      · exact absurd (h1.1 ▸ hg) h1.2
    · intro hm
      rcases List.mem_cons.1 hm with rfl | hm
      · exact absurd hg ho
      · exact h2 g hm
  rcases hs with ⟨hov, hb, rfl⟩ | ⟨u, k, o, hr, hov, -, hc, hv, rfl⟩ | ⟨u, k, u₁, hr, y, hov, hc, hv, rfl⟩
  · -- It closes.
    unfold Async.Sched.close
    cases hf : f.fins with
    | nil => exact ⟨h.drop hq hb _, rfl, Nat.le_refl _, keep (fun g hg => .inl hg) (fun g hg => hg)⟩
    | cons c cs =>
      have hnew := hnew (by unfold Async.Sched.close; rw [hf]; exact Nat.succ_ne_self _)
      have h1 := h.next (f' := { f with fins := cs }) hq rfl rfl rfl fun _ hin =>
        ⟨hin.mild, fun x hx => hin.fins x (by rw [hf]; exact List.mem_cons_of_mem _ hx), hin.kin, hin.awake⟩
      have hcm := hin.fins c (by rw [hf]; exact List.mem_cons_self)
      have h2 := h1.add (c := { id := s.next, parent := s.next, under := f.id, comp := c, final := true }) rfl (p := s.next) id
        fun _ => ⟨hcm.up, nofun, .inr ⟨hcm, rfl⟩, nofun, ho, _, List.mem_cons_self, rfl⟩
      refine ⟨h2.perm ?_ rfl rfl, rfl, Nat.le_succ _, keep ?_ ?_⟩
      · exact (List.perm_append_singleton _ _).cons _
      · intro g hg
        simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
        rcases hg with rfl | hg | rfl
        · exact .inr (.inr ⟨rfl, hnew⟩)
        · exact .inl hg
        · exact .inr (.inl rfl)
      · intro g hg; simp [hg]
  · have hm := hin.mild
    rw [hc] at hm
    -- It goes on, awake, with what `m` says of it.
    have go : ∀ {c' : Pending es α}, (∀ b, Mild (es₁ := es₁) (outer T) b f.comp → Mild (es₁ := es₁) (outer T) b c') →
        Kin (es₁ := es₁) T { s with queue := { f with comp := c' } :: rest } := fun {c'} hc' =>
      h.next (f' := { f with comp := c' }) hq rfl rfl rfl fun _ hin =>
        ⟨hc' _ hin.mild, hin.fins, hin.kin.imp_right fun ⟨a, b⟩ => ⟨hc' _ a, b⟩, hin.awake⟩
    have cont : ∀ (y : Async.Ret o), o ≠ .guard → fresh (outer T) o y → ∀ b, Mild (es₁ := es₁) (outer T) b f.comp →
        Mild (es₁ := es₁) (outer T) b (k (cast hr.symm y)) := by
      intro y hg hy b hb
      rw [hc] at hb
      cases hb with
      | async hv' _ _ _ hk => rw [hv] at hv'; cases hv'; exact hk _ (by simpa using hy)
      | guard hv' => rw [hv] at hv'; cases hv'; exact absurd rfl hg
      | other hv' => rw [hv] at hv'; cases hv'
    have plain : ∀ (c' : Pending es α), Aside T s { s with queue := { f with comp := c' } :: rest } := fun c' =>
      ⟨rfl, Nat.le_refl _, keep (fun g hg => head_or hg rfl) (fun g hg => List.mem_cons_of_mem _ hg)⟩
    have child : ¬ outer T s.next → ∀ (c' d : Pending es α), (∀ b, Mild (es₁ := es₁) (outer T) b f.comp → Mild (es₁ := es₁) (outer T) b c') →
        (∀ b, Mild (es₁ := es₁) (outer T) b f.comp → Mild (es₁ := es₁) (outer T) b d) →
        Kin (es₁ := es₁) T { s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
                                    queue := { f with comp := c' } :: rest ++ [{ id := s.next, parent := f.id, under := f.id, comp := d }] } ∧
        Aside T s { s with next := s.next + 1, tree := (s.next, f.id) :: s.tree,
                           queue := { f with comp := c' } :: rest ++ [{ id := s.next, parent := f.id, under := f.id, comp := d }] } := by
      intro hnew c' d h1 h2
      have h3 := (go h1).add (c := { id := s.next, parent := f.id, under := f.id, comp := d }) rfl (p := f.id) (fun he => absurd he hnew)
        fun _ => ⟨h2 _ hin.mild, nofun, (hin.kin.imp_left fun h => ⟨h.1, rfl⟩).imp_right fun ⟨a, _⟩ => ⟨h2 _ a, rfl⟩, nofun, ho, _, List.mem_cons_self, rfl⟩
      refine ⟨h3.perm List.perm_append_comm rfl rfl, rfl, Nat.le_succ _, keep ?_ ?_⟩
      · intro g hg
        simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
        rcases hg with rfl | hg | rfl
        · exact .inr (.inl rfl)
        · exact .inl hg
        · exact .inr (.inr ⟨rfl, hnew⟩)
      · intro g hg; simp [hg]
    cases o with
    | fork => exact child (hnew (Nat.succ_ne_self _)) _ _ (cont false nofun trivial) (cont true nofun trivial)
    | spawn =>
      have hnew := hnew (Nat.succ_ne_self _)
      exact child hnew _ _ (cont (false, s.next) nofun hnew) (cont (true, s.next) nofun hnew)
    | yield =>
      have h1 := go (cont () nofun trivial)
      refine ⟨h1.perm List.perm_append_comm rfl rfl, rfl, Nat.le_refl _, keep ?_ ?_⟩
      · intro g hg
        simp only [Async.Sched.act, List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hg
        exact hg.imp_right fun h => .inl (by rw [h])
      · intro g hg; simp [Async.Sched.act, hg]
    | sleep ms =>
      cases hw : f.wake with
      | none =>
        simp only [Async.Sched.act, hw]
        have hst : f.stopped = false := by simpa [Async.Fiber.over, Async.over, hc, hv] using hov
        have h1 := h.next (f' := { f with wake := some (s.now + ms) }) hq rfl rfl rfl fun _ hin =>
          ⟨hin.mild, hin.fins, .inl (hin.kin.resolve_right fun ⟨a, _⟩ => by
            rw [hc] at a
            cases a with
            | async hv' _ _ hn _ => rw [hv] at hv'; cases hv'; exact hn rfl _ rfl
            | guard hv' => rw [hv] at hv'; cases hv'
            | other hv' => rw [hv] at hv'; cases hv'), fun h => by rw [show f.stopped = true from h] at hst; cases hst⟩
        refine ⟨h1.perm List.perm_append_comm rfl rfl, rfl, Nat.le_refl _, keep ?_ ?_⟩
        · intro g hg
          simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hg
          exact hg.imp_right fun h => .inl (by rw [h])
        · intro g hg; simp [hg]
      | some w =>
        simp only [Async.Sched.act, hw]
        have hc' := cont () nofun trivial
        refine ⟨h.next (f' := { f with comp := k (cast hr.symm ()), wake := none }) hq rfl rfl rfl fun _ hin =>
          ⟨hc' _ hin.mild, hin.fins, hin.kin.imp_right fun ⟨a, _⟩ => ⟨hc' _ a, rfl⟩, fun _ => rfl⟩, rfl, Nat.le_refl _, keep ?_ ?_⟩
        · exact fun g hg => head_or hg rfl
        · exact fun g hg => List.mem_cons_of_mem _ hg
    | now => exact ⟨go (cont s.now nofun trivial), plain _⟩
    | awaitAll | join => exact ⟨go (cont () nofun trivial), plain _⟩
    | done => simp [Async.Fiber.over, Async.over, hc, hv] at hov
    | interrupt ids =>
      have hids : ∀ i ∈ ids, ¬ outer T i := by
        cases hm with
        | async hv' _ hi _ _ => rw [hv] at hv'; cases hv'; exact hi _ rfl
        | guard hv' => rw [hv] at hv'; cases hv'
        | other hv' => rw [hv] at hv'; cases hv'
      have hout := descendants_out (out := outer T) (fun e he => (h.tree e he).1) hids
      have h1 := (go (cont () nofun trivial)).interrupt (descendants s.tree ids)
      have h2 := plain (k (cast hr.symm ()))
      have stays : ∀ g : Async.Fiber es α, outer T g.id → g.interrupt (descendants s.tree ids) = g := fun g hg => by
        have : (descendants s.tree ids).contains g.id = false := by
          cases hc : (descendants s.tree ids).contains g.id with
          | false => rfl
          | true => exact absurd hg (hout _ (List.contains_iff_mem.1 hc))
        simp only [Async.Fiber.interrupt, this, Bool.false_and, Bool.false_eq_true, ite_false]
      refine ⟨h1, rfl, Nat.le_refl _, fun g hg => ?_⟩
      refine .trans ?_ (h2.outer g hg)
      simp only [Async.Sched.act, List.mem_map]
      constructor
      · rintro ⟨g', hg', rfl⟩
        rw [(interrupt_same g' _).1] at hg
        rw [stays g' hg]; exact hg'
      · exact fun hm => ⟨g, hm, stays g hg⟩
    | guard =>
      have h1 : Mild (es₁ := es₁) (outer T) true (k (cast hr.symm false)) ∧ Mild (es₁ := es₁) (outer T) false (k (cast hr.symm true)) := by
        cases hm with
        | async hv' hg => rw [hv] at hv'; cases hv'; exact absurd rfl hg
        | guard hv' a b _ => rw [hv] at hv'; cases hv'; exact ⟨a, b⟩
        | other hv' => rw [hv] at hv'; cases hv'
      have h2 : Mild (es₁ := es₁) (outer T) false f.comp → Mild (es₁ := es₁) (outer T) false (k (cast hr.symm false)) := by
        intro a
        rw [hc] at a
        cases a with
        | async hv' hg => rw [hv] at hv'; cases hv'; exact absurd rfl hg
        | guard hv' a b _ => rw [hv] at hv'; cases hv'; exact a
        | other hv' => rw [hv] at hv'; cases hv'
      refine ⟨h.next (f' := { f with comp := k (cast hr.symm false), fins := k (cast hr.symm true) :: f.fins }) hq rfl rfl rfl fun _ hin =>
        ⟨h1.1, fun x hx => ?_, hin.kin.imp_right fun ⟨a, b⟩ => ⟨h2 a, b⟩, hin.awake⟩, rfl, Nat.le_refl _,
        keep (fun g hg => head_or hg rfl) (fun g hg => List.mem_cons_of_mem _ hg)⟩
      rcases List.mem_cons.1 hx with rfl | hx
      · exact h1.2
      · exact hin.fins x hx
    | release =>
      cases hf : f.fins with
      | nil => simp only [Async.Sched.act, hf]; exact ⟨h, rfl, Nat.le_refl _, fun _ _ => .rfl⟩
      | cons c cs =>
        have hnew := hnew (by simp only [Async.Sched.act, hf]; exact Nat.succ_ne_self _)
        simp only [Async.Sched.act, hf]
        have hc' := cont s.next nofun hnew
        have h1 := h.next (f' := { f with comp := k (cast hr.symm s.next), fins := cs }) hq rfl rfl rfl fun _ hin =>
          ⟨hc' _ hin.mild, fun x hx => hin.fins x (by rw [hf]; exact List.mem_cons_of_mem _ hx), hin.kin.imp_right fun ⟨a, b⟩ => ⟨hc' _ a, b⟩, hin.awake⟩
        have hcm := hin.fins c (by rw [hf]; exact List.mem_cons_self)
        have h2 := h1.add (c := { id := s.next, parent := s.next, under := f.id, comp := c, final := true }) rfl (p := s.next) id
          fun _ => ⟨hcm.up, nofun, .inr ⟨hcm, rfl⟩, nofun, ho, _, List.mem_cons_self, rfl⟩
        refine ⟨h2, rfl, Nat.le_succ _, keep ?_ ?_⟩
        · intro g hg
          simp only [List.mem_cons] at hg
          rcases hg with rfl | rfl | hg
          · exact .inr (.inr ⟨rfl, hnew⟩)
          · exact .inr (.inl rfl)
          · exact .inl hg
        · intro g hg; simp [hg]
  · have hc' : ∀ b, Mild (es₁ := es₁) (outer T) b f.comp → Mild (es₁ := es₁) (outer T) b (k y) := by
      intro b hb
      rw [hc] at hb
      cases hb with
      | async hv' | guard hv' => rw [hv] at hv'; cases hv'
      | other hv' hk => exact hk _
    exact ⟨h.next (f' := { f with comp := k y }) hq rfl rfl rfl fun _ hin =>
        ⟨hc' _ hin.mild, hin.fins, hin.kin.imp_right fun ⟨a, b⟩ => ⟨hc' _ a, b⟩, hin.awake⟩, rfl, Nat.le_refl _,
      keep (fun g hg => head_or hg rfl) (fun g hg => List.mem_cons_of_mem _ hg)⟩

/-! ## The caller and the timer -/

/-- `x` performs `o` next, and goes on as `P` says. -/
def Does [ra : Remove Async es es₁] (o : AsyncOp) (P : Async.Ret o → Pending es α → Prop) (x : Pending es α) : Prop :=
  ∃ u k h, x = .suspend u k ∧ ra.view u = .hit o h ∧ ∀ y, P y (k (cast h.symm y))

/-- It interrupts fiber `i`, and then never sleeps. -/
def Interrupts [Remove Async es es₁] (i : Nat) : Pending es α → Prop :=
  Does (es₁ := es₁) (.interrupt [i]) fun _ => Mild (es₁ := es₁) (fun _ => False) false
/-- It joins fiber 1 and interrupts fiber `T`. -/
def Joins [Remove Async es es₁] (T : Nat) : Pending es α → Prop := Does (es₁ := es₁) (.join [1]) fun _ => Interrupts (es₁ := es₁) T
def Yields [Remove Async es es₁] : Pending es α → Prop := Does (es₁ := es₁) .yield fun _ => Interrupts (es₁ := es₁) 1
/-- The timer. -/
def Naps [Remove Async es es₁] (ms : Nat) : Pending es α → Prop := Does (es₁ := es₁) (.sleep ms) fun _ => Yields (es₁ := es₁)
/-- It starts the timer. -/
def Arms [Remove Async es es₁] (ms : Nat) : Pending es α → Prop :=
  Does (es₁ := es₁) .spawn fun y x => if y.1 then Naps (es₁ := es₁) ms x else Joins (es₁ := es₁) y.2 x
/-- It starts the program that has the limit, and then the timer. -/
def Begins [Remove Async es es₁] (ms : Nat) : Pending es α → Prop :=
  Does (es₁ := es₁) .spawn fun y x => y.2 = 1 →
    if y.1 then ∀ T, T ≠ 0 → T ≠ 1 → Mild (es₁ := es₁) (outer T) true x else Arms (es₁ := es₁) ms x
/-- It looks at the clock before. -/
def Looks [Remove Async es es₁] (ms : Nat) : Pending es α → Prop := Does (es₁ := es₁) .now fun _ => Begins (es₁ := es₁) ms

/-- A fiber that nobody interrupted, that has no finalizers and is none. -/
def Plain (g : Async.Fiber es α) : Prop := g.stopped = false ∧ g.fins = [] ∧ g.final = false

/-- It never sleeps again. -/
def Still [Remove Async es es₁] (T : Nat) (x : Pending es α) : Prop :=
  Mild (es₁ := es₁) (outer T) false x ∨ Mild (es₁ := es₁) (fun _ => False) false x

/-- It never sleeps again, or was stopped and can only start a finalizer. -/
def Quiet [Remove Async es es₁] (T : Nat) (g : Async.Fiber es α) : Prop :=
  Still (es₁ := es₁) T g.comp ∨ (g.stopped = true ∧ (g.over = true ∨ Mild (es₁ := es₁) (outer T) true g.comp))

theorem Quiet.interrupt [Remove Async es es₁] {T : Nat} {g : Async.Fiber es α} (h : Quiet (es₁ := es₁) T g) (gone : List Nat) :
    Quiet (es₁ := es₁) T (g.interrupt gone) := by
  unfold Async.Fiber.interrupt
  split
  · rcases h with h | ⟨h1, h2⟩
    · exact .inl h
    · refine .inr ⟨rfl, h2.imp_left fun h => ?_⟩
      unfold Async.Fiber.over at h; rw [h1] at h; exact h
  · exact h

/-- **The course of a timeout** of `ms` milliseconds, from time 0. -/
inductive Phase [Remove Async es es₁] (ms : Nat) (s : Sched es α) : Prop where
  /-- Only the caller is there. -/
  | alone (f : Async.Fiber es α) : s.now = 0 → s.queue = [f] → f.id = 0 → f.wake = none → Plain f → s.next = 1 → s.tree = [(0, 0)] →
      Looks (es₁ := es₁) ms f.comp ∨ Begins (es₁ := es₁) ms f.comp → Phase ms s
  /-- The program has begun, and the caller is about to start the timer. -/
  | begun (f : Async.Fiber es α) : s.now = 0 → f ∈ s.queue → f.id = 0 → f.wake = none → Plain f → Arms (es₁ := es₁) ms f.comp →
      (∀ T, s.next ≤ T → Kin (es₁ := es₁) T s) → Phase ms s
  /-- The timer sleeps until `ms` at the latest, or is about to interrupt. The caller waits, or the program
  is over. -/
  | race (T : Nat) (f g : Async.Fiber es α) : s.now ≤ ms → 1 < T → T < s.next → Kin (es₁ := es₁) T s →
      f ∈ s.queue → f.id = 0 → f.wake = none → Plain f →
      (Joins (es₁ := es₁) T f.comp ∨ (Interrupts (es₁ := es₁) T f.comp ∧ ∀ h ∈ s.queue, outer T h.id)) →
      g ∈ s.queue → g.id = T → Plain g →
      ((Naps (es₁ := es₁) ms g.comp ∧ ((g.wake = none ∧ s.now = 0) ∨ ∃ w, g.wake = some w ∧ w ≤ ms)) ∨
        ((Yields (es₁ := es₁) g.comp ∨ Interrupts (es₁ := es₁) 1 g.comp) ∧ g.wake = none)) → Phase ms s
  /-- Nobody sleeps any more, so time stands still. -/
  | calm (T : Nat) : s.now ≤ ms → 0 < s.next → T < s.next →
      (∀ g ∈ s.queue, g.wake = none ∧ Quiet (es₁ := es₁) T g ∧ ∀ c ∈ g.fins, Still (es₁ := es₁) T c) → Phase ms s

theorem Phase.now_le [Remove Async es es₁] {ms : Nat} {s : Sched es α} (h : Phase (es₁ := es₁) ms s) : s.now ≤ ms := by
  cases h <;> omega

theorem Does.awake [ra : Remove Async es es₁] {o : AsyncOp} {P : Async.Ret o → Pending es α → Prop} {f : Async.Fiber es α}
    (h : Does (es₁ := es₁) o P f.comp) (hs : f.stopped = false) (ho : o ≠ .done) : f.over = false := by
  obtain ⟨u, k, h, hc, hv, -⟩ := h
  cases o <;> simp_all [Async.Fiber.over, Async.over]

/-- Such a fiber is not blocked, for the operations that wait for nobody. -/
theorem Does.free [ra : Remove Async es es₁] {o : AsyncOp} {P : Async.Ret o → Pending es α → Prop} {f : Async.Fiber es α}
    (h : Does (es₁ := es₁) o P f.comp) (hs : f.stopped = false) (hw : f.wake = none)
    (ho : (∃ ids, o = .interrupt ids) ∨ (∃ ms, o = .sleep ms) ∨ o = .spawn ∨ o = .now ∨ o = .yield) (now : Nat) (q : List (Async.Fiber es α)) :
    ¬ (f.blocked now q = true ∨ ∃ u k u₁ h, f.comp = .suspend u k ∧ ra.view u = .miss u₁ h) := by
  have hov := h.awake hs (by rintro rfl; simp at ho)
  obtain ⟨u, k, h, hc, hv, -⟩ := h
  rintro (hb | ⟨u', k', u₁, h', hc', hv'⟩)
  · rcases ho with ⟨_, rfl⟩ | ⟨_, rfl⟩ | rfl | rfl | rfl <;> simp [Async.Fiber.blocked, Async.Fiber.waits, hov, hc, hv, hw] at hb
  · rw [hc] at hc'; cases hc'; rw [hv] at hv'; cases hv'

/-- When it has its turn, it does what it was about to do. -/
theorem Does.turn [ra : Remove Async es es₁] {o : AsyncOp} {P : Async.Ret o → Pending es α → Prop} {f : Async.Fiber es α}
    (h : Does (es₁ := es₁) o P f.comp) (hs : f.stopped = false) (ho : o ≠ .done) {s s' : Sched es α} {rest : List (Async.Fiber es α)}
    (ht : Turn (es₁ := es₁) s f rest s') : ∃ k, f.blocked s.now s.queue = false ∧ s' = (s.act f rest o k).1 ∧ ∀ y, P y (k y) := by
  have hov := h.awake hs ho
  obtain ⟨u, k, h, hc, hv, hk⟩ := h
  rcases ht with ⟨h1, _⟩ | ⟨u', k', o', h', _, hb, hc', hv', rfl⟩ | ⟨u', k', u₁, h', y, _, hc', hv', _⟩
  · rw [hov] at h1; cases h1
  · rw [hc] at hc'; cases hc'; rw [hv] at hv'; cases hv'; exact ⟨_, hb, rfl, hk⟩
  · rw [hc] at hc'; cases hc'; rw [hv] at hv'; cases hv'

theorem calm_step [ra : Remove Async es es₁] {ms T : Nat} {s s' : Sched es α} (h1 : s.now ≤ ms) (h2 : 0 < s.next) (h3 : T < s.next)
    (h4 : ∀ g ∈ s.queue, g.wake = none ∧ Quiet (es₁ := es₁) T g ∧ ∀ c ∈ g.fins, Still (es₁ := es₁) T c)
    (hm : Moves (es₁ := es₁) s s') : Phase (es₁ := es₁) ms s' := by
  have hnew : ¬ outer T s.next := fun he => by rcases he with he | he <;> omega
  cases hm with
  | perm q hq => exact .calm T h1 h2 h3 fun g hg => h4 g (hq.mem_iff.1 hg)
  | wait z _ hz _ => obtain ⟨g, hg, hw⟩ := hz; rw [(h4 g hg).1] at hw; cases hw
  | @close f rest hq ho hb =>
    have hf := h4 f (by rw [hq]; exact List.mem_cons_self)
    have hr : ∀ g ∈ rest, _ := fun g hg => h4 g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
    unfold Async.Sched.close
    split
    · next c cs hfs =>
      rw [hfs] at hf
      refine .calm T h1 (Nat.succ_pos _) (Nat.lt_succ_of_lt h3) fun g hg => ?_
      simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
      rcases hg with rfl | hg | rfl
      · exact ⟨rfl, .inl (hf.2.2 c List.mem_cons_self), nofun⟩
      · exact hr g hg
      · exact ⟨hf.1, hf.2.1, fun x hx => hf.2.2 x (List.mem_cons_of_mem _ hx)⟩
    · exact .calm T h1 h2 h3 hr
  | @say f rest u k u₁ h y hq ho hc hv =>
    have hf := h4 f (by rw [hq]; exact List.mem_cons_self)
    have hs : Still (es₁ := es₁) T f.comp := hf.2.1.resolve_right fun ⟨hs, _⟩ => by
      simp [Async.Fiber.over, Async.over, hc, hv, hs] at ho
    refine .calm T h1 h2 h3 fun g hg => ?_
    rcases List.mem_cons.1 hg with rfl | hg
    · refine ⟨hf.1, .inl ?_, hf.2.2⟩
      have h := hs
      rw [hc] at h
      rcases h with h | h <;> cases h with
        | async hv' | guard hv' => rw [hv] at hv'; cases hv'
        | other hv' hk => first | exact .inl (hk _) | exact .inr (hk _)
    · exact h4 g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
  | @act f rest u k o h hq ho hb hc hv =>
    have hf := h4 f (by rw [hq]; exact List.mem_cons_self)
    have hr : ∀ g ∈ rest, _ := fun g hg => h4 g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
    obtain ⟨hw, hst, hfin⟩ := hf
    have cont : ∀ (y : Async.Ret o), o ≠ .guard → fresh (outer T) o y → Still (es₁ := es₁) T (k (cast h.symm y)) := by
      intro y hg hy
      have hst : Still (es₁ := es₁) T f.comp := hst.resolve_right fun ⟨hs, _⟩ => by
        simp only [Async.Fiber.over, Async.over, hc, hv, hs] at ho
        cases o <;> simp_all
      rw [hc] at hst
      rcases hst with hst | hst
      · left
        cases hst with
        | async hv' _ _ _ hk => rw [hv] at hv'; cases hv'; exact hk _ (by simpa using hy)
        | guard hv' => rw [hv] at hv'; cases hv'; exact absurd rfl hg
        | other hv' => rw [hv] at hv'; cases hv'
      · right
        cases hst with
        | async hv' _ _ _ hk => rw [hv] at hv'; cases hv'; exact hk _ (by unfold fresh; split <;> simp)
        | guard hv' => rw [hv] at hv'; cases hv'; exact absurd rfl hg
        | other hv' => rw [hv] at hv'; cases hv'
    cases o with
    | fork =>
      refine .calm T h1 (Nat.succ_pos _) (Nat.lt_succ_of_lt h3) fun g hg => ?_
      simp only [Async.Sched.act, List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
      rcases hg with rfl | hg | rfl
      · exact ⟨hw, .inl (cont false nofun trivial), hfin⟩
      · exact hr g hg
      · exact ⟨rfl, .inl (cont true nofun trivial), nofun⟩
    | spawn =>
      refine .calm T h1 (Nat.succ_pos _) (Nat.lt_succ_of_lt h3) fun g hg => ?_
      simp only [Async.Sched.act, List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
      rcases hg with rfl | hg | rfl
      · exact ⟨hw, .inl (cont (false, s.next) nofun hnew), hfin⟩
      · exact hr g hg
      · exact ⟨rfl, .inl (cont (true, s.next) nofun hnew), nofun⟩
    | yield =>
      refine .calm T h1 h2 h3 fun g hg => ?_
      simp only [Async.Sched.act, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
      rcases hg with hg | rfl
      · exact hr g hg
      · exact ⟨hw, .inl (cont () nofun trivial), hfin⟩
    | done => simp [Async.Fiber.over, Async.over, hc, hv] at ho
    | sleep n =>
      exfalso
      have hst : Still (es₁ := es₁) T f.comp := hst.resolve_right fun ⟨hs, _⟩ => by
        simp [Async.Fiber.over, Async.over, hc, hv, hs] at ho
      rw [hc] at hst
      rcases hst with hst | hst <;> cases hst with
        | async hv' _ _ hs => rw [hv] at hv'; cases hv'; exact hs rfl _ rfl
        | guard hv' => rw [hv] at hv'; cases hv'
        | other hv' => rw [hv] at hv'; cases hv'
    | now =>
      refine .calm T h1 h2 h3 fun g hg => ?_
      rcases List.mem_cons.1 hg with rfl | hg
      · exact ⟨hw, .inl (cont s.now nofun trivial), hfin⟩
      · exact hr g hg
    | awaitAll | join =>
      refine .calm T h1 h2 h3 fun g hg => ?_
      rcases List.mem_cons.1 hg with rfl | hg
      · exact ⟨hw, .inl (cont () nofun trivial), hfin⟩
      · exact hr g hg
    | interrupt ids =>
      refine .calm T h1 h2 h3 fun g hg => ?_
      obtain ⟨g, hg', rfl⟩ := List.mem_map.1 hg
      obtain ⟨-, -, -, i4, -, i5, -⟩ := interrupt_same g (descendants s.tree ids)
      have hg : g.wake = none ∧ Quiet (es₁ := es₁) T g ∧ ∀ c ∈ g.fins, Still (es₁ := es₁) T c := by
        rcases List.mem_cons.1 hg' with rfl | hg
        · exact ⟨hw, .inl (cont () nofun trivial), hfin⟩
        · exact hr g hg
      exact ⟨by rcases i5 with i5 | i5 <;> rw [i5]; exact hg.1, hg.2.1.interrupt _, by rw [i4]; exact hg.2.2⟩
    | guard =>
      have h5 : Quiet (es₁ := es₁) T { f with comp := k (cast h.symm false), fins := k (cast h.symm true) :: f.fins } ∧
          Still (es₁ := es₁) T (k (cast h.symm true)) := by
        have of : ∀ {out b}, Mild (es₁ := es₁) out b f.comp → Mild (es₁ := es₁) out b (k (cast h.symm false)) ∧
            Mild (es₁ := es₁) out false (k (cast h.symm true)) := by
          intro out b hm
          rw [hc] at hm
          cases hm with
          | async hv' hg => rw [hv] at hv'; cases hv'; exact absurd rfl hg
          | guard hv' a b _ => rw [hv] at hv'; cases hv'; exact ⟨a, b⟩
          | other hv' => rw [hv] at hv'; cases hv'
        rcases hst with (hm | hm) | ⟨hs, hm⟩
        · exact ⟨.inl (.inl (of hm).1), .inl (of hm).2⟩
        · exact ⟨.inl (.inr (of hm).1), .inr (of hm).2⟩
        · have hm := of (hm.resolve_left (by rw [ho]; nofun))
          exact ⟨.inr ⟨hs, .inr hm.1⟩, .inl hm.2⟩
      refine .calm T h1 h2 h3 fun g hg => ?_
      rcases List.mem_cons.1 hg with rfl | hg
      · refine ⟨hw, h5.1, fun x hx => ?_⟩
        rcases List.mem_cons.1 hx with rfl | hx
        · exact h5.2
        · exact hfin x hx
      · exact hr g hg
    | release =>
      cases hf : f.fins with
      | nil => simp only [Async.Sched.act, hf]; exact .calm T h1 h2 h3 h4
      | cons c cs =>
        simp only [Async.Sched.act, hf]
        rw [hf] at hfin
        refine .calm T h1 (Nat.succ_pos _) (Nat.lt_succ_of_lt h3) fun g hg => ?_
        simp only [List.mem_cons] at hg
        rcases hg with rfl | rfl | hg
        · exact ⟨rfl, .inl (hfin c List.mem_cons_self), nofun⟩
        · exact ⟨hw, .inl (cont s.next nofun hnew), fun x hx => hfin x (List.mem_cons_of_mem _ hx)⟩
        · exact hr g hg

theorem same_fiber {q : List (Async.Fiber es α)} (h : (q.map (·.id)).Nodup) : ∀ {f g : Async.Fiber es α}, f ∈ q → g ∈ q → f.id = g.id → f = g := by
  induction q with
  | nil => exact nofun
  | cons a q ih =>
    obtain ⟨h1, h2⟩ := List.nodup_cons.1 h
    intro f g hf hg he
    rcases List.mem_cons.1 hf with rfl | hf' <;> rcases List.mem_cons.1 hg with rfl | hg'
    · rfl
    · exact absurd (List.mem_map.2 ⟨g, hg', he.symm⟩) h1
    · exact absurd (List.mem_map.2 ⟨f, hf', he⟩ : g.id ∈ q.map (·.id)) h1
    · exact ih h2 hf' hg' he

/-- Once fiber 1 has ended, nothing of the program is left. -/
theorem Kin.gone [Remove Async es es₁] {T : Nat} {s : Sched es α} (h : Kin (es₁ := es₁) T s) (h1 : ∀ g ∈ s.queue, g.id ≠ 1) :
    ∀ g ∈ s.queue, outer T g.id := by
  have : ∀ n, ∀ g ∈ s.queue, g.id = n → outer T g.id := by
    intro n
    induction n using Nat.strongRecOn with
    | ind n ih =>
      intro g hg he
      refine Classical.byContradiction fun ho => ?_
      obtain ⟨hlt, hu, k, hk, hku⟩ := (h.inner g hg ho).under.resolve_left (h1 g hg)
      exact hu (hku ▸ ih k.id (by omega) k hk rfl)
  exact fun g hg => this _ g hg rfl

theorem Interrupts.still [Remove Async es es₁] {i : Nat} {x : Pending es α} (h : Interrupts (es₁ := es₁) i x) :
    Mild (es₁ := es₁) (fun _ => False) false x := by
  obtain ⟨u, k, h, rfl, hv, hk⟩ := h
  exact .async hv nofun (fun _ _ _ _ => id) (fun _ => nofun) fun y _ => by simpa using hk (cast h y)

theorem Yields.still [Remove Async es es₁] {x : Pending es α} (h : Yields (es₁ := es₁) x) :
    Mild (es₁ := es₁) (fun _ => False) false x := by
  obtain ⟨u, k, h, rfl, hv, hk⟩ := h
  exact .async hv nofun (fun _ _ _ _ => id) (fun _ => nofun) fun y _ => by simpa using (hk (cast h y)).still

theorem Joins.still [Remove Async es es₁] {T : Nat} {x : Pending es α} (h : Joins (es₁ := es₁) T x) :
    Mild (es₁ := es₁) (fun _ => False) false x := by
  obtain ⟨u, k, h, rfl, hv, hk⟩ := h
  exact .async hv nofun (fun _ _ _ _ => id) (fun _ => nofun) fun y _ => by simpa using (hk (cast h y)).still

theorem Phase.step [ra : Remove Async es es₁] {ms : Nat} {s s' : Sched es α} (h : Phase (es₁ := es₁) ms s) (hm : Moves (es₁ := es₁) s s') :
    Phase (es₁ := es₁) ms s' := by
  cases h with
  | calm T h1 h2 h3 h4 => exact calm_step h1 h2 h3 h4 hm
  | alone f h0 hq hi hw hp hn ht hd =>
    rcases hm.split with ⟨q, hq', rfl⟩ | ⟨z, hz, -, rfl⟩ | ⟨f', rest, hq', hs⟩
    · rw [hq] at hq'; exact .alone f h0 (List.perm_singleton.1 hq') hi hw hp hn ht hd
    · have := hz f (by rw [hq]; exact List.mem_cons_self)
      rcases hd with hd | hd
      · exact absurd this (hd.free hp.1 hw (by simp) _ _)
      · exact absurd this (hd.free hp.1 hw (by simp) _ _)
    · rw [hq] at hq'; cases hq'
      rcases hd with hd | hd
      · obtain ⟨k, -, rfl, hk⟩ := hd.turn hp.1 nofun hs
        exact .alone { f with comp := k s.now } h0 rfl hi hw hp hn ht (.inr (hk _))
      · obtain ⟨k, -, rfl, hk⟩ := hd.turn hp.1 nofun hs
        refine .begun { f with comp := k (false, s.next) } h0 List.mem_cons_self hi hw hp (hk (false, s.next) hn) fun T hT => ?_
        have hT : 1 < T := by simp only [Async.Sched.act] at hT; omega
        have hx := hk (true, s.next) hn T (by omega) (by omega)
        have h1 : ¬ outer T 1 := by rintro (h | h) <;> omega
        simp only [Async.Sched.act, hn, ht, hi]
        rw [hn] at hx
        refine ⟨by simp, ?_, ?_, by simp, ?_⟩
        · simp
        · simp [outer]
        · intro g hg ho
          simp only [List.cons_append, List.nil_append, List.mem_cons, List.not_mem_nil, or_false] at hg
          rcases hg with rfl | rfl
          · exact absurd (.inl rfl) ho
          · exact ⟨hx, nofun, .inl ⟨.self, rfl⟩, nofun, .inl rfl⟩
  | begun f h0 hf hi hw hp hd hK =>
    rcases hm.split with ⟨q, hq, rfl⟩ | ⟨z, hz, -, rfl⟩ | ⟨f', rest, hq, hs⟩
    · exact .begun f h0 (hq.mem_iff.2 hf) hi hw hp hd fun T hT => (hK T hT).perm hq rfl rfl
    · exact absurd (hz f hf) (hd.free hp.1 hw (by simp) _ _)
    · have hf' : f' ∈ s.queue := by rw [hq]; exact List.mem_cons_self
      have hK0 := hK _ (Nat.le_refl _)
      by_cases hz : f'.id = 0
      · cases same_fiber hK0.nodup hf' hf (hz.trans hi.symm)
        obtain ⟨k, -, rfl, hk⟩ := hd.turn hp.1 nofun hs
        have h1 := hK0.next (f' := { f with comp := k (false, s.next) }) hq rfl rfl rfl fun ho => absurd (.inl hi) ho
        have h2 := h1.add (c := { id := s.next, parent := f.id, under := f.id, comp := k (true, s.next) }) rfl (p := f.id) (fun _ => .inl hi)
          fun ho => absurd (.inr rfl) ho
        refine .race s.next { f with comp := k (false, s.next) } { id := s.next, parent := f.id, under := f.id, comp := k (true, s.next) }
          (by simp only [Async.Sched.act]; omega) hK0.one (Nat.lt_succ_self _) (h2.perm List.perm_append_comm rfl rfl)
          List.mem_cons_self hi hw hp (.inl (hk (false, s.next))) (by simp [Async.Sched.act]) rfl ⟨rfl, rfl, rfl⟩
          (.inl ⟨hk (true, s.next), .inl ⟨rfl, h0⟩⟩)
      · have step : ∀ T, s'.next ≤ T → Kin (es₁ := es₁) T s' ∧ Aside T s s' := fun T hT => by
          have hle := hs.next_le
          refine (hK T (Nat.le_trans hle hT)).step (fun _ => by omega) hq ?_ hs
          have := hK0.lt f' hf'
          rintro (h | h) <;> omega
        have ha := (step _ (Nat.le_refl _)).2
        exact .begun f (ha.now.trans h0) ((ha.outer f (.inl hi)).2 hf) hi hw hp hd fun T hT => (step T hT).1
  | race T f g h1 hT1 hT hK hf hfi hfw hfp hfd hg hgi hgp hgd =>
    rcases hm.split with ⟨q, hq, rfl⟩ | ⟨z, hz, hmin, rfl⟩ | ⟨f', rest, hq, hs⟩
    · exact .race T f g h1 hT1 hT (hK.perm hq rfl rfl) (hq.mem_iff.2 hf) hfi hfw hfp
        (hfd.imp_right fun ⟨a, b⟩ => ⟨a, fun h hh => b h (hq.mem_iff.1 hh)⟩) (hq.mem_iff.2 hg) hgi hgp hgd
    · have hb := hz g hg
      have : z ≤ ms ∧ ∃ w, g.wake = some w ∧ w ≤ ms ∧ Naps (es₁ := es₁) ms g.comp := by
        rcases hgd with ⟨hd, ⟨hw, -⟩ | ⟨w, hw, hle⟩⟩ | ⟨hd | hd, hw⟩
        · exact absurd hb (hd.free hgp.1 hw (by simp) _ _)
        · exact ⟨Nat.le_trans (hmin g hg w hw) hle, w, hw, hle, hd⟩
        · exact absurd hb (hd.free hgp.1 hw (by simp) _ _)
        · exact absurd hb (hd.free hgp.1 hw (by simp) _ _)
      obtain ⟨hz, w, hw, hle, hd⟩ := this
      exact .race T f g (Nat.max_le.2 ⟨h1, hz⟩) hT1 hT (hK.perm .rfl rfl rfl) hf hfi hfw hfp hfd hg hgi hgp (.inl ⟨hd, .inr ⟨w, hw, hle⟩⟩)
    · have hf' : f' ∈ s.queue := by rw [hq]; exact List.mem_cons_self
      have hrest : ∀ h ∈ rest, h ∈ s.queue := fun h hh => by rw [hq]; exact List.mem_cons_of_mem _ hh
      have hnd := hK.nodup
      rw [hq] at hnd
      have hnr : ∀ h ∈ rest, h.id ≠ f'.id := fun h hh he => (List.nodup_cons.1 hnd).1 (List.mem_map.2 ⟨h, hh, he⟩)
      by_cases ho : outer T f'.id
      · rcases ho with ho | ho
        · -- The caller.
          cases same_fiber hK.nodup hf' hf (ho.trans hfi.symm)
          have hgr : g ∈ rest := (List.mem_cons.1 (hq ▸ hg)).resolve_left (by rintro rfl; omega)
          rcases hfd with hd | ⟨hd, hall⟩
          · obtain ⟨k, hb, rfl, hk⟩ := hd.turn hfp.1 nofun hs
            have hj : ∀ h ∈ s.queue, h.id ≠ 1 := by
              have hov := hd.awake hfp.1 nofun
              obtain ⟨u, k', h, hc, hv, -⟩ := hd
              simpa [Async.Fiber.blocked, Async.Fiber.waits, hov, hc, hv, hfw] using hb
            have hall := hK.gone hj
            refine .race T { f with comp := k () } g h1 hT1 hT
              (hK.next (f' := { f with comp := k () }) hq rfl rfl rfl fun ho => absurd (.inl hfi) ho) List.mem_cons_self hfi hfw hfp
              (.inr ⟨hk (), fun h hh => ?_⟩) (List.mem_cons_of_mem _ hgr) hgi hgp hgd
            rcases List.mem_cons.1 hh with rfl | hh
            · exact .inl hfi
            · exact hall h (hrest h hh)
          · obtain ⟨k, -, rfl, hk⟩ := hd.turn hfp.1 nofun hs
            refine .calm T h1 (Nat.lt_trans (by omega) hT) hT fun h hh => ?_
            obtain ⟨h, hh', rfl⟩ := List.mem_map.1 hh
            have hin : (descendants s.tree [T]).contains T = true := List.contains_iff_mem.2 (descendants_below List.mem_cons_self .self)
            rcases List.mem_cons.1 hh' with rfl | hh
            · obtain ⟨-, -, -, i4, -, i5, -⟩ := interrupt_same { f with comp := k () } (descendants s.tree [T])
              exact ⟨by rcases i5 with i5 | i5 <;> rw [i5]; exact hfw, Quiet.interrupt (.inl (.inr (hk ()))) _, by rw [i4]; simp [hfp.2.1]⟩
            · have hhT : h.id = T := (hall h (hrest h hh)).resolve_left fun h0 => hnr h hh (h0.trans hfi.symm)
              cases same_fiber hK.nodup (hrest h hh) hg (hhT.trans hgi.symm)
              have hi : g.interrupt (descendants s.tree [T]) = { g with stopped := true, wake := none } := by
                simp only [Async.Fiber.interrupt, hhT, hin, hgp.2.2]; rfl
              rw [hi]
              refine ⟨rfl, ?_, by simp [hgp.2.1]⟩
              rcases hgd with ⟨hd, -⟩ | ⟨hd | hd, -⟩
              · refine .inr ⟨rfl, .inl ?_⟩
                obtain ⟨u, k', h', hc, hv, -⟩ := hd
                simp [Async.Fiber.over, Async.over, hc, hv]
              · exact .inl (.inr hd.still)
              · exact .inl (.inr hd.still)
        · -- The timer.
          cases same_fiber hK.nodup hf' hg (ho.trans hgi.symm)
          have hfr : f ∈ rest := (List.mem_cons.1 (hq ▸ hf)).resolve_left (by rintro rfl; omega)
          have hot : outer T g.id := .inr hgi
          have hall : ∀ {g' : Async.Fiber es α}, g'.id = T → (∀ h ∈ s.queue, outer T h.id) → ∀ h ∈ g' :: rest, outer T h.id := by
            intro g' hg' hall h hh
            rcases List.mem_cons.1 hh with rfl | hh
            · exact .inr hg'
            · exact hall h (hrest h hh)
          rcases hgd with ⟨hd, hgw⟩ | ⟨hd | hd, hgw⟩
          · obtain ⟨k, hb, rfl, hk⟩ := hd.turn hgp.1 nofun hs
            cases hw : g.wake with
            | none =>
              have h0 : s.now = 0 := by
                rcases hgw with ⟨-, h⟩ | ⟨w, h, -⟩
                · exact h
                · rw [hw] at h; cases h
              simp only [Async.Sched.act, hw]
              have h2 := hK.next (f' := { g with wake := some (s.now + ms) }) hq rfl rfl rfl fun ho => absurd hot ho
              have hp : (rest ++ [{ g with wake := some (s.now + ms) }]).Perm ({ g with wake := some (s.now + ms) } :: rest) := List.perm_append_comm
              exact .race T f { g with wake := some (s.now + ms) } h1 hT1 hT (h2.perm hp rfl rfl) (List.mem_append_left _ hfr) hfi hfw hfp
                (hfd.imp_right fun ⟨a, b⟩ => ⟨a, fun h hh => hall (by exact hgi) b h (hp.mem_iff.1 hh)⟩)
                (List.mem_append_right _ List.mem_cons_self) hgi hgp (.inl ⟨hd, .inr ⟨_, rfl, by omega⟩⟩)
            | some w =>
              simp only [Async.Sched.act, hw]
              exact .race T f { g with comp := k (), wake := none } h1 hT1 hT (hK.next hq rfl rfl rfl fun ho => absurd hot ho)
                (List.mem_cons_of_mem _ hfr) hfi hfw hfp (hfd.imp_right fun ⟨a, b⟩ => ⟨a, hall (by exact hgi) b⟩)
                List.mem_cons_self hgi hgp (.inr ⟨.inl (hk ()), rfl⟩)
          · obtain ⟨k, hb, rfl, hk⟩ := hd.turn hgp.1 nofun hs
            have hp : (rest ++ [{ g with comp := k () }]).Perm ({ g with comp := k () } :: rest) := List.perm_append_comm
            have h2 := hK.next (f' := { g with comp := k () }) hq rfl rfl rfl fun ho => absurd hot ho
            exact .race T f { g with comp := k () } h1 hT1 hT (h2.perm hp rfl rfl) (List.mem_append_left _ hfr) hfi hfw hfp
              (hfd.imp_right fun ⟨a, b⟩ => ⟨a, fun h hh => hall (by exact hgi) b h (hp.mem_iff.1 hh)⟩)
              (List.mem_append_right _ List.mem_cons_self) hgi hgp (.inr ⟨.inr (hk ()), hgw⟩)
          · obtain ⟨k, hb, rfl, hk⟩ := hd.turn hgp.1 nofun hs
            refine .calm T h1 (Nat.lt_trans (by omega) hT) hT fun h hh => ?_
            obtain ⟨h, hh', rfl⟩ := List.mem_map.1 hh
            obtain ⟨-, -, -, i4, -, i5, -⟩ := interrupt_same h (descendants s.tree [1])
            have quiet : h.wake = none → Quiet (es₁ := es₁) T h → (∀ c ∈ h.fins, Still (es₁ := es₁) T c) →
                (h.interrupt (descendants s.tree [1])).wake = none ∧ Quiet (es₁ := es₁) T (h.interrupt (descendants s.tree [1])) ∧
                ∀ c ∈ (h.interrupt (descendants s.tree [1])).fins, Still (es₁ := es₁) T c := fun a b c =>
              ⟨by rcases i5 with i5 | i5 <;> rw [i5]; exact a, b.interrupt _, by rw [i4]; exact c⟩
            rcases List.mem_cons.1 hh' with rfl | hh
            · exact quiet hgw (.inl (.inr (hk ()))) (by simp [hgp.2.1])
            · by_cases ho : outer T h.id
              · have h0 := ho.resolve_right fun hT => hnr h hh (hT.trans hgi.symm)
                cases same_fiber hK.nodup (hrest h hh) hf (h0.trans hfi.symm)
                refine quiet hfw (.inl (.inr ?_)) (by simp [hfp.2.1])
                rcases hfd with hd | ⟨hd, -⟩
                · exact hd.still
                · exact hd.still
              · have hin := hK.inner h (hrest h hh) ho
                rcases hin.kin with ⟨hb, hl⟩ | ⟨hm, hw⟩
                · have hc : (descendants s.tree [1]).contains h.id = true := List.contains_iff_mem.2 (descendants_below List.mem_cons_self hb)
                  have hi : h.interrupt (descendants s.tree [1]) = { h with stopped := true, wake := none } := by
                    simp only [Async.Fiber.interrupt, hc, hl]; rfl
                  rw [hi]
                  exact ⟨rfl, .inr ⟨rfl, .inr hin.mild⟩, fun c hc => .inl (hin.fins c hc)⟩
                · exact quiet hw (.inl (.inl hm)) fun c hc => .inl (hin.fins c hc)
      · obtain ⟨hK', ha⟩ := hK.step (fun _ => by omega) hq ho hs
        refine .race T f g (ha.now ▸ h1) hT1 (Nat.lt_of_lt_of_le hT ha.next) hK' ((ha.outer f (.inl hfi)).2 hf) hfi hfw hfp
          (.inl (hfd.resolve_right fun ⟨_, hall⟩ => ho (hall f' hf'))) ((ha.outer g (.inr hgi)).2 hg) hgi hgp ?_
        rw [ha.now]; exact hgd

/-! ## Which programs a timeout can stop -/

/-- The operations of `e` are none of the scheduler's. -/
class Beside (e : Sig) (es : List Sig) {es₁ : List Sig} [m : Member e es] [ra : Remove Async es es₁] : Prop where
  beside : ∀ o, ∃ u₁ h₁, ra.view (m.inj o) = .miss u₁ h₁

instance {e : Sig} {es es' : List Sig} [r : Remove e es es'] : Beside e (Async :: es) where
  beside o := ⟨r.inj o, rfl, rfl⟩

/-- The scheduler's operations are none of `e`'s. -/
class Spares (e : Sig) (es : List Sig) {es₁ es' : List Sig} [ra : Remove Async es es₁] [r : Remove e es es'] : Prop where
  spares : ∀ u o h, ra.view u = .hit o h → ∃ u' h', r.view u = .miss u' h'

instance {e : Sig} {es es' : List Sig} [r : Remove e es es'] : Spares e (Async :: es) where
  spares u o h hv := by
    cases u with
    | inl o => exact ⟨.inl o, rfl, rfl⟩
    | inr u => cases hv

section Rules
variable [ra : Remove Async es es₁] {out : Nat → Prop} {b : Bool}

theorem Sure.bind {r r' : Bool} {x : Pending es α} {f : α → Pending es β} (hx : Sure (es₁ := es₁) r x)
    (hf : r = true → ∀ a, Sure (es₁ := es₁) r' (f a)) : Sure (es₁ := es₁) r' (x.bind f) := by
  induction hx with
  | pure a h => exact hf h a
  | done h => exact .done h
  | step h _ ih => exact .step h ih

theorem Mild.never {x : Pending es α} {f : α → Pending es β} (hx : Mild (es₁ := es₁) out b x) (hs : Sure (es₁ := es₁) false x) :
    Mild (es₁ := es₁) out b (x.bind f) := by
  induction hx with
  | pure a => cases hs with | pure _ h => cases h
  | @async _ _ _ _ hr h1 h2 h3 h4 _ ih =>
    refine .async h1 h2 h3 h4 fun y hy => ?_
    cases hs with
    | done h => rw [h1] at h; cases h; exact (show Empty from cast hr y).elim
    | step _ hk => exact ih y hy (hk y)
  | guard h1 _ _ h3 ih1 ih2 =>
    cases hs with
    | done h => rw [h1] at h; cases h
    | step _ hk => exact .guard h1 (ih1 (hk _)) (ih2 (hk _)) (h3.bind nofun)
  | other h1 _ ih =>
    cases hs with
    | done h => rw [h1] at h; cases h
    | step _ hk => exact .other h1 fun y => ih y (hk y)

theorem Mild.bind {x : Pending es α} {f : α → Pending es β} (hx : Mild (es₁ := es₁) out b x)
    (hf : ∀ a, Mild (es₁ := es₁) out b (f a)) : Mild (es₁ := es₁) out b (x.bind f) := by
  induction hx with
  | pure a => exact hf a
  | async h1 h2 h3 h4 _ ih => exact .async h1 h2 h3 h4 fun y hy => ih y hy hf
  | guard h1 _ h2 h3 ih _ => exact .guard h1 (ih hf) (h2.never h3) (h3.bind nofun)
  | other h1 _ ih => exact .other h1 fun y => ih y hf

/-- An operation of `Async` but `guard`, `spawn`, `release`, `interrupt` and `sleep`. -/
theorem Mild.async' {o : AsyncOp} (h1 : o ≠ .guard) (h2 : ∀ ids, o = .interrupt ids → ∀ i ∈ ids, ¬ out i)
    (h3 : b = false → ∀ ms, o ≠ .sleep ms) : Mild (es₁ := es₁) out b (send Async o : Pending es _) :=
  .async (ra.view_inj o) h1 h2 h3 fun _ _ => .pure _

theorem Mild.done : Mild (es₁ := es₁) out b (Async.done : Pending es α) :=
  .async (ra.view_inj .done) nofun nofun (fun _ => nofun) fun y _ => (show Empty from cast (ra.inj_ret .done) y).elim

/-- What comes after `done` is never reached. -/
theorem Mild.done_bind {f : α → Pending es β} : Mild (es₁ := es₁) out b ((Async.done : Pending es α).bind f) :=
  .async (ra.view_inj .done) nofun nofun (fun _ => nofun) fun y _ => (show Empty from cast (ra.inj_ret .done) y).elim

theorem Mild.sleep (ms : Nat) : Mild (es₁ := es₁) out true (Async.sleep ms : Pending es _) := .async' nofun nofun nofun

/-- An operation of another effect. -/
theorem Mild.send {e : Sig} [Member e es] [h : Beside e es (es₁ := es₁)] (o : e.Op) :
    Mild (es₁ := es₁) out b (Ele.send e o : Pending es _) := by
  obtain ⟨_, _, h1⟩ := h.beside o
  exact .other h1 fun _ => .pure _

theorem Mild.fork {x : Pending es Unit} (hx : Mild (es₁ := es₁) out b x) : Mild (es₁ := es₁) out b (Async.fork x) :=
  Mild.bind (Mild.async' (o := .fork) nofun nofun (fun _ => nofun)) fun
    | false => .pure _
    | true => hx.bind fun _ => Mild.done

/-- What a program learns from `forkWith` is the id of a fiber of its own, which it may
interrupt. -/
theorem Mild.forkWith {x : Nat → Pending es Unit} {f : Nat → Pending es α} (hx : ∀ i, ¬ out i → Mild (es₁ := es₁) out b (x i))
    (hf : ∀ i, ¬ out i → Mild (es₁ := es₁) out b (f i)) : Mild (es₁ := es₁) out b ((Async.forkWith x).bind f) := by
  refine .async (ra.view_inj .spawn) nofun nofun (fun _ => nofun) fun y hy => ?_
  generalize hz : (cast (ra.inj_ret .spawn) y : Bool × Nat) = z at hy
  obtain ⟨c, i⟩ := z
  have hy : ¬ out i := by simpa [fresh, hz] using hy
  simp only [Pending.pure_bind]
  rw [show (cast (ra.inj_ret .spawn) y : Async.Ret .spawn) = ((c, i) : Bool × Nat) from hz]
  cases c with
  | false => exact hf i hy
  | true =>
    simp only [ite_true, Pending.bind_assoc]
    exact (hx i hy).bind fun _ => .done_bind

theorem Mild.ensuring {fin : Pending es Unit} {x : Pending es α} (h1 : Mild (es₁ := es₁) out false fin) (h2 : Sure (es₁ := es₁) true fin)
    (hx : Mild (es₁ := es₁) out b x) : Mild (es₁ := es₁) out b (Async.ensuring fin x) := by
  refine .guard (ra.view_inj .guard) ?_ ?_ ?_
  · simp only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false]
    refine hx.bind fun _ => .async (ra.view_inj .release) nofun nofun (fun _ => nofun) fun id _ => ?_
    exact Mild.bind (x := Async.join [_]) (Mild.async' nofun nofun (fun _ => nofun)) fun _ => .pure _
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    exact h1.bind fun _ => Mild.done
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    exact h2.bind fun _ _ => .done (ra.view_inj .done)

variable {ε : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [he : Embeds (Abort ε) es] [hs : Spares (Abort ε) es (es₁ := es₁)]

theorem catch_async {u : Union es} {k : Union.Ret es u → Pending es α} {o h} (hv : ra.view u = .hit o h) :
    Pending.weaken (r := r) (Abort.run ε (.suspend u k)) = .suspend u fun y => Pending.weaken (r := r) (Abort.run ε (k y)) := by
  obtain ⟨u', h', hr⟩ := hs.spares u o h hv
  simp only [Abort.run, Pending.handle, hr, Pending.weaken]
  have e := he.embed_view u u' h' hr
  subst e
  simp only [cast_cast, cast_eq]

theorem Sure.catch {q : Bool} {x : Pending es α} (hx : Sure (es₁ := es₁) q x) :
    Sure (es₁ := es₁) q (Pending.weaken (r := r) (Abort.run ε x)) := by
  induction hx with
  | pure a h => exact .pure _ h
  | done h => rw [catch_async (es₁ := es₁) h]; exact .done h
  | @step u k h _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨he, -⟩ | h'
    · obtain ⟨y⟩ := h; exact (show Empty from cast he y).elim
    · rw [h']; exact .step h ih

theorem Mild.catch {x : Pending es α} (hx : Mild (es₁ := es₁) out b x) :
    Mild (es₁ := es₁) out b (Pending.weaken (r := r) (Abort.run ε x)) := by
  induction hx with
  | pure a => exact .pure _
  | async h1 h2 h3 h4 _ ih => rw [catch_async (es₁ := es₁) h1]; exact .async h1 h2 h3 h4 ih
  | guard h1 _ _ h2 ih1 ih2 => rw [catch_async (es₁ := es₁) h1]; exact .guard h1 ih1 ih2 h2.catch
  | @other _ u k _ _ h1 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .other h1 ih

theorem Mild.tryCatch {x : Pending es α} {f : ε → Pending es α} (hx : Mild (es₁ := es₁) out b x)
    (hf : ∀ e, Mild (es₁ := es₁) out b (f e)) : Mild (es₁ := es₁) out b (Abort.tryCatch x f) :=
  Mild.bind (Mild.catch hx) fun
    | .ok _ => .pure _
    | .error e => hf e

omit he hs in
/-- What a timeout does last: it takes the result from its slot. -/
theorem collected {τ : Type} [Member (Slots (Except ε τ)) es] [Beside (Slots (Except ε τ)) es (es₁ := es₁)]
    [Beside (Abort ε) es (es₁ := es₁)] {body : Nat} :
    Mild (es₁ := es₁) out b (Async.timeoutResult (τ := τ) (es := es) ε body) := by
  refine Mild.bind (Mild.send _) fun slots => Mild.bind (Mild.send _) fun _ => ?_
  split
  · next r _ =>
    cases r with
    | ok v => exact .pure _
    | error e => exact Mild.bind (Mild.bind (Mild.send _) fun x => nomatch x) fun _ => .pure _
  · exact .pure _

omit r he hs in
theorem Sure.send {e : Sig} [Member e es] {o : e.Op} (h : Nonempty (e.Ret o)) : Sure (es₁ := es₁) true (Ele.send e o : Pending es _) :=
  let ⟨y⟩ := h
  .step ⟨cast (Member.ret o).symm y⟩ fun _ => .pure _ rfl

omit r he hs in
/-- A program that holds a permit gives it back at once when it is stopped. -/
theorem Mild.withPermit [Member (Chan Unit) es] [Beside (Chan Unit) es (es₁ := es₁)] {s : Semaphore} {x : Pending es α}
    (hx : Mild (es₁ := es₁) out b x) : Mild (es₁ := es₁) out b (s.withPermit x) :=
  Mild.bind (x := Chan.recv s.chan) (Mild.send _) fun _ => Mild.ensuring (Mild.send _) (Sure.send ⟨()⟩) hx

/-- A timeout inside a timeout. -/
theorem Mild.timeout {τ : Type} [Member (Slots (Except ε τ)) es] [Beside (Slots (Except ε τ)) es (es₁ := es₁)]
    [Beside (Abort ε) es (es₁ := es₁)] {ms : Nat} {x : Pending es τ} (hx : Mild (es₁ := es₁) out true x) :
    Mild (es₁ := es₁) out true (Async.timeout ε ms x) := by
  unfold Async.timeout
  refine Mild.forkWith (fun me _ => ?_) fun body hb => Mild.forkWith (es := es) (es₁ := es₁) (fun _ _ => ?_) fun timer ht => ?_
  · exact Mild.bind (Mild.tryCatch (hx.bind fun _ => Mild.pure (es₁ := es₁) _) fun _ => Mild.pure (es₁ := es₁) _) fun _ => Mild.send (es₁ := es₁) _
  · exact Mild.bind (x := (Async.sleep ms : Pending es Unit)) (Mild.sleep ms) fun _ => Mild.bind (x := (Async.yield : Pending es Unit)) (Mild.async' (o := .yield) nofun nofun nofun) fun _ =>
      Mild.async' (o := .interrupt [body]) nofun (fun ids h i hi => by cases h; rw [List.mem_singleton.1 hi]; exact hb) nofun
  · refine Mild.bind (x := Async.join (es := es) _) (Mild.async' nofun nofun nofun) fun _ =>
      Mild.bind (x := Async.interrupt (es := es) _) (Mild.async' nofun (fun ids h i hi => by cases h; rw [List.mem_singleton.1 hi]; exact ht) nofun) fun _ =>
      collected

end Rules

/-! ## The deadline -/

/-- Run `x` with a limit of `ms` milliseconds, and read the clock before and after. -/
def timed (ε : Type) {τ : Type} {es' : List Sig} [Remove Async es es₁] [Remove (Abort ε) es es'] [Member (Slots (Except ε τ)) es]
    (ms : Nat) (x : Pending es τ) : Pending es (Option τ × Nat) :=
  (Async.now (es := es)).bind fun t0 => (Async.timeout ε ms x).bind fun r => (Async.now (es := es)).bind fun t => .pure (r, t - t0)

theorem Does.send [ra : Remove Async es es₁] {o : AsyncOp} {P : Async.Ret o → Pending es α → Prop} {f : Async.Ret o → Pending es α}
    (h : ∀ y, P y (f y)) : Does (es₁ := es₁) o P ((Ele.send Async o).bind f) :=
  ⟨_, _, ra.inj_ret o, rfl, ra.view_inj o, fun y => by simpa only [Pending.pure_bind, cast_cast, cast_eq] using h y⟩

/-- **A program that a timeout can stop**: it interrupts only fibers that it started, and
its finalizers neither sleep nor fail. The rules above build it up along a program. -/
def Stoppable [Remove Async es es₁] (x : Pending es α) : Prop := ∀ out, Mild (es₁ := es₁) out true x

theorem timed_looks [ra : Remove Async es es₁] {ε τ : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [Embeds (Abort ε) es]
    [Spares (Abort ε) es (es₁ := es₁)] [Member (Slots (Except ε τ)) es] [Beside (Slots (Except ε τ)) es (es₁ := es₁)]
    [Beside (Abort ε) es (es₁ := es₁)] {ms : Nat} {x : Pending es τ} (hx : Stoppable (es₁ := es₁) x) :
    Looks (es₁ := es₁) ms (timed ε ms x) := by
  refine Does.send fun t0 => ?_
  unfold Async.timeout
  simp only [bind, Pending.bind_assoc]
  unfold Async.forkWith
  simp only [Pending.bind_assoc]
  refine Does.send (o := .spawn) fun ⟨c, i⟩ hi => ?_
  cases (show i = 1 from hi)
  cases c with
  | true =>
    simp only [ite_true, Pending.bind_assoc]
    intro T _ _
    exact Mild.bind (Mild.tryCatch ((hx _).bind fun _ => .pure _) fun _ => .pure _) fun _ => Mild.bind (Mild.send _) fun _ => .done_bind
  | false =>
    simp only [Bool.false_eq_true, ite_false, Pending.pure_bind]
    refine Does.send (o := .spawn) fun ⟨c, i⟩ => ?_
    cases c with
    | true =>
      simp only [ite_true, Pending.bind_assoc]
      exact Does.send (o := .sleep ms) fun _ => Does.send (o := .yield) fun _ => Does.send (o := .interrupt [1]) fun _ => .done_bind
    | false =>
      refine Does.send (o := .join [1]) fun _ => Does.send (o := .interrupt [i]) fun _ => ?_
      exact Mild.bind collected fun r => Mild.bind (x := Async.now (es := es)) (Mild.async' nofun nofun (fun _ => nofun)) fun t =>
        Mild.pure (es₁ := es₁) (r, t - t0)

/-- If the clock never reads more than `ms`, nor is the answer more. -/
inductive Good [ra : Remove Async es es₁] {τ : Type} (ms : Nat) : Pending es (τ × Nat) → Prop where
  | pure {a} : a.2 ≤ ms → Good ms (.pure a)
  | step {u k} : (∀ y, (∀ h : Union.Ret es u = Async.Ret .now, ra.view u = .hit .now h → (cast h y : Nat) ≤ ms) → Good ms (k y)) → Good ms (.suspend u k)

theorem Good.bind [ra : Remove Async es es₁] {τ : Type} {ms : Nat} {x : Pending es α} {f : α → Pending es (τ × Nat)} (h : ∀ a, Good (es₁ := es₁) ms (f a)) :
    Good (es₁ := es₁) ms (x.bind f) := by
  induction x with
  | pure a => exact h a
  | suspend u k ih => exact .step fun y _ => ih y

theorem timed_good [ra : Remove Async es es₁] {ε τ : Type} {es' : List Sig} [Remove (Abort ε) es es']
    [Member (Slots (Except ε τ)) es] {ms : Nat} {x : Pending es τ} : Good (es₁ := es₁) ms (timed ε ms x) := by
  refine Good.bind fun t0 => Good.bind fun r => .step fun y hy => .pure ?_
  have := hy _ (ra.view_inj .now)
  exact Nat.le_trans (Nat.sub_le _ _) this

/-- What stays true all through the run: the course of the timeout, and that the caller's
answer is at most `ms`. -/
structure Course [Remove Async es es₁] {τ : Type} (ms : Nat) (s : Sched es (τ × Nat)) : Prop where
  phase : Phase (es₁ := es₁) ms s
  next  : 0 < s.next
  main  : ∀ f ∈ s.queue, f.id = 0 → Good (es₁ := es₁) ms f.comp
  res   : ∀ a, s.res = some a → a.2 ≤ ms

theorem Course.step [ra : Remove Async es es₁] {τ : Type} {ms : Nat} {s s' : Sched es (τ × Nat)} (h : Course (es₁ := es₁) ms s)
    (hm : Moves (es₁ := es₁) s s') : Course (es₁ := es₁) ms s' := by
  have hp := h.phase.step hm
  have hnow := h.phase.now_le
  have hpos := h.next
  rcases hm.split with ⟨q, hq, rfl⟩ | ⟨z, -, -, rfl⟩ | ⟨f, rest, hq, hs⟩
  · exact ⟨hp, h.next, fun f hf => h.main f (hq.mem_iff.1 hf), h.res⟩
  · exact ⟨hp, h.next, h.main, h.res⟩
  · refine ⟨hp, Nat.lt_of_lt_of_le hpos hs.next_le, ?_, ?_⟩
    all_goals
      have hf := h.main f (by rw [hq]; exact List.mem_cons_self)
      have hr : ∀ g ∈ rest, g.id = 0 → Good (es₁ := es₁) ms g.comp := fun g hg => h.main g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
    · rcases hs with ⟨-, -, rfl⟩ | ⟨u, k, o, hr', ho, -, hc, hv, rfl⟩ | ⟨u, k, u₁, hr', y, -, hc, hv, rfl⟩
      · unfold Async.Sched.close
        split
        · intro g hg
          simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
          rcases hg with rfl | hg | rfl
          · exact fun h => absurd h (Nat.ne_of_gt hpos)
          · exact hr g hg
          · exact hf
        · exact hr
      · have go : ∀ y : Async.Ret o, (∀ e : o = .now, (cast (congrArg Async.Ret e) y : Nat) ≤ ms) → f.id = 0 → Good (es₁ := es₁) ms (k (cast hr'.symm y)) := by
          intro y hy hi
          have := hf hi
          rw [hc] at this
          cases this with
          | step hk => refine hk _ fun h' hv' => ?_
                       rw [hv] at hv'; cases hv'; simpa using hy rfl
        have keep : ∀ (g : Async.Fiber es (τ × Nat)) (gone : List Nat), (g.id = 0 → Good (es₁ := es₁) ms g.comp) →
            (g.interrupt gone).id = 0 → Good (es₁ := es₁) ms (g.interrupt gone).comp := fun g gone h => by
          obtain ⟨h1, -, h3, -⟩ := interrupt_same g gone
          rw [h1, h3]; exact h
        have new : ∀ {P : Prop}, s.next = 0 → P := fun h => absurd h (Nat.ne_of_gt hpos)
        cases o with
        | fork | spawn =>
          intro g hg
          simp only [Async.Sched.act, List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
          rcases hg with rfl | hg | rfl
          · exact go _ nofun
          · exact hr g hg
          · exact new
        | yield =>
          intro g hg
          simp only [Async.Sched.act, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
          rcases hg with hg | rfl
          · exact hr g hg
          · exact go _ nofun
        | sleep n =>
          intro g hg
          cases hw : f.wake with
          | none =>
            simp only [Async.Sched.act, hw, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
            rcases hg with hg | rfl
            · exact hr g hg
            · exact hf
          | some w =>
            simp only [Async.Sched.act, hw, List.mem_cons] at hg
            rcases hg with rfl | hg
            · exact go _ nofun
            · exact hr g hg
        | now =>
          intro g hg
          rcases List.mem_cons.1 hg with rfl | hg
          · exact go s.now fun _ => hnow
          · exact hr g hg
        | done => simp [Async.Fiber.over, Async.over, hc, hv] at ho
        | awaitAll | join =>
          intro g hg
          rcases List.mem_cons.1 hg with rfl | hg
          · exact go _ nofun
          · exact hr g hg
        | interrupt ids =>
          intro g hg
          obtain ⟨g, hg', rfl⟩ := List.mem_map.1 hg
          rcases List.mem_cons.1 hg' with rfl | hg
          · exact keep _ _ (go _ nofun)
          · exact keep _ _ (hr g hg)
        | guard =>
          intro g hg
          rcases List.mem_cons.1 hg with rfl | hg
          · exact go _ nofun
          · exact hr g hg
        | release =>
          cases hfs : f.fins with
          | nil => simp only [Async.Sched.act, hfs]; exact h.main
          | cons c cs =>
            intro g hg
            simp only [Async.Sched.act, hfs, List.mem_cons] at hg
            rcases hg with rfl | rfl | hg
            · exact new
            · exact go _ nofun
            · exact hr g hg
      · intro g hg
        rcases List.mem_cons.1 hg with rfl | hg
        · intro hi
          have := hf hi
          rw [hc] at this
          cases this with
          | step hk => exact hk _ fun h' hv' => by rw [hv] at hv'; cases hv'
        · exact hr g hg
    · rcases hs with ⟨-, -, rfl⟩ | ⟨u, k, o, hr', ho, -, hc, hv, rfl⟩ | ⟨u, k, u₁, hr', y, -, hc, hv, rfl⟩
      · unfold Async.Sched.close
        split
        · exact h.res
        · intro a ha
          simp only at ha
          split at ha
          · next hi =>
            have := hf hi
            split at ha
            · next hc => cases ha; rw [hc] at this; cases this with | pure h => exact h
            · cases ha
          · exact h.res a ha
      · have : (s.act f rest o fun x => k (cast hr'.symm x)).1.res = s.res := by
          cases o <;> simp only [Async.Sched.act] <;> (try split) <;> first | rfl | simp [Async.Fiber.over, Async.over, hc, hv] at ho
        rw [this]; exact h.res
      · exact h.res

section
variable [ra : Remove Async es es₁] {ε τ : Type} {es' : List Sig} [Remove (Abort ε) es es'] [Embeds (Abort ε) es]
  [Spares (Abort ε) es (es₁ := es₁)] [Member (Slots (Except ε τ)) es] [Beside (Slots (Except ε τ)) es (es₁ := es₁)]
  [Beside (Abort ε) es (es₁ := es₁)] {ms : Nat} {x : Pending es τ}

theorem timed_course (hx : Stoppable (es₁ := es₁) x) {s : Sched es (Option τ × Nat)}
    (h : Steps (es₁ := es₁) { queue := [{ id := 0, parent := 0, under := 0, comp := timed ε ms x }] } s) : Course (es₁ := es₁) ms s := by
  refine h.keep (I := Course (es₁ := es₁) ms) (fun {_ _} (h : Course (es₁ := es₁) ms _) hm => h.step hm) ⟨.alone _ rfl rfl rfl rfl ⟨rfl, rfl, rfl⟩ rfl rfl (.inl (timed_looks hx)), Nat.one_pos, ?_, nofun⟩
  intro f hf _
  rw [List.mem_singleton.1 hf]; exact timed_good

theorem Course.gives {s : Sched es (τ × Nat)} (h : Course (es₁ := es₁) ms s) {a : τ × Nat} (ha : Gives s a) : a.2 ≤ ms := by
  rcases ha with ha | ⟨f, hf, hi, hc⟩
  · exact h.res a ha
  · have := h.main f hf hi
    rw [hc] at this
    cases this with | pure h => exact h

/-- **A timeout ends by its deadline.** For every program that a timeout can stop, whatever
it does, any fuel, and other effects performed by anything that follows their rules: if
`Async.run` gives a result, no more than `ms` milliseconds passed between the start and
the return of the timeout. -/
theorem timeout_by_deadline (hx : Stoppable (es₁ := es₁) x) {R : Rules es₁} (A : Answers R) (n : Nat) {r : Option τ} {d : Nat}
    (h : A.run R.init (Async.run n (timed ε ms x)) = some (some (r, d))) : d ≤ ms := by
  rw [traced_run] at h
  replace h := result_of_back h
  obtain ⟨s, h1, h2⟩ := sched_steps (es := es) (es₁ := es₁) A n _ R.init
  exact (timed_course (es₁ := es₁) (ε := ε) hx h1).gives (h2 _ h)

/-- So does one on the scheduler with channels, where the program may also be waiting to
send or to receive. -/
theorem timeout_by_deadline_chan {κ : Type} [BEq κ] [ReflBEq κ] {es₂ : List Sig} [Remove (Chan κ) es₁ es₂] (hx : Stoppable (es₁ := es₁) x)
    {R : Rules es₂} (A : Answers R) (n : Nat) {r : Option τ} {d : Nat}
    (h : A.run R.init (Chan.run κ n (timed ε ms x)) = some (some (r, d))) : d ≤ ms := by
  rw [chan_run] at h
  replace h := result_of_back h
  obtain ⟨s, h1, h2⟩ := chan_steps (es₁ := es₁) (τ := κ) A n (timed ε ms x)
  exact (timed_course (es₁ := es₁) (ε := ε) hx h1).gives (h2 _ h)

end

/-! ## An example

A job that starts a fiber of its own, which sleeps `d` milliseconds, and sleeps `e` itself
while it holds a permit: with a limit of 50 ms it is over by then, for every `d` and `e`, and also
when others hold all the permits for ever. -/

namespace DeadlineExample

abbrev Row := [Async, Chan Unit, Slots (Except String Unit), Abort String]
abbrev Rest := [Chan Unit, Slots (Except String Unit), Abort String]

def job (s : Semaphore) (d e : Nat) : Pending Row Unit :=
  (Async.fork (Async.sleep d)).bind fun _ => s.withPermit (Async.sleep e)

theorem job_stoppable (s : Semaphore) (d e : Nat) : Stoppable (es₁ := Rest) (job s d e) := fun _ =>
  Mild.bind (Mild.fork (Mild.sleep d)) fun _ => Mild.withPermit (Mild.sleep e)

theorem job_by_deadline (s : Semaphore) (d e n : Nat) {R : Rules [Slots (Except String Unit), Abort String]} (A : Answers R)
    {r : Option Unit} {t : Nat} (h : A.run R.init (Chan.run Unit n (timed String 50 (job s d e))) = some (some (r, t))) : t ≤ 50 :=
  timeout_by_deadline_chan (es₁ := Rest) (job_stoppable s d e) A n h

/-! There is somebody who performs the effects so, and such runs do give results. -/

def rules : Rules [Slots (Except String Unit), Abort String] := .cons [] varRule (.cons () (fun _ _ _ _ _ => none) .nil)

def answers : Answers rules := .var (.abort .nil)

#guard answers.run rules.init (Chan.run Unit 100 (timed String 50 (es := Row) (es₁ := Rest) (Async.sleep 80))) == some (some (none, 50))
#guard answers.run rules.init (Chan.run Unit 100 (timed String 50 (es := Row) (es₁ := Rest) (Async.sleep 20))) == some (some (some (), 20))
-- A failure that nobody catches ends the run, and there is no result to speak of.
#guard answers.run rules.init (Chan.run Unit 100 (timed String 50 (es := Row) (es₁ := Rest) (Abort.fail "no" : Pending Row Unit))) == none

end DeadlineExample

end Ele.Trace
