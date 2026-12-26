import Ele.TraceSched

/-!
# Progress: every run of the scheduler comes to a stop, and no fiber starves

`Async.run` takes fuel. `traced_ends` proves that for every program some amount
is enough, and `traced_result` that any more changes nothing. So the scheduler
stops in one of two ways: every fiber has ended, or every one that is left waits
for another and none is asleep (`pass_none`). That is a deadlock, as when two
fibers `join` each other.

Fairness is part of this. `turn` says that the first fiber in the queue that can
go on is next, after one step that passes over those before it; and since the work runs out,
no fiber can keep the others from their turn.

What gets smaller? A program is a tree without infinite branches, and performing
an operation goes from a tree to a branch of it. `fork` and `guard` replace one
tree by two of its branches, an interruption takes work away, and a finalizer that
starts or a fiber that falls asleep goes down in rank. So the pieces of work left
form a multiset in which a step replaces one piece by smaller ones, which cannot
go on for ever (`Shrink.wf`, the theorem of Dershowitz and Manna). Fibers that are
passed over do no work, but in a queue where one can go on, that one is next, and
in one where none can, time moves on and wakes one.
-/

namespace Ele

/-! ## Taking one thing away and putting smaller ones in its place -/

namespace Shrink
variable {β : Type} {r : β → β → Prop}

/-- `l'` is `l` with one element replaced by any number of smaller ones, in
any order. -/
def Less (r : β → β → Prop) (l' l : List β) : Prop :=
  ∃ a xs rest, l.Perm (a :: rest) ∧ l'.Perm (xs ++ rest) ∧ ∀ x ∈ xs, r x a

theorem Less.perm {l l' m m' : List β} (h : Less r l' l) (h1 : l.Perm m) (h2 : l'.Perm m') : Less r m' m := by
  obtain ⟨a, xs, rest, h3, h4, h5⟩ := h
  exact ⟨a, xs, rest, h1.symm.trans h3, h2.symm.trans h4, h5⟩

theorem acc_perm {l m : List β} (h : Acc (Less r) l) (hp : l.Perm m) : Acc (Less r) m :=
  ⟨_, fun _ hy => h.inv (hy.perm hp.symm (.refl _))⟩

theorem acc_cons (a : β) (ha : ∀ b, r b a → ∀ l, Acc (Less r) l → Acc (Less r) (b :: l)) :
    ∀ l, Acc (Less r) l → Acc (Less r) (a :: l) := by
  classical
  intro l hl
  induction hl with
  | intro l hl ih =>
    refine ⟨_, fun m hm => ?_⟩
    obtain ⟨b, xs, rest, h1, h2, h3⟩ := hm
    by_cases hb : a = b
    · subst hb
      have hr : Acc (Less r) rest := acc_perm ⟨_, hl⟩ (List.Perm.cons_inv h1)
      refine acc_perm ?_ h2.symm
      clear h2
      induction xs with
      | nil => exact hr
      | cons x xs ihx => exact ha x (h3 x List.mem_cons_self) _ (ihx fun y hy => h3 y (List.mem_cons_of_mem _ hy))
    · -- The one replaced is in `l`.
      have hbl : b ∈ l := by
        have := h1.mem_iff.2 (List.mem_cons_self (a := b))
        rcases List.mem_cons.1 this with h | h
        · exact absurd h.symm hb
        · exact h
      have h4 : l.Perm (b :: l.erase b) := List.perm_cons_erase hbl
      have h5 : rest.Perm (a :: l.erase b) :=
        List.Perm.cons_inv (h1.symm.trans ((h4.cons a).trans (.swap _ _ _)))
      have h6 : Less r (xs ++ l.erase b) l := ⟨b, xs, l.erase b, h4, .refl _, h3⟩
      refine acc_perm (ih _ h6) (.symm (h2.trans ((h5.append_left xs).trans ?_)))
      exact List.perm_middle

/-- **This cannot go on for ever**, if `r` cannot. -/
theorem wf (hr : WellFounded r) : WellFounded (Less r) := by
  refine ⟨fun l => ?_⟩
  induction l with
  | nil =>
    refine ⟨_, fun m hm => ?_⟩
    obtain ⟨a, xs, rest, h1, -, -⟩ := hm
    exact absurd h1.length_eq (by simp)
  | cons a l ih =>
    have : ∀ a, ∀ l, Acc (Less r) l → Acc (Less r) (a :: l) := fun a => hr.induction (C := fun a => ∀ l, Acc (Less r) l → Acc (Less r) (a :: l)) a
      fun a h => acc_cons a h
    exact this a l ih

end Shrink

namespace Trace
open Async (Sched busy)
open Shrink (Less)
variable {es es' : List Sig} {α : Type}

/-! ## What is left to do -/

/-- `c'` is what is left of `c` after its first operation. -/
def After (c' c : Pending es α) : Prop := ∃ u k y, c = .suspend u k ∧ c' = k y

/-- A program is a finite tree in depth, whatever it is answered. -/
theorem after_wf : WellFounded (After (es := es) (α := α)) := by
  refine ⟨fun c => ?_⟩
  induction c with
  | pure a => exact ⟨_, fun _ ⟨_, _, _, h, _⟩ => nomatch h⟩
  | suspend u k ih =>
    refine ⟨_, fun c' ⟨u', k', y, h, h'⟩ => ?_⟩
    cases h
    rw [h']
    exact ih y

/-- A piece of work: a program, and how it stands. A finalizer that waits its
turn (2) is before one that runs (1), and a fiber that sleeps or was stopped
(0) is after one that does not. -/
abbrev Item (es : List Sig) (α : Type) := Pending es α × Nat

def Smaller : Item es α → Item es α → Prop := Prod.Lex After (· < ·)

theorem smaller_wf : WellFounded (Smaller (es := es) (α := α)) := (Prod.lex ⟨_, after_wf⟩ ⟨_, Nat.lt_wfRel.wf⟩).wf

theorem Smaller.after {c' c : Pending es α} (h : After c' c) (i j : Nat) : Smaller (c', i) (c, j) := .left _ _ h
theorem Smaller.rank (c : Pending es α) {i j : Nat} (h : i < j) : Smaller (c, i) (c, j) := .right _ h

def rank (f : Async.Fiber es α) : Nat := if f.stopped || f.wake.isSome then 0 else 1

def items (f : Async.Fiber es α) : List (Item es α) := (f.comp, rank f) :: f.fins.map (·, 2)

/-- All that the fibers `q` have left to do. -/
def work (q : List (Async.Fiber es α)) : List (Item es α) := q.flatMap items

abbrev Dec : List (Item es α) → List (Item es α) → Prop := Relation.TransGen (Less Smaller)

theorem work_cons (f : Async.Fiber es α) (q : List (Async.Fiber es α)) : work (f :: q) = items f ++ work q := rfl

theorem work_perm {q q' : List (Async.Fiber es α)} (h : q.Perm q') : (work q).Perm (work q') := h.flatMap_right _

theorem less_left {l l' : List (Item es α)} (m : List (Item es α)) (h : Less Smaller l' l) : Less Smaller (m ++ l') (m ++ l) := by
  obtain ⟨a, xs, rest, h1, h2, h3⟩ := h
  exact ⟨a, xs, m ++ rest, (h1.append_left m).trans List.perm_middle,
    (h2.append_left m).trans (by simpa using (List.perm_append_comm (l₁ := m) (l₂ := xs)).append_right rest), h3⟩

theorem less_right {l l' : List (Item es α)} (m : List (Item es α)) (h : Less Smaller l' l) : Less Smaller (l' ++ m) (l ++ m) :=
  (less_left m h).perm List.perm_append_comm List.perm_append_comm

theorem Dec.perm {l l' m m' : List (Item es α)} (h : Dec l' l) (h1 : l.Perm m) (h2 : l'.Perm m') : Dec m' m := by
  induction h generalizing m with
  | single h => exact .single (h.perm h1 h2)
  | tail _ h ih => exact .tail (ih (.refl _)) (h.perm h1 (.refl _))

/-- One piece of work of the first fiber is replaced by smaller ones. -/
theorem dec_one {q q' : List (Async.Fiber es α)} {m : List (Item es α)} {a : Item es α} (xs : List (Item es α))
    (h1 : (work q).Perm (a :: m)) (h2 : (work q').Perm (xs ++ m)) (h3 : ∀ x ∈ xs, Smaller x a) : Dec (work q') (work q) :=
  .single ⟨a, xs, m, h1, h2, h3⟩

/-! ## Each step leaves less to do -/

theorem items_rank_zero {f : Async.Fiber es α} (h : (f.stopped || f.wake.isSome) = false) : rank f = 1 := by
  simp [rank, h]

theorem rank_le (f : Async.Fiber es α) (gone : List Nat) : rank (f.interrupt gone) ≤ rank f := by
  unfold Async.Fiber.interrupt
  split
  · simp [rank]
  · exact Nat.le_refl _

theorem Dec.left {l l' : List (Item es α)} (m : List (Item es α)) (h : Dec l' l) : Dec (m ++ l') (m ++ l) := by
  induction h with
  | single h => exact .single (less_left m h)
  | tail _ h ih => exact .tail ih (less_left m h)

theorem Dec.right {l l' : List (Item es α)} (m : List (Item es α)) (h : Dec l' l) : Dec (l' ++ m) (l ++ m) :=
  (h.left m).perm List.perm_append_comm List.perm_append_comm

/-- An interruption adds no work. -/
theorem work_interrupt (gone : List Nat) (q : List (Async.Fiber es α)) :
    work (q.map (·.interrupt gone)) = work q ∨ Dec (work (q.map (·.interrupt gone))) (work q) := by
  induction q with
  | nil => exact .inl rfl
  | cons f q ih =>
    simp only [List.map_cons, work_cons]
    have hf : items (f.interrupt gone) = items f ∨ Dec (items (f.interrupt gone)) (items f) := by
      have h1 : (f.interrupt gone).comp = f.comp ∧ (f.interrupt gone).fins = f.fins := by
        unfold Async.Fiber.interrupt; split <;> exact ⟨rfl, rfl⟩
      rcases Nat.lt_or_eq_of_le (rank_le f gone) with h | h
      · refine .inr (.single ⟨(f.comp, rank f), [(f.comp, rank (f.interrupt gone))], f.fins.map (·, 2), .refl _, ?_, ?_⟩)
        · simp [items, h1]
        · intro x hx; rw [List.mem_singleton.1 hx]; exact .rank _ h
      · exact .inl (by simp [items, h1, h])
    rcases hf with h | h <;> rcases ih with h' | h'
    · exact .inl (by rw [h, h'])
    · exact .inr (by rw [h]; exact h'.left _)
    · exact .inr (by rw [h']; exact h.right _)
    · exact .inr ((h'.left _).trans (h.right _))

theorem dec_close [Remove Async es es'] (s : Sched es α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) (hq : s.queue = f :: rest) :
    Dec (work (s.close f rest).queue) (work s.queue) := by
  rw [hq]
  unfold Async.Sched.close
  split
  · next c cs hf =>
    refine dec_one (a := (c, 2)) (m := (f.comp, rank f) :: cs.map (·, 2) ++ work rest) [(c, 1)] ?_ ?_ ?_
    · simp only [work_cons, items, hf, List.map_cons, List.cons_append]
      exact .swap _ _ _
    · refine (work_perm ((List.perm_append_comm (l₁ := rest) (l₂ := [{ f with fins := cs }])).cons _)).trans ?_
      simp [work, items, rank]
    · intro x hx; rw [List.mem_singleton.1 hx]; exact .rank _ (by decide)
  · next hf =>
    exact dec_one (a := (f.comp, rank f)) (m := work rest) [] (by simp [work_cons, items, hf]) (.refl _) (fun _ h => nomatch h)

/-- The first fiber `f` goes on with `f'`, and may start `new`. -/
theorem dec_next {f f' : Async.Fiber es α} {rest new q : List (Async.Fiber es α)} {u : Union es} {k : Union.Ret es u → Pending es α}
    (hc : f.comp = .suspend u k) (y : Union.Ret es u) (hf : f'.comp = k y) (hfin : f'.fins = f.fins)
    (hq : q.Perm (f' :: new ++ rest)) (hn : ∀ g ∈ new, g.fins = [] ∧ ∃ y, g.comp = k y) : Dec (work q) (work (f :: rest)) := by
  have hnew : work new = new.map fun g => (g.comp, rank g) := by
    clear hq
    induction new with
    | nil => rfl
    | cons g new ih =>
      rw [work_cons, ih fun g hg => hn g (List.mem_cons_of_mem _ hg)]
      simp [items, (hn g List.mem_cons_self).1]
  refine dec_one (a := (f.comp, rank f)) (m := f.fins.map (·, 2) ++ work rest)
    ((f'.comp, rank f') :: new.map fun g => (g.comp, rank g)) (.refl _) ((work_perm hq).trans ?_) ?_
  · simp only [List.cons_append, work_cons, items, hfin]
    refine .cons _ ?_
    rw [show work (new ++ rest) = work new ++ work rest from List.flatMap_append, hnew, ← List.append_assoc, ← List.append_assoc]
    exact List.perm_append_comm.append_right _
  · intro x hx
    rcases List.mem_cons.1 hx with rfl | hx
    · exact .after ⟨u, k, y, hc, hf⟩ _ _
    · obtain ⟨g, hg, rfl⟩ := List.mem_map.1 hx
      obtain ⟨y, hy⟩ := (hn g hg).2
      exact .after ⟨u, k, y, hc, hy⟩ _ _

theorem dec_act [r : Remove Async es es'] (s : Sched es α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) (hq : s.queue = f :: rest)
    (ho : f.over = false) (hb : f.blocked s.now s.queue = false) {u : Union es} {k : Union.Ret es u → Pending es α} {o : AsyncOp}
    {hr : Union.Ret es u = Async.Ret o} (hc : f.comp = .suspend u k) (hv : r.view u = .hit o hr) :
    Dec (work (s.act f rest o fun x => k (cast hr.symm x)).1.queue) (work s.queue) := by
  rw [hq]
  cases o with
  | fork =>
    exact dec_next (f' := { f with comp := k (cast hr.symm false) }) hc _ rfl rfl
      (new := [{ id := s.next, parent := f.id, under := f.id, comp := k (cast hr.symm true) }])
      (List.perm_append_comm.cons _) (by intro g hg; rw [List.mem_singleton.1 hg]; exact ⟨rfl, _, rfl⟩)
  | spawn =>
    exact dec_next (f' := { f with comp := k (cast hr.symm (false, s.next)) }) hc _ rfl rfl
      (new := [{ id := s.next, parent := f.id, under := f.id, comp := k (cast hr.symm (true, s.next)) }])
      (List.perm_append_comm.cons _) (by intro g hg; rw [List.mem_singleton.1 hg]; exact ⟨rfl, _, rfl⟩)
  | yield => exact dec_next (f' := { f with comp := k (cast hr.symm ()) }) (new := []) hc _ rfl rfl List.perm_append_comm (fun _ h => nomatch h)
  | sleep ms =>
    cases hw : f.wake with
    | none =>
      have hst : f.stopped = false := by simpa [Async.Fiber.over, Async.over, hc, hv] using ho
      refine dec_one (a := (f.comp, rank f)) (m := f.fins.map (·, 2) ++ work rest) [(f.comp, 0)] (.refl _) ?_ ?_
      · simp only [Async.Sched.act, hw]
        refine (work_perm List.perm_append_comm).trans ?_
        simp [work, items, rank]
      · intro x hx; rw [List.mem_singleton.1 hx]; exact .rank _ (by simp [rank, hst, hw])
    | some τ =>
      simp only [Async.Sched.act, hw]
      exact dec_next (f' := { f with comp := k (cast hr.symm ()), wake := none }) (new := []) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
  | now => exact dec_next (f' := { f with comp := k (cast hr.symm s.now) }) (new := []) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
  | awaitAll | join => exact dec_next (f' := { f with comp := k (cast hr.symm ()) }) (new := []) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
  | done => simp [Async.Fiber.over, Async.over, hc, hv] at ho
  | interrupt ids =>
    have h1 : Dec (work ({ f with comp := k (cast hr.symm ()) } :: rest)) (work (f :: rest)) :=
      dec_next (f' := { f with comp := k (cast hr.symm ()) }) (new := []) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
    simp only [Async.Sched.act]
    rcases work_interrupt (Async.descendants s.tree ids) ({ f with comp := k (cast hr.symm ()) } :: rest) with h | h
    · rw [h]; exact h1
    · exact h.trans h1
  | guard =>
    refine dec_one (a := (f.comp, rank f)) (m := f.fins.map (·, 2) ++ work rest)
      [(k (cast hr.symm false), rank f), (k (cast hr.symm true), 2)] (.refl _) (.refl _) ?_
    intro x hx
    simp only [List.mem_cons, List.not_mem_nil, or_false] at hx
    rcases hx with rfl | rfl <;> exact .after ⟨u, k, _, hc, rfl⟩ _ _
  | release =>
    cases hf : f.fins with
    | nil => simp [Async.Fiber.blocked, Async.Fiber.waits, ho, hc, hv, hf] at hb
    | cons c cs =>
      simp only [Async.Sched.act, hf]
      refine Relation.TransGen.trans (b := work ({ id := s.next, parent := s.next, under := f.id, comp := c, final := true } :: { f with fins := cs } :: rest)) ?_ ?_
      · exact (dec_next (f := { f with fins := cs }) (f' := { f with comp := k (cast hr.symm s.next), fins := cs }) (new := [])
          hc _ rfl rfl (.refl _) (fun _ h => nomatch h)).left _
      · refine dec_one (a := (c, 2)) (m := (f.comp, rank f) :: cs.map (·, 2) ++ work rest) [(c, 1)] ?_ ?_ ?_
        · simp only [work_cons, items, hf, List.map_cons, List.cons_append]
          exact .swap _ _ _
        · simp [work, items, rank]
        · intro x hx; rw [List.mem_singleton.1 hx]; exact .rank _ (by decide)

/-! ## A stopped fiber is awake -/

def Awake (q : List (Async.Fiber es α)) : Prop := ∀ g ∈ q, g.stopped = true → g.wake = none

theorem awake_close (s : Sched es α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) (h : Awake (f :: rest)) :
    Awake (s.close f rest).queue := by
  unfold Async.Sched.close
  split
  · intro g hg
    simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
    rcases hg with rfl | hg | rfl
    · exact fun _ => rfl
    · exact h g (List.mem_cons_of_mem _ hg)
    · exact h f List.mem_cons_self
  · exact fun g hg => h g (List.mem_cons_of_mem _ hg)

theorem awake_act (s : Sched es α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) (h : Awake (f :: rest)) (hq : s.queue = f :: rest)
    (o : AsyncOp) (k : Async.Ret o → Pending es α) (hs : ∀ ms, o = .sleep ms → f.stopped = false) :
    Awake (s.act f rest o k).1.queue := by
  have hf := h f List.mem_cons_self
  have hr : ∀ g ∈ rest, g.stopped = true → g.wake = none := fun g hg => h g (List.mem_cons_of_mem _ hg)
  cases o with
  | done => exact awake_close s f rest h
  | sleep ms =>
    have := hs ms rfl
    cases hw : f.wake <;> simp only [Async.Sched.act, hw] <;> intro g hg <;>
      simp only [List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
    · rcases hg with hg | rfl
      · exact hr g hg
      · intro h; simp [this] at h
    · rcases hg with rfl | hg
      · exact fun _ => rfl
      · exact hr g hg
  | interrupt ids =>
    simp only [Async.Sched.act]
    intro g hg
    obtain ⟨g', hg', rfl⟩ := List.mem_map.1 hg
    unfold Async.Fiber.interrupt
    split
    · exact fun _ => rfl
    · rcases List.mem_cons.1 hg' with rfl | hg'
      · exact hf
      · exact hr g' hg'
  | release =>
    cases hfs : f.fins <;> simp only [Async.Sched.act, hfs]
    · rw [hq]; exact h
    · intro g hg
      simp only [List.mem_cons] at hg
      rcases hg with rfl | rfl | hg
      · exact fun _ => rfl
      · exact hf
      · exact hr g hg
  | fork | spawn =>
    simp only [Async.Sched.act]
    intro g hg
    simp only [List.cons_append, List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
    rcases hg with rfl | hg | rfl
    · exact hf
    · exact hr g hg
    · exact fun _ => rfl
  | yield =>
    simp only [Async.Sched.act]
    intro g hg
    simp only [List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hg
    rcases hg with hg | rfl
    · exact hr g hg
    · exact hf
  | now | awaitAll | join | guard =>
    simp only [Async.Sched.act]
    intro g hg
    rcases List.mem_cons.1 hg with rfl | hg
    · exact hf
    · exact hr g hg

/-! ## Passing over blocked fibers -/

theorem blocked_perm [r : Remove Async es es'] (now : Nat) {q q' : List (Async.Fiber es α)} (h : q.Perm q') (f : Async.Fiber es α) :
    f.blocked now q = f.blocked now q' := by
  have ha : ∀ p : Async.Fiber es α → Bool, q.any p = q'.any p := fun p => by
    rw [Bool.eq_iff_iff, List.any_eq_true, List.any_eq_true]
    simp only [h.mem_iff]
  unfold Async.Fiber.blocked Async.Fiber.waits Async.busy
  simp only [ha]

theorem dropWhile_append {β : Type} {p : β → Bool} (pre : List β) {g : β} (post : List β) (h : ∀ f ∈ pre, p f = true) (hg : p g = false) :
    (pre ++ g :: post).dropWhile p = g :: post ∧ (pre ++ g :: post).takeWhile p = pre := by
  induction pre with
  | nil => simp [hg]
  | cons f pre ih =>
    have := ih fun f' h' => h f' (List.mem_cons_of_mem _ h')
    simp [h f List.mem_cons_self, this]

theorem dropWhile_eq_nil {β : Type} {p : β → Bool} : ∀ {l : List β}, l.dropWhile p = [] ↔ ∀ x ∈ l, p x = true
  | [] => by simp
  | a :: l => by
    cases h : p a with
    | true => simp [h, dropWhile_eq_nil (l := l)]
    | false => simp [h]

/-- **Every fiber gets its turn.** If those at the front are blocked and `g` is
not, then after one step `g` is first: the blocked ones go to the back, and
nothing else changes. -/
theorem turn [r : Remove Async es es'] {R : Rules es'} (A : Answers R) (w : R.World) {f g : Async.Fiber es α} (pre : List (Async.Fiber es α))
    (s : Sched es α) (post : List (Async.Fiber es α)) (hq : s.queue = f :: pre ++ g :: post) (hb : ∀ f' ∈ f :: pre, f'.blocked s.now s.queue = true)
    (hg : g.blocked s.now s.queue = false) (n : Nat) :
    sched A (n + 1) s w = sched A n { s with queue := g :: post ++ f :: pre } w := by
  have hq' : s.queue = f :: (pre ++ g :: post) := hq
  have hp : s.pass [] = some { s with queue := g :: post ++ f :: pre } := by
    have := dropWhile_append (p := (·.blocked s.now s.queue)) (f :: pre) post hb hg
    rw [← hq] at this
    simp only [Async.Sched.pass, Async.Sched.passAmong, List.append_nil, this.1, this.2]
  have hf := hb f List.mem_cons_self
  rw [hq'] at hf
  simp only [sched, hq', hf, ite_true, hp]

/-! ## Every run comes to a stop -/

theorem ends [r : Remove Async es es'] {R : Rules es'} (A : Answers R) {s : Sched es α} {t : State es α R.World} (h : Sim s t) (ha : Awake s.queue) :
    ∃ n, (sched A n s t.world).2 ≠ .outOfFuel := by
  have wf : WellFounded (Dec (es := es) (α := α)) := ⟨fun l => ((Shrink.wf smaller_wf).apply l).transGen⟩
  generalize hl : work s.queue = l
  induction wf.apply l generalizing s t with
  | intro l _ ih =>
  subst hl
  -- If the first fiber can go on, it leaves less to do.
  have go : ∀ {s' : Sched es α} {f rest}, Sim s' t → Awake s'.queue → (work s'.queue).Perm (work s.queue) → s'.queue = f :: rest →
      f.blocked s'.now s'.queue = false → ∃ n, (sched A n s' t.world).2 ≠ .outOfFuel := by
    intro s' f rest h ha hp hq hb
    have hb' := hb
    rw [hq] at hb'
    have ha' := ha; rw [hq] at ha'
    by_cases ho : f.over = true
    · have hbusy : busy s'.queue f.id = false := by
        simp only [Async.Fiber.blocked, Bool.or_eq_false_iff, Async.Fiber.waits, ho, ite_true] at hb
        exact hb.2
      obtain ⟨t₁, -, h2, h3⟩ := h.close (R := R) hq ho hbusy
      obtain ⟨n, hn⟩ := ih _ ((dec_close s' f rest hq).perm hp (.refl _)) h2 (awake_close s' f rest ha') rfl
      exact ⟨n + 1, by simpa only [sched, hq, hb', ho, ite_true, Bool.false_eq_true, ite_false, h3] using hn⟩
    · have ho : f.over = false := by simpa using ho
      cases hc : f.comp with
      | pure a => rw [over_pure hc] at ho; cases ho
      | suspend u k =>
        cases hv : r.view u with
        | hit o hr =>
          obtain ⟨t₁, -, h2, h3⟩ := h.act (R := R) hq ho hb hc hv
          obtain ⟨n, hn⟩ := ih _ ((dec_act s' f rest hq ho hb hc hv).perm hp (.refl _)) h2
            (awake_act s' f rest ha' hq o _ fun ms he => by subst he; simpa [Async.Fiber.over, Async.over, hc, hv] using ho) rfl
          exact ⟨n + 1, by simpa only [sched, hq, hb', ho, Bool.false_eq_true, ite_false, hc, hv, h3] using hn⟩
        | miss u' hr =>
          cases hy : A.ans t.world u' with
          | none => exact ⟨1, by simp [sched, hq, hb', ho, hc, hv, hy]⟩
          | some y =>
          obtain ⟨t₁, -, h2, h3⟩ := h.other A hq ho hc hv hy
          have hd : Dec (work ({ f with comp := k (cast hr.symm y.2) } :: rest)) (work s'.queue) := by
            rw [hq]; exact dec_next (f' := { f with comp := k (cast hr.symm y.2) }) (new := []) hc _ rfl rfl (.refl _) (fun _ h => nomatch h)
          obtain ⟨n, hn⟩ := ih _ (hd.perm hp (.refl _)) h2 (fun g hg => by
            rcases List.mem_cons.1 hg with rfl | hg
            · exact ha' f List.mem_cons_self
            · exact ha' g (List.mem_cons_of_mem _ hg)) rfl
          exact ⟨n + 1, by simpa only [sched, hq, hb', ho, Bool.false_eq_true, ite_false, hc, hv, hy, h3] using hn⟩
  -- If any fiber can go on, it gets its turn.
  have some_go : ∀ {s' : Sched es α}, Sim s' t → Awake s'.queue → s'.queue = s.queue →
      (∃ g ∈ s'.queue, g.blocked s'.now s'.queue = false) → ∃ n, (sched A n s' t.world).2 ≠ .outOfFuel := by
    intro s' h ha hqs ⟨g, hg, hb⟩
    have hfind : ∃ g', s'.queue.find? (fun g => !g.blocked s'.now s'.queue) = some g' := by
      rw [← Option.isSome_iff_exists, List.find?_isSome]; exact ⟨g, hg, by simp [hb]⟩
    obtain ⟨g', hg'⟩ := hfind
    obtain ⟨hb', pre, post, hq, hpre⟩ := List.find?_eq_some_iff_append.1 hg'
    have hb' : g'.blocked s'.now s'.queue = false := by simpa using hb'
    have hp : (g' :: post ++ pre).Perm s'.queue := by rw [hq]; exact List.perm_append_comm
    obtain ⟨n, hn⟩ := go (s' := { s' with queue := g' :: post ++ pre }) (h.move hp (Nat.le_refl _))
      (fun g hg => ha g (hp.mem_iff.1 hg)) (by rw [← hqs]; exact work_perm hp) rfl (by rw [blocked_perm _ hp]; exact hb')
    cases pre with
    | nil =>
      have e : { s' with queue := g' :: post ++ [] } = s' := by simp only [List.append_nil]; rw [show g' :: post = s'.queue from hq.symm]
      rw [e] at hn
      exact ⟨n, hn⟩
    | cons f pre => exact ⟨n + 1, by rw [turn A _ pre s' post hq (fun f hf => by simpa using hpre f hf) hb']; exact hn⟩
  cases hq : s.queue with
  | nil => exact ⟨0, by simp [sched, hq]⟩
  | cons f rest =>
    by_cases hall : s.queue.all (·.blocked s.now (s.queue ++ [])) = true
    · have hf : f.blocked s.now (f :: rest) = true := by
        have := List.all_eq_true.1 hall f (by rw [hq]; exact List.mem_cons_self)
        simpa [hq] using this
      have hdrop : s.queue.dropWhile (·.blocked s.now (s.queue ++ [])) = [] :=
        dropWhile_eq_nil.2 (List.all_eq_true.1 hall)
      cases hm : (s.queue.filterMap (·.wake)).min? with
      | none =>
        have e : s.pass [] = none := by simp only [Async.Sched.pass, Async.Sched.passAmong, hdrop, hm, Option.map_none]
        exact ⟨1, by simp [sched, hq, hf, e]⟩
      | some τ =>
        -- Time moves on, and one of the sleepers wakes.
        have hmem := List.min?_mem hm
        obtain ⟨g, hg, hw⟩ := List.mem_filterMap.1 hmem
        obtain ⟨m, -, hs⟩ := h.live g hg
        obtain ⟨u, k, ms, hr, hc, hv, -⟩ := hs.wake τ hw
        have hst : g.stopped = false := by
          cases hst : g.stopped with
          | false => rfl
          | true => rw [ha g hg hst] at hw; cases hw
        have hgo : g.blocked (max s.now τ) s.queue = false := by
          simp [Async.Fiber.blocked, Async.Fiber.waits, Async.Fiber.over, Async.over, hc, hv, hw, hst, Nat.le_max_right]
        obtain ⟨n, hn⟩ := some_go (s' := { s with now := max s.now τ }) (h.move (.refl _) (Nat.le_max_left _ _)) ha rfl ⟨g, hg, hgo⟩
        exact ⟨n + 1, by
          have e : s.pass [] = some { s with now := max s.now τ } := by simp only [Async.Sched.pass, Async.Sched.passAmong, hdrop, hm, Option.map_some]
          simpa only [sched, hq, hf, ite_true, e] using hn⟩
    · obtain ⟨g, hg, hb⟩ := List.all_eq_false.1 (by simpa using hall : s.queue.all (·.blocked s.now (s.queue ++ [])) = false)
      exact some_go h ha rfl ⟨g, hg, by simpa using hb⟩

/-- **No program runs for ever, and no fiber starves.** For every program and
every way to perform its other effects, some amount of fuel is enough. Then
every fiber has ended (`done`), or nothing can happen: all that are left wait
for each other, and none is asleep (`stuck`, see `pass_none`), or a typed failure went
past the scheduler and ended the run (`failed`). -/
theorem traced_ends [Remove Async es es'] {R : Rules es'} (A : Answers R) (x : Pending es α) :
    ∃ n, (traced A n x).2 ≠ .outOfFuel :=
  ends A (sim_start R x) (fun g hg => by rw [List.mem_singleton.1 hg]; exact fun _ => rfl)

/-- The scheduler gives up only when every fiber that is left waits for
another one, and none is asleep. -/
theorem pass_none [Remove Async es es'] {s : Sched es α} (h : s.pass [] = none) :
    ∀ g ∈ s.queue, g.wake = none ∧ g.waits s.queue = true := by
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

/-- More fuel than enough changes nothing. -/
theorem sched_more [r : Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) :
    ∀ (s : Sched es α) (w : R.World), (sched A n s w).2 ≠ .outOfFuel → sched A (n + 1) s w = sched A n s w := by
  induction n with
  | zero =>
    intro s w h
    cases hq : s.queue with
    | nil => simp [sched, hq]
    | cons f rest => simp [sched, hq] at h
  | succ n ih =>
    intro s w h
    cases hq : s.queue with
    | nil => simp [sched, hq]
    | cons f rest =>
      rw [sched.eq_def A (n + 1 + 1), sched.eq_def A (n + 1)]
      rw [sched.eq_def A (n + 1)] at h
      simp only [hq] at h ⊢
      split
      · next hb =>
        simp only [hb, ite_true] at h
        cases hp : s.pass [] with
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
            cases hv : r.view u with
            | hit o hr => simp only [hv] at h ⊢; rw [ih _ _ h]
            | miss u' hr =>
              simp only [hv] at h ⊢
              cases hy : A.ans w u' with
              | none => rfl
              | some y => simp only [hy] at h ⊢; rw [ih _ _ h]

/-- So a program has one result, however much fuel it is given beyond what is
enough. -/
theorem traced_result [Remove Async es es'] {R : Rules es'} (A : Answers R) (x : Pending es α) :
    ∃ n, (traced A n x).2 ≠ .outOfFuel ∧ ∀ m, traced A (n + m) x = traced A n x := by
  obtain ⟨n, hn⟩ := traced_ends A x
  refine ⟨n, hn, fun m => ?_⟩
  induction m with
  | zero => rfl
  | succ m ih => exact (sched_more A (n + m) _ _ (by rw [show sched A (n + m) _ _ = _ from ih]; exact hn)).trans ih

end Trace
end Ele
