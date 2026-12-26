import Ele.TraceLaws

/-!
# The pure scheduler is one of the schedules that the model allows

`Ele.Trace` has a model of every schedule, and `Ele.TraceLaws` proves laws of
each trace that replays on it. `Async.run` picks one schedule. This file proves
that it is one of those, so that the laws hold for it.

- `traced` is `Async.run`, made to write down what each fiber did. It performs
  the other effects by an `Answers`, which is anything that follows their rules.
  `traced_run`: it has the same result.
- `traced_replays`: its trace replays, for every program and any fuel. When the
  run came to its end, so has the model's, with the same result.

The proof is a simulation. `Sim s t` says that the scheduler's state `s` and the
model's `t` have the same fibers, with the same work left. Each step of the
scheduler is no event (a fiber passed over, or one that falls asleep) or one that
the model allows, and `Sim` holds again.

`Chan.run`, which also parks the fibers that wait on channels, shares this one's
steps. The same for it is in `Ele.ChanSched`.
-/

namespace Ele.Trace
open Async (Sched descendants busy)

variable {es es' : List Sig} {α : Type}

/-! ## The trace of a scheduler's run -/

/-- Someone who performs the other effects, in a way that the rules allow. `none` is an
operation that gets no answer: a typed failure (`Abort`), which no answer could follow. The
handler outside the scheduler then drops the rest of the run. -/
structure Answers (R : Rules es') where
  ans : R.World → (u : Union es') → Option (R.World × Union.Ret es' u)
  ok  : ∀ {w i u w' y}, ans w u = some (w', y) → R.step w i u u y = some (w', y)

/-- What the front fiber `f` does when it closes. -/
def closing (s : Sched es α) (f : Async.Fiber es α) : Event es' := match f.fins with
  | [] => .ended f.id
  | _ :: _ => .finalize f.id s.next

/-- What the front fiber `f` does when it performs `o`. A sleep is done when
the fiber wakes, not when it begins. -/
def doing (s : Sched es α) (f : Async.Fiber es α) (o : AsyncOp) : List (Event es') := match o with
  | .sleep ms => match f.wake with
    | none => []
    | some _ => [.op f.id (.sleep ms)]
  | .now => [.op f.id .now s.now]
  | .fork | .spawn | .release => [.op f.id o s.next]
  | _ => [.op f.id o]

/-- How a run stopped. -/
inductive Outcome (α : Type) where
  /-- Every fiber ended; the main fiber's result. -/
  | done (r : Option α)
  /-- Every fiber left waits for another one, for ever. -/
  | stuck (r : Option α)
  /-- An effect gave no answer, so a typed failure ended the whole run. -/
  | failed
  | outOfFuel

def Outcome.result : Outcome α → Option α
  | .done r | .stuck r => r
  | .failed | .outOfFuel => none

/-- What the scheduler gives back, if no failure went past it. -/
def Outcome.back : Outcome α → Option (Option α)
  | .failed => none
  | x => some x.result

theorem result_of_back {x : Outcome α} {a : α} (h : x.back = some (some a)) : x.result = some a := by
  cases x <;> cases h <;> rfl

/-- `Async.step`, with the other effects performed by `A`, writing down what
each fiber does. -/
def sched [r : Remove Async es es'] {R : Rules es'} (A : Answers R) : Nat → Sched es α → R.World → List (Event es') × Outcome α
  | 0, s, _ => match s.queue with
    | [] => ([], .done s.res)
    | _ :: _ => ([], .outOfFuel)
  | n + 1, s, w =>
    match s.queue with
    | [] => ([], .done s.res)
    | f :: rest =>
      if f.blocked s.now s.queue then
        match s.pass [] with
        | some s => sched A n s w
        | none => ([], .stuck s.result)
      else if f.over then
        let (tr, x) := sched A n (s.close f rest) w
        (closing s f :: tr, x)
      else match f.comp with
        | .pure _ => ([], .outOfFuel)
        | .suspend u k =>
          match r.view u with
          | .hit o h =>
            let (tr, x) := sched A n (s.act f rest o fun x => k (cast h.symm x)).1 w
            (doing s f o ++ tr, x)
          | .miss u' h =>
            match A.ans w u' with
            | none => ([], .failed)
            | some (w', y) =>
              let (tr, x) := sched A n { s with queue := { f with comp := k (cast h.symm y) } :: rest } w'
              (.other f.id u' y :: tr, x)

/-- Perform the effects of a program by `A`: its result, or `none` if it failed. -/
def Answers.run {R : Rules es'} (A : Answers R) {β : Type} : R.World → Pending es' β → Option β
  | _, .pure b => some b
  | w, .suspend u k => match A.ans w u with
    | none => none
    | some (w', y) => A.run w' (k y)

/-- Nobody is needed where there is no other effect. -/
def Answers.nil : Answers Rules.nil := ⟨fun _ u => (nomatch u), fun {_ _ u _ _} => nomatch u⟩

/-- `f` performs the effect `e`, and `A` the others. -/
def Answers.cons {e : Sig} {σ : Type} {s : σ} {rule : σ → (i : Nat) → (o o' : e.Op) → e.Ret o' → Option (σ × e.Ret o)} {R : Rules es'}
    (f : σ → (o : e.Op) → Option (σ × e.Ret o)) (hf : ∀ {s i o s' y}, f s o = some (s', y) → rule s i o o y = some (s', y)) (A : Answers R) :
    Answers (Rules.cons s rule R) where
  ans
    | (s, w), .inl o => (f s o).map fun (s, y) => ((s, w), y)
    | (s, w), .inr u => (A.ans w u).map fun (w, y) => ((s, w), y)
  ok := by
    rintro ⟨s, w⟩ i (o | u) w' y h <;> simp only [Option.map_eq_some_iff] at h <;> obtain ⟨⟨s', y'⟩, h, h'⟩ := h <;> cases h'
    · simp [Rules.cons, hf h]
    · simp [Rules.cons, A.ok h]

/-- State that all fibers share, as `Var.run` outside the scheduler keeps it. -/
def Answers.var {σ : Type} [BEq σ] [ReflBEq σ] {s : σ} {R : Rules es'} : Answers R → Answers (Rules.cons s varRule R) :=
  .cons (fun s o => match o with
    | .get => some (s, s)
    | .set s' => some (s', ())
    | .update f => some (f s, ())
    | .updateGet f => some (f s, f s))
    fun {s i o s' y} h => by cases o <;> cases h <;> simp [varRule]

/-- For the slots of `collectAll` and `timeout`. -/
scoped instance {ε α : Type} [DecidableEq ε] [DecidableEq α] : DecidableEq (Except ε α)
  | .ok a, .ok b => if h : a = b then .isTrue (h ▸ rfl) else .isFalse fun e => by cases e; exact h rfl
  | .error a, .error b => if h : a = b then .isTrue (h ▸ rfl) else .isFalse fun e => by cases e; exact h rfl
  | .ok _, .error _ | .error _, .ok _ => .isFalse nofun

/-- A failure has no answer: it ends the run, as it does with `Abort.run` outside the
scheduler. -/
def Answers.abort {ε : Type} {R : Rules es'} : Answers R → Answers (Rules.cons () (e := Abort ε) (fun _ _ _ _ _ => none) R) :=
  .cons (fun _ _ => none) nofun

theorem over_pure [r : Remove Async es es'] {f : Async.Fiber es α} {a : α} (h : f.comp = .pure a) : f.over = true := by
  simp [Async.Fiber.over, Async.over, h]

/-- **`sched` is the scheduler**: it ends as `Async.step` does. -/
theorem sched_step [r : Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) :
    ∀ (s : Sched es α) (w : R.World), A.run w (Async.step n s) = (sched A n s w).2.back := by
  induction n with
  | zero => intro s w; cases hq : s.queue <;> simp only [Async.step, sched, hq] <;> rfl
  | succ n ih =>
    intro s w
    cases hq : s.queue with
    | nil => simp only [Async.step, sched, hq]; rfl
    | cons f rest =>
      simp only [Async.step, sched, hq]
      by_cases hb : f.blocked s.now (f :: rest) = true
      · simp only [hb, ite_true]
        cases s.pass [] with
        | none => rfl
        | some s' => exact ih _ _
      · simp only [hb, Bool.false_eq_true, ite_false]
        by_cases ho : f.over = true
        · simp only [ho, ite_true]; exact ih _ _
        · simp only [ho, Bool.false_eq_true, ite_false]
          cases hc : f.comp with
          | pure a => exact absurd (over_pure hc) ho
          | suspend u k =>
            simp only
            cases hv : r.view u with
            | hit o h => exact ih _ _
            | miss u' h =>
              simp only [Answers.run]
              cases A.ans w u' with
              | none => rfl
              | some y => exact ih _ _

/-! ## The simulation -/

/-- The scheduler's fiber `g` and the model's fiber `m` are the same, at time
`now`. -/
structure Same [r : Remove Async es es'] (now : Nat) (g : Async.Fiber es α) (m : Fiber es α) : Prop where
  parent  : m.parent = g.parent
  under   : m.under = g.under
  comp    : m.comp = g.comp
  fins    : m.fins = g.fins
  final   : m.final = g.final
  stop    : m.stop ≠ .no ↔ g.stopped = true
  live    : m.ended = false
  closing : m.closing = true → g.over = true
  clock   : m.clock ≤ now
  /-- One that sleeps has not finished the `sleep` for the model. -/
  wake    : ∀ t, g.wake = some t → ∃ u k ms h, g.comp = .suspend u k ∧ r.view u = .hit (.sleep ms) h ∧ m.clock + ms ≤ t

/-- The scheduler's state `s` and the model's state `t` are the same. -/
structure Sim [Remove Async es es'] {W : Type} (s : Sched es α) (t : State es α W) : Prop where
  tree  : t.tree = s.tree
  nodup : (s.queue.map (·.id)).Nodup
  live  : ∀ g ∈ s.queue, ∃ m, t.fibers g.id = some m ∧ Same s.now g m
  /-- A fiber that is not in the queue has ended. -/
  gone  : ∀ i m, t.fibers i = some m → m.clock ≤ s.now ∧ i < s.next ∧ (m.ended = true ∨ ∃ g ∈ s.queue, g.id = i)
  main  : ∃ m, t.fibers 0 = some m ∧ (m.ended = true → s.res = match m.comp with | .pure a => some a | _ => none) ∧
    (s.res ≠ none → m.ended = true)

theorem Same.later [Remove Async es es'] {now now' : Nat} {g : Async.Fiber es α} {m : Fiber es α} (h : Same now g m)
    (hn : now ≤ now') : Same now' g m :=
  { h with clock := Nat.le_trans h.clock hn }

theorem Same.over [r : Remove Async es es'] {now : Nat} {g : Async.Fiber es α} {m : Fiber es α} (h : Same now g m) :
    m.over = g.over := by
  have hs : (m.stop != .no) = g.stopped := by
    have := h.stop
    cases hg : g.stopped <;> cases hm : m.stop <;> simp_all
  simp only [Fiber.over, Async.Fiber.over, h.comp, hs]

/-- Only the order of the queue, and the clock, may change by themselves. -/
theorem Sim.move [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) {q : List (Async.Fiber es α)}
    (hq : q.Perm s.queue) {now : Nat} (hn : s.now ≤ now) : Sim { s with queue := q, now } t where
  tree := h.tree
  nodup := (hq.map _).nodup_iff.2 h.nodup
  live g hg := by
    obtain ⟨m, h1, h2⟩ := h.live g (hq.mem_iff.1 hg)
    exact ⟨m, h1, h2.later hn⟩
  gone i m hm := by
    obtain ⟨h1, h2, h3⟩ := h.gone i m hm
    exact ⟨Nat.le_trans h1 hn, h2, h3.imp_right fun ⟨g, hg, he⟩ => ⟨g, hq.mem_iff.2 hg, he⟩⟩
  main := h.main

/-- One fiber changes. -/
theorem Sim.update [Remove Async es es'] {W W' : Type} {s : Sched es α} {t : State es α W} (h : Sim s t)
    {f f' : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (hi : f'.id = f.id)
    {m' : Fiber es α} (hs : Same s.now f' m') (w : W') :
    Sim { s with queue := f' :: rest }
      ({ fibers := fun n => if n = f.id then some m' else t.fibers n, tree := t.tree, world := w } : State es α W') where
  tree := h.tree
  nodup := by have := h.nodup; rw [hq] at this; simpa [hi] using this
  live g hg := by
    rcases List.mem_cons.1 hg with rfl | hg
    · exact ⟨m', by simp [hi], hs⟩
    · have hn := h.nodup
      rw [hq] at hn
      have hne : g.id ≠ f.id := fun he => by
        simp only [List.map_cons, List.nodup_cons, List.mem_map, not_exists, not_and] at hn
        exact hn.1 g hg he
      obtain ⟨m, h1, h2⟩ := h.live g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
      exact ⟨m, by simpa [hne] using h1, h2⟩
  gone i m hm := by
    by_cases he : i = f.id
    · subst he
      simp only [ite_true, Option.some.injEq] at hm
      subst hm
      obtain ⟨m, h1, -⟩ := h.live f (by rw [hq]; exact List.mem_cons_self)
      exact ⟨hs.clock, (h.gone _ _ h1).2.1, .inr ⟨f', List.mem_cons_self, hi⟩⟩
    · simp only [he, ite_false] at hm
      obtain ⟨h1, h2, h3⟩ := h.gone i m hm
      refine ⟨h1, h2, h3.imp_right fun ⟨g, hg, hge⟩ => ⟨g, ?_, hge⟩⟩
      rw [hq] at hg
      rcases List.mem_cons.1 hg with rfl | hg
      · exact absurd hge.symm he
      · exact List.mem_cons_of_mem _ hg
  main := by
    obtain ⟨m, h1, h2, h3⟩ := h.main
    by_cases he : 0 = f.id
    · obtain ⟨m₀, h4, h5⟩ := h.live f (by rw [hq]; exact List.mem_cons_self)
      rw [← he, h1] at h4; cases h4
      exact ⟨m', by simp [← he], (fun hc => by rw [hs.live] at hc; cases hc), fun hc => by rw [h5.live] at h3; cases h3 hc⟩
    · exact ⟨m, by simpa [he] using h1, h2, h3⟩

/-- A fiber starts, under the next id. -/
theorem Sim.add [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) {c : Async.Fiber es α}
    (hi : c.id = s.next) {m : Fiber es α} (hs : Same s.now c m) :
    t.fibers s.next = none ∧
    Sim { s with next := s.next + 1, tree := (s.next, c.parent) :: s.tree, queue := c :: s.queue }
      { t with fibers := fun n => if n = s.next then some m else t.fibers n, tree := (s.next, m.parent) :: t.tree } := by
  have hf : t.fibers s.next = none := by
    cases hc : t.fibers s.next with
    | none => rfl
    | some m => exact absurd (h.gone _ _ hc).2.1 (Nat.lt_irrefl _)
  have old : ∀ g ∈ s.queue, g.id ≠ s.next := fun g hg he => by
    obtain ⟨m, h1, -⟩ := h.live g hg
    rw [he, hf] at h1; cases h1
  refine ⟨hf, ?_, ?_, fun g hg => ?_, fun i m' hm => ?_, ?_⟩
  · simp [h.tree, hs.parent]
  · simp only [List.map_cons, List.nodup_cons, List.mem_map, not_exists, not_and]
    exact ⟨fun g hg he => old g hg (he.trans hi), h.nodup⟩
  · rcases List.mem_cons.1 hg with rfl | hg
    · exact ⟨m, by simp [hi], hs⟩
    · obtain ⟨m, h1, h2⟩ := h.live g hg
      exact ⟨m, by simpa [old g hg] using h1, h2⟩
  · by_cases he : i = s.next
    · subst he
      simp only [ite_true, Option.some.injEq] at hm
      subst hm
      exact ⟨hs.clock, Nat.lt_succ_self _, .inr ⟨c, List.mem_cons_self, hi⟩⟩
    · simp only [he, ite_false] at hm
      obtain ⟨h1, h2, h3⟩ := h.gone i m' hm
      exact ⟨h1, Nat.lt_succ_of_lt h2, h3.imp_right fun ⟨g, hg, hge⟩ => ⟨g, List.mem_cons_of_mem _ hg, hge⟩⟩
  · obtain ⟨m, h1, h2, h3⟩ := h.main
    have : (0 : Nat) ≠ s.next := fun he => by rw [he, hf] at h1; cases h1
    exact ⟨m, by simpa [this] using h1, h2, h3⟩

/-- One fiber ends. -/
theorem Sim.leave [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) {m : Fiber es α} (hm : t.fibers f.id = some m) :
    Sim { s with queue := rest, res := if f.id = 0 then (match f.comp with | .pure a => some a | _ => none) else s.res }
      { t with fibers := fun n => if n = f.id then some { m with closing := true, ended := true } else t.fibers n } := by
  have hn := h.nodup
  rw [hq] at hn
  simp only [List.map_cons, List.nodup_cons, List.mem_map, not_exists, not_and] at hn
  have hf := h.live f (by rw [hq]; exact List.mem_cons_self)
  obtain ⟨m₁, h1, h2⟩ := hf
  rw [hm] at h1; cases h1
  refine ⟨h.tree, hn.2, fun g hg => ?_, fun i m' hm' => ?_, ?_⟩
  · obtain ⟨m, h1, h2⟩ := h.live g (by rw [hq]; exact List.mem_cons_of_mem _ hg)
    exact ⟨m, by simpa [hn.1 g hg] using h1, h2⟩
  · by_cases he : i = f.id
    · subst he
      simp only [ite_true, Option.some.injEq] at hm'
      subst hm'
      exact ⟨h2.clock, (h.gone _ _ hm).2.1, .inl rfl⟩
    · simp only [he, ite_false] at hm'
      obtain ⟨h1, h2, h3⟩ := h.gone i m' hm'
      refine ⟨h1, h2, h3.imp_right fun ⟨g, hg, hge⟩ => ⟨g, ?_, hge⟩⟩
      rw [hq] at hg
      rcases List.mem_cons.1 hg with rfl | hg
      · exact absurd hge.symm he
      · exact hg
  · obtain ⟨m', h1, h3, h4⟩ := h.main
    by_cases he : 0 = f.id
    · exact ⟨_, by simp [← he]; rfl, (fun _ => by simp [← he, h2.comp]), fun _ => rfl⟩
    · exact ⟨m', by simpa [he] using h1, by simpa [Ne.symm he] using h3, by simpa [Ne.symm he] using h4⟩

/-- What waits for nobody in the scheduler does not in the model. -/
theorem Sim.settled [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) {i : Nat}
    (hb : busy s.queue i = false) : t.settled i = true := by
  refine List.all_eq_true.2 fun ⟨n, p⟩ _ => ?_
  show (n == i || match t.fibers n with | some g => g.under != i || g.ended | none => true) = true
  by_cases hn : n = i
  · simp [hn]
  · cases hm : t.fibers n with
    | none => simp
    | some m =>
      rcases (h.gone n m hm).2.2 with he | ⟨g, hg, rfl⟩
      · simp [he]
      · obtain ⟨m', h1, h2⟩ := h.live g hg
        rw [hm] at h1; cases h1
        have := List.any_eq_false.1 hb g hg
        simp only [Bool.and_eq_true, beq_iff_eq, bne_iff_ne, not_and, ne_eq] at this
        have hu : m.under ≠ i := fun hu => this (h2.under ▸ hu) hn
        simp [hu]

theorem over_mono [r : Remove Async es es'] {c : Pending es α} {b : Bool} (h : Async.over c b = true) : Async.over c true = true := by
  cases c with
  | pure a => rfl
  | suspend u k =>
    simp only [Async.over] at h ⊢
    split at h <;> simp_all

/-- An interruption stops the same fibers. -/
theorem Sim.interrupt [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) (i x : Nat) (ids : List Nat) :
    Sim { s with queue := s.queue.map (·.interrupt (descendants s.tree ids)) }
      (t.stopping (.op i (.interrupt ids) x : Event es')) := by
  have hid : ∀ g : Async.Fiber es α, (g.interrupt (descendants s.tree ids)).id = g.id := by
    intro g; unfold Async.Fiber.interrupt; split <;> rfl
  -- The mark changes nothing but `stop`, and only of a fiber that has not ended.
  have mk : ∀ (m : Fiber es α) (st : Stop), (m.mark st).clock = m.clock ∧ (m.mark st).ended = m.ended ∧ (m.mark st).comp = m.comp := by
    intro m st; unfold Fiber.mark; split <;> simp
  have same : ∀ g ∈ s.queue, ∀ m, Same s.now g m → ∀ st : Stop, st ≠ .no →
      Same s.now (g.interrupt (descendants s.tree ids)) (if (descendants s.tree ids).contains g.id then m.mark st else m) := by
    intro g _ m hm st hst
    unfold Async.Fiber.interrupt
    by_cases hc : (descendants s.tree ids).contains g.id = true
    · simp only [hc, Bool.true_and, ite_true]
      by_cases hf : g.final = true
      · have : m.mark st = m := by simp [Fiber.mark, hm.final, hf]
        simpa [hf, this] using hm
      · have hf' : g.final = false := by simpa using hf
        have ho : g.over = true → ({ g with stopped := true, wake := none } : Async.Fiber es α).over = true := over_mono
        have hs : (m.mark st).stop ≠ .no := by
          unfold Fiber.mark
          split
          · next hh => simp only [hm.final, hf', hm.live, Bool.false_or, beq_iff_eq] at hh; simp [hh]
          · exact hst
        have hr : (m.mark st).parent = m.parent ∧ (m.mark st).under = m.under ∧ (m.mark st).fins = m.fins ∧
            (m.mark st).final = m.final ∧ (m.mark st).closing = m.closing := by
          unfold Fiber.mark; split <;> simp
        obtain ⟨h1, h2, h3, h4, h5⟩ := hr
        obtain ⟨h6, h7, h8⟩ := mk m st
        simp only [hf', Bool.not_false, ite_true]
        exact ⟨h1.trans hm.parent, h2.trans hm.under, h8.trans hm.comp, h3.trans hm.fins, by simp [h4, hm.final, hf'],
          ⟨fun _ => rfl, fun _ => hs⟩, h7.trans hm.live, fun hh => ho (hm.closing (h5 ▸ hh)), h6 ▸ hm.clock, fun _ hh => nomatch hh⟩
    · have hc : (descendants s.tree ids).contains g.id = false := by simpa using hc
      simp only [hc, Bool.false_and, Bool.false_eq_true, ite_false]
      exact hm
  have hst : ∀ n, (if n = i then Stop.halted else .asked) ≠ .no := by intro n; split <;> simp
  refine ⟨h.tree, ?_, fun g hg => ?_, fun j m hm => ?_, ?_⟩
  · simpa [List.map_map, Function.comp_def, hid] using h.nodup
  · obtain ⟨g, hg', rfl⟩ := List.mem_map.1 hg
    obtain ⟨m, h1, h2⟩ := h.live g hg'
    refine ⟨_, ?_, same g hg' m h2 _ (hst g.id)⟩
    simp [State.stopping, hid, h1, h.tree]
  · simp only [State.stopping, Option.map_eq_some_iff] at hm
    obtain ⟨m, hm, rfl⟩ := hm
    obtain ⟨h1, h2, h3⟩ := h.gone j m hm
    have hk := mk m (if j = i then .halted else .asked)
    refine ⟨by split <;> simp [hk, h1], h2, ?_⟩
    rcases h3 with h3 | ⟨g, hg, rfl⟩
    · left; split <;> simp [hk, h3]
    · exact .inr ⟨_, List.mem_map_of_mem hg, hid g⟩
  · obtain ⟨m, h1, h2, h3⟩ := h.main
    have hk := mk m (if 0 = i then .halted else .asked)
    refine ⟨_, by simp only [State.stopping, h1, Option.map_some]; rfl, fun he => ?_, fun hr => by have := h3 hr; split <;> simp [hk, this]⟩
    have he' : m.ended = true := by split at he <;> simp_all
    have hc : (if (descendants t.tree ids).contains 0 then m.mark (if 0 = i then .halted else .asked) else m).comp = m.comp := by
      split <;> simp [hk]
    rw [h2 he', hc]

/-! ## One step -/

theorem stopping_ne {W : Type} {t : State es α W} {e : Event es'} (h : ∀ i ids x, e ≠ .op i (.interrupt ids) x) : t.stopping e = t := by
  unfold State.stopping
  split
  · exact absurd rfl (h _ _ _)
  · rfl

theorem run_one [Remove Async es es'] {R : Rules es'} {t t' : State es α R.World} {e : Event es'} (h : step R t e = some t') :
    run R t [e] = some t' := by simp [run, h]

/-- An event with no new fiber. -/
theorem step_plain [Remove Async es es'] {R : Rules es'} {t : State es α R.World} {e : Event es'} {m : Fiber es α} {v : Move es α R.World}
    (hm : t.fibers e.who = some m) (ha : t.allows e = true) (hv : m.move R t.world (t.seen e) e = some v) (hc : v.child = none) :
    step R t e = some (State.stopping { fibers := fun n => if n = e.who then some v.me else t.fibers n, tree := t.tree, world := v.world } e) := by
  simp [step, hm, ha, hv, hc, State.enter]

/-- An event that starts a fiber. -/
theorem step_child [Remove Async es es'] {R : Rules es'} {t : State es α R.World} {e : Event es'} {m : Fiber es α} {v : Move es α R.World}
    {j : Nat} {c : Fiber es α} (hm : t.fibers e.who = some m) (ha : t.allows e = true)
    (hv : m.move R t.world (t.seen e) e = some v) (hc : v.child = some (j, c)) (hj : t.fibers j = none)
    (hs : ∀ i ids x, e ≠ .op i (.interrupt ids) x) :
    step R t e = some { fibers := fun n => if n = j then some c else if n = e.who then some v.me else t.fibers n,
                        tree := (j, c.parent) :: t.tree, world := v.world } := by
  have hne : j ≠ e.who := fun h => by rw [h, hm] at hj; cases hj
  simp only [step, hm, ha, hv, hc, State.enter, hne, ite_false, hj, ite_true, Option.map_some, Option.some.injEq]
  exact stopping_ne hs

theorem foldl_le {β : Type} (f : Nat → β → Nat) (b : Nat) (hf : ∀ t x, t ≤ b → f t x ≤ b) :
    ∀ (l : List β) (t : Nat), t ≤ b → l.foldl f t ≤ b
  | [], _, h => h
  | x :: l, t, h => foldl_le f b hf l (f t x) (hf t x h)

/-- What a fiber waited for has a clock that is not ahead of the scheduler's. -/
theorem Sim.seen [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) (e : Event es') :
    t.seen e ≤ s.now := by
  unfold State.seen
  split
  · refine foldl_le _ _ (fun a n ha => ?_) _ _ (Nat.zero_le _)
    refine Nat.max_le.2 ⟨ha, ?_⟩
    show (match t.fibers n with | some g => g.clock | none => 0) ≤ s.now
    split
    · next g hg => exact (h.gone _ _ hg).1
    · exact Nat.zero_le _
  · refine foldl_le _ _ (fun a ⟨n, _⟩ ha => ?_) _ _ (Nat.zero_le _)
    show (match t.fibers n with | some g => _ | none => a) ≤ s.now
    split
    · next g hg =>
      split
      · exact Nat.max_le.2 ⟨ha, (h.gone _ _ hg).1⟩
      · exact ha
    · exact ha
  · exact Nat.zero_le _

/-- A fiber whose body is over closes. -/
theorem Sim.close [r : Remove Async es es'] {R : Rules es'} {s : Sched es α} {t : State es α R.World} (h : Sim s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (ho : f.over = true)
    (hb : busy s.queue f.id = false) :
    ∃ t', step R t (closing s f) = some t' ∧ Sim (s.close f rest) t' ∧ t'.world = t.world := by
  obtain ⟨m, hm, hs⟩ := h.live f (by rw [hq]; exact List.mem_cons_self)
  have hset := h.settled hb
  have ho' : m.over = true := hs.over.trans ho
  cases hf : f.fins with
  | nil =>
    simp only [closing, Sched.close, hf]
    refine ⟨_, step_plain (m := m) hm hset (v := { me := { m with closing := true, ended := true }, world := t.world }) ?_ rfl, ?_, rfl⟩
    · simp [Fiber.move, hs.live, ho', hs.fins, hf]
    · exact h.leave hq hm
  | cons c cs =>
    simp only [closing, Sched.close, hf]
    have h1 := h.update hq (f' := { f with fins := cs }) rfl
      (m' := { m with fins := cs, closing := true }) ⟨hs.parent, hs.under, hs.comp, rfl, hs.final, hs.stop, hs.live, fun _ => ho, hs.clock, hs.wake⟩ t.world
    obtain ⟨h2, h3⟩ := h1.add (c := { id := s.next, parent := s.next, under := f.id, comp := c, final := true }) rfl
      (m := { parent := s.next, under := f.id, comp := c, clock := m.clock, final := true })
      ⟨rfl, rfl, rfl, rfl, rfl, by simp, rfl, (fun hc => nomatch hc), hs.clock, (fun _ hc => nomatch hc)⟩
    refine ⟨_, step_child (m := m) hm hset (v := { me := { m with fins := cs, closing := true }, world := t.world, child := some (s.next, _) })
      ?_ rfl ?_ (fun _ _ _ hc => nomatch hc), h3.move (q := _ :: rest ++ [_]) ?_ (Nat.le_refl _), rfl⟩
    · simp [Fiber.move, hs.live, ho', hs.fins, hf]
    · simp only at h2; split at h2 <;> simp_all
    · exact (List.perm_append_singleton _ _).cons _

/-- A fiber that is not over and performs `o`, which is not a `guard`, was not
interrupted. -/
theorem Same.running [r : Remove Async es es'] {now : Nat} {g : Async.Fiber es α} {m : Fiber es α} (h : Same now g m)
    (ho : g.over = false) {u : Union es} {k : Union.Ret es u → Pending es α} {o : AsyncOp} {hr : Union.Ret es u = Async.Ret o}
    (hc : g.comp = .suspend u k) (hv : r.view u = .hit o hr) (hg : o ≠ .guard) : m.stop = .no := by
  cases hs : g.stopped with
  | false => cases hm : m.stop <;> first | rfl | (have := h.stop.1 (by simp [hm]); rw [hs] at this; cases this)
  | true =>
    exfalso
    simp only [Async.Fiber.over, Async.over, hc, hv, hs] at ho
    cases o <;> simp_all

/-- What the model makes of an operation that the scheduler lets through. -/
theorem Same.moves [r : Remove Async es es'] {R : Rules es'} {now : Nat} {g : Async.Fiber es α} {m : Fiber es α} (h : Same now g m)
    (ho : g.over = false) {u : Union es} {k : Union.Ret es u → Pending es α} {o : AsyncOp} {hr : Union.Ret es u = Async.Ret o}
    (hc : g.comp = .suspend u k) (hv : r.view u = .hit o hr) (w : R.World) (seen i x : Nat) :
    m.move R w seen (.op i o x) = m.act w seen i x o fun y => k (cast hr.symm y) := by
  have hcl : m.closing = false := by
    cases hm : m.closing with
    | false => rfl
    | true => rw [h.closing hm] at ho; cases ho
  have hmay : m.may o = true := by
    by_cases hg : o = .guard
    · subst hg; simp [Fiber.may, hcl, h.live]
    · simp [Fiber.may, hcl, h.live, h.running ho hc hv hg]
  unfold Fiber.move
  simp only
  split
  · next he => rw [h.comp, hc] at he; cases he
  · next u' k' he =>
    rw [h.comp, hc] at he
    cases he
    split
    · next he => rw [hv] at he; cases he
    · next he => rw [hv] at he; cases he; simp [hmay]

/-- The fiber goes on with `c`. -/
theorem Same.next [r : Remove Async es es'] {now : Nat} {g : Async.Fiber es α} {m : Fiber es α} (h : Same now g m)
    (ho : g.over = false) (hs : m.stop = .no) (c : Pending es α) (cs : List (Pending es α)) (t : Nat) (ht : t ≤ now) :
    Same now { g with comp := c, fins := cs, wake := none } { m.tick with comp := c, fins := cs, clock := t } where
  parent := h.parent
  under := h.under
  comp := rfl
  fins := rfl
  final := h.final
  stop := by have := h.stop; simpa [Fiber.tick, hs] using this
  live := h.live
  closing := fun hc => by have := h.closing hc; rw [ho] at this; cases this
  clock := ht
  wake := fun _ hc => nomatch hc

/-- Performing an operation. -/
theorem Sim.act [r : Remove Async es es'] {R : Rules es'} {s : Sched es α} {t : State es α R.World} (h : Sim s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (ho : f.over = false)
    (hb : f.blocked s.now s.queue = false) {u : Union es} {k : Union.Ret es u → Pending es α} {o : AsyncOp}
    {hr : Union.Ret es u = Async.Ret o} (hc : f.comp = .suspend u k) (hv : r.view u = .hit o hr) :
    ∃ t', run R t (doing s f o) = some t' ∧ Sim (s.act f rest o fun x => k (cast hr.symm x)).1 t' ∧ t'.world = t.world := by
  obtain ⟨m, hm, hs⟩ := h.live f (by rw [hq]; exact List.mem_cons_self)
  have hmv := fun w seen i x => hs.moves (R := R) ho hc hv w seen i x
  have hrun := hs.running ho hc hv
  simp only [Async.Fiber.blocked, Bool.or_eq_false_iff] at hb
  obtain ⟨hwake, hwait⟩ := hb
  simp only [Async.Fiber.waits, ho, Bool.false_eq_true, ite_false, hc, hv] at hwait
  have hw : (∀ ms, o ≠ .sleep ms) → f.wake = none := by
    intro hne
    cases hwk : f.wake with
    | none => rfl
    | some τ =>
      obtain ⟨u', k', ms, h', h1, h2, -⟩ := hs.wake τ hwk
      rw [hc] at h1; cases h1
      rw [hv] at h2; cases h2
      exact absurd rfl (hne ms)
  -- An operation after which the fiber has `c` left, and the clock `τ`.
  have plain : ∀ (x : Nat) (c : Pending es α) (τ : Nat), o ≠ .guard → τ ≤ s.now → t.allows (.op f.id o x : Event es') = true →
      (∀ ids, o ≠ .interrupt ids) →
      m.act t.world (t.seen (.op f.id o x : Event es')) f.id x o (fun y => k (cast hr.symm y)) =
        some { me := { m.tick with comp := c, clock := τ }, world := t.world } →
      ∃ t', run R t [.op f.id o x] = some t' ∧ Sim { s with queue := { f with comp := c, wake := none } :: rest } t' ∧ t'.world = t.world := by
    intro x c τ hg hτ ha hi hact
    have hn := hs.next ho (hrun hg) c f.fins τ hτ
    rw [← hs.fins] at hn
    have hn' : Same s.now { f with comp := c, wake := none } { m.tick with comp := c, clock := τ } :=
      { hn with fins := hs.fins }
    refine ⟨_, run_one ((step_plain (m := m) hm ha ((hmv _ _ _ _).trans hact) rfl).trans
      (congrArg some (stopping_ne fun i ids y he => ?_))), h.update hq (f' := { f with comp := c, wake := none }) rfl hn' t.world, rfl⟩
    cases he
    exact hi _ rfl
  -- An operation that starts `g`, and leaves the fiber `c` and the finalizers `cs`.
  have child : ∀ (c : Pending es α) (cs : List (Pending es α)) (g : Async.Fiber es α) (n : Fiber es α), o ≠ .guard →
      t.allows (.op f.id o s.next : Event es') = true → (∀ ids, o ≠ .interrupt ids) → g.id = s.next → Same s.now g n →
      m.act t.world (t.seen (.op f.id o s.next : Event es')) f.id s.next o (fun y => k (cast hr.symm y)) =
        some { me := { m.tick with comp := c, fins := cs }, world := t.world, child := some (s.next, n) } →
      ∃ t', run R t [.op f.id o s.next] = some t' ∧
        Sim { s with next := s.next + 1, tree := (s.next, g.parent) :: s.tree, queue := g :: { f with comp := c, fins := cs, wake := none } :: rest } t' ∧
        t'.world = t.world := by
    intro c cs g n hg ha hi hid hgn hact
    have h1 := h.update hq (f' := { f with comp := c, fins := cs, wake := none }) rfl (hs.next ho (hrun hg) c cs m.clock hs.clock) t.world
    obtain ⟨h2, h3⟩ := h1.add hid hgn
    refine ⟨_, run_one (step_child (m := m) hm ha ((hmv _ _ _ _).trans hact) rfl ?_ fun i ids y he => ?_), h3, rfl⟩
    · simp only at h2; split at h2 <;> simp_all
    · cases he; exact hi _ rfl
  have now : ∀ e : Event es', max m.clock (t.seen e) ≤ s.now := fun e => Nat.max_le.2 ⟨hs.clock, h.seen e⟩
  -- A new fiber at the front may as well be at the back.
  have back : ∀ {W : Type} {n : Nat} {tree : List (Nat × Nat)} {g f' : Async.Fiber es α} {t' : State es α W},
      Sim { s with next := n, tree, queue := g :: f' :: rest } t' → Sim { s with next := n, tree, queue := f' :: rest ++ [g] } t' :=
    fun h => h.move (q := _ :: rest ++ [_]) (by simpa using List.perm_append_comm (l₁ := _ :: rest) (l₂ := [_])) (Nat.le_refl _)
  cases o with
  | done => simp [Async.Fiber.over, Async.over, hc, hv] at ho
  | yield =>
    obtain ⟨t', h1, h2, h3⟩ := plain 0 (k (cast hr.symm ())) m.clock (by simp) hs.clock rfl (by simp) rfl
    refine ⟨t', h1, ?_, h3⟩
    have := h2.move (q := rest ++ [_]) (List.perm_append_comm (l₁ := rest) (l₂ := [_])) (Nat.le_refl _)
    simpa [Async.Sched.act, hw (by simp)] using this
  | awaitAll =>
    obtain ⟨t', h1, h2, h3⟩ := plain 0 (k (cast hr.symm ())) _ (by simp) (now _) (h.settled hwait) (by simp) rfl
    exact ⟨t', h1, by simpa [Async.Sched.act, hw (by simp)] using h2, h3⟩
  | join ids =>
    have ha : t.allows (.op f.id (.join ids) 0 : Event es') = true := by
      refine List.all_eq_true.2 fun n hn => ?_
      unfold State.gone
      split
      · next m' hm' =>
        rcases (h.gone n m' hm').2.2 with he | ⟨g, hg, rfl⟩
        · exact he
        · have := List.any_eq_false.1 hwait g hg
          simp [hn] at this
      · rfl
    obtain ⟨t', h1, h2, h3⟩ := plain 0 (k (cast hr.symm ())) _ (by simp) (now _) ha (by simp) rfl
    exact ⟨t', h1, by simpa [Async.Sched.act, hw (by simp)] using h2, h3⟩
  | now =>
    obtain ⟨t', h1, h2, h3⟩ := plain s.now (k (cast hr.symm s.now)) s.now (by simp) (Nat.le_refl _) rfl (by simp)
      (by simp [Fiber.act, hs.clock])
    exact ⟨t', h1, by simpa [Async.Sched.act, hw (by simp)] using h2, h3⟩
  | sleep ms =>
    cases hwk : f.wake with
    | none =>
      refine ⟨t, by simp [doing, hwk, run], ?_, rfl⟩
      have h1 := h.update hq (f' := { f with wake := some (s.now + ms) }) rfl (m' := m)
        { hs with wake := fun τ hτ => ⟨u, k, ms, hr, hc, hv, by cases hτ; have := hs.clock; omega⟩ } t.world
      have h2 := h1.move (q := rest ++ [_]) (List.perm_append_comm (l₁ := rest) (l₂ := [_])) (Nat.le_refl _)
      have h3 : ({ fibers := fun n => if n = f.id then some m else t.fibers n, tree := t.tree, world := t.world } : State es α R.World) = t := by
        have : (fun n => if n = f.id then some m else t.fibers n) = t.fibers := by
          funext n; split <;> simp_all
        rw [this]
      rw [h3] at h2
      simpa [Async.Sched.act, hwk] using h2
    | some τ =>
      obtain ⟨u', k', ms', h', h1, h2, h3⟩ := hs.wake τ hwk
      rw [hc] at h1; cases h1
      rw [hv] at h2; cases h2
      have hτ : τ ≤ s.now := by simpa [hwk] using hwake
      obtain ⟨t', h1, h2, h3⟩ := plain 0 (k (cast hr.symm ())) (m.clock + ms) (by simp) (by omega) rfl (by simp) rfl
      exact ⟨t', by simpa [doing, hwk] using h1, by simpa [Async.Sched.act, hwk] using h2, h3⟩
  | fork =>
    have hst := hrun (by simp)
    obtain ⟨t', h1, h2, h3⟩ := child (k (cast hr.symm false)) f.fins { id := s.next, parent := f.id, under := f.id, comp := k (cast hr.symm true) }
      { parent := f.id, under := f.id, comp := k (cast hr.symm true), clock := m.clock, stop := m.tick.stop } (by simp) rfl (by simp) rfl
      ⟨rfl, rfl, rfl, rfl, rfl, by simp [Fiber.tick, hst], rfl, (fun hc => nomatch hc), hs.clock, (fun _ hc => nomatch hc)⟩
      (by simp only [Fiber.act, ← hs.fins]; rfl)
    exact ⟨t', h1, by simpa [Async.Sched.act, hw (by simp)] using back h2, h3⟩
  | spawn =>
    have hst := hrun (by simp)
    obtain ⟨t', h1, h2, h3⟩ := child (k (cast hr.symm (false, s.next))) f.fins
      { id := s.next, parent := f.id, under := f.id, comp := k (cast hr.symm (true, s.next)) }
      { parent := f.id, under := f.id, comp := k (cast hr.symm (true, s.next)), clock := m.clock, stop := m.tick.stop } (by simp) rfl (by simp) rfl
      ⟨rfl, rfl, rfl, rfl, rfl, by simp [Fiber.tick, hst], rfl, (fun hc => nomatch hc), hs.clock, (fun _ hc => nomatch hc)⟩
      (by simp only [Fiber.act, ← hs.fins]; rfl)
    exact ⟨t', h1, by simpa [Async.Sched.act, hw (by simp)] using back h2, h3⟩
  | release =>
    cases hf : f.fins with
    | nil => simp [hf] at hwait
    | cons c cs =>
      obtain ⟨t', h1, h2, h3⟩ := child (k (cast hr.symm s.next)) cs
        { id := s.next, parent := s.next, under := f.id, comp := c, final := true }
        { parent := s.next, under := f.id, comp := c, clock := m.clock, final := true } (by simp) rfl (by simp) rfl
        ⟨rfl, rfl, rfl, rfl, rfl, by simp, rfl, (fun hc => nomatch hc), hs.clock, (fun _ hc => nomatch hc)⟩
        (by simp only [Fiber.act, hs.fins, hf])
      exact ⟨t', h1, by simpa [Async.Sched.act, hf, hw (by simp)] using h2, h3⟩
  | guard =>
    have hn : Same s.now { f with comp := k (cast hr.symm false), fins := k (cast hr.symm true) :: f.fins }
        { m with comp := k (cast hr.symm false), fins := k (cast hr.symm true) :: m.fins } :=
      { hs with
        comp := rfl
        fins := by simp [hs.fins]
        closing := fun hc => by have := hs.closing hc; rw [ho] at this; cases this
        wake := fun τ hτ => by rw [hw (by simp)] at hτ; cases hτ }
    exact ⟨_, run_one ((step_plain (m := m) hm rfl (hmv _ _ _ _) rfl).trans (congrArg some (stopping_ne fun _ _ _ he => nomatch he))),
      h.update hq (f' := { f with comp := k (cast hr.symm false), fins := k (cast hr.symm true) :: f.fins }) rfl hn t.world, rfl⟩
  | interrupt ids =>
    have hw := hw (by simp)
    have hn := hs.next ho (hrun (by simp)) (k (cast hr.symm ())) f.fins m.clock hs.clock
    rw [← hs.fins] at hn
    have hn' : Same s.now { f with comp := k (cast hr.symm ()) } { m.tick with comp := k (cast hr.symm ()) } :=
      { hn with fins := hs.fins, wake := fun τ hτ => by rw [hw] at hτ; cases hτ }
    exact ⟨_, run_one (step_plain (m := m) hm rfl (hmv _ _ _ _) rfl),
      (h.update hq (f' := { f with comp := k (cast hr.symm ()) }) rfl hn' t.world).interrupt (es' := es') f.id 0 ids, rfl⟩

/-- Performing another effect's operation: `v` was recorded, with the answer `x`,
and the rules make of it the answer `y`. -/
theorem Sim.perform [r : Remove Async es es'] {R : Rules es'} {s : Sched es α} {t : State es α R.World} (h : Sim s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (ho : f.over = false)
    {u : Union es} {k : Union.Ret es u → Pending es α} {u' : Union es'} {hr : Union.Ret es u = Union.Ret es' u'}
    (hc : f.comp = .suspend u k) (hv : r.view u = .miss u' hr) {v : Union es'} {x : Union.Ret es' v} {w : R.World} {y : Union.Ret es' u'}
    (hR : R.step t.world f.id u' v x = some (w, y)) :
    ∃ t', step R t (.other f.id v x) = some t' ∧
      Sim { s with queue := { f with comp := k (cast hr.symm y) } :: rest } t' ∧ t'.world = w := by
  obtain ⟨m, hm, hs⟩ := h.live f (by rw [hq]; exact List.mem_cons_self)
  have hcl : m.closing = false := by
    cases hm : m.closing with
    | false => rfl
    | true => have := hs.closing hm; rw [ho] at this; cases this
  have hst : m.stop = .no := by
    cases hg : f.stopped with
    | false => cases hm : m.stop <;> first | rfl | (have := hs.stop.1 (by simp [hm]); rw [hg] at this; cases this)
    | true => simp [Async.Fiber.over, Async.over, hc, hv, hg] at ho
  have hw : f.wake = none := by
    cases hwk : f.wake with
    | none => rfl
    | some τ =>
      obtain ⟨u₁, k₁, ms, h₁, h1, h2, -⟩ := hs.wake τ hwk
      rw [hc] at h1; cases h1
      rw [hv] at h2; cases h2
  have hn := hs.next ho hst (k (cast hr.symm y)) f.fins m.clock hs.clock
  rw [← hs.fins] at hn
  have hn' : Same s.now { f with comp := k (cast hr.symm y) } { m.tick with comp := k (cast hr.symm y) } :=
    { hn with fins := hs.fins, wake := fun τ hτ => by rw [hw] at hτ; cases hτ }
  refine ⟨_, (step_plain (m := m) hm rfl (v := { me := { m.tick with comp := k (cast hr.symm y) }, world := w })
    ?_ rfl).trans (congrArg some (stopping_ne fun _ _ _ he => nomatch he)),
    h.update hq (f' := { f with comp := k (cast hr.symm y) }) rfl hn' _, rfl⟩
  simp only [Fiber.move]
  split
  · next he => rw [hs.comp, hc] at he; cases he
  · next he =>
    rw [hs.comp, hc] at he
    cases he
    split
    · next he => rw [hv] at he; cases he
    · next he =>
      rw [hv] at he; cases he
      simp [Fiber.may, hcl, hs.live, hst, hR]

theorem Sim.other [r : Remove Async es es'] {R : Rules es'} (A : Answers R) {s : Sched es α} {t : State es α R.World} (h : Sim s t)
    {f : Async.Fiber es α} {rest : List (Async.Fiber es α)} (hq : s.queue = f :: rest) (ho : f.over = false)
    {u : Union es} {k : Union.Ret es u → Pending es α} {u' : Union es'} {hr : Union.Ret es u = Union.Ret es' u'}
    (hc : f.comp = .suspend u k) (hv : r.view u = .miss u' hr) {w : R.World} {y : Union.Ret es' u'} (ha : A.ans t.world u' = some (w, y)) :
    ∃ t', step R t (.other f.id u' y) = some t' ∧
      Sim { s with queue := { f with comp := k (cast hr.symm y) } :: rest } t' ∧ t'.world = w :=
  h.perform hq ho hc hv (A.ok ha)

/-! ## A whole run -/

theorem run_trans [Remove Async es es'] {R : Rules es'} (tr tr' : List (Event es')) :
    ∀ {t t' : State es α R.World}, run R t tr = some t' → run R t (tr ++ tr') = run R t' tr' := by
  induction tr with
  | nil => intro t t' h; cases h; rfl
  | cons e tr ih =>
    intro t t' h
    obtain ⟨t₁, h1, h2⟩ := run_cons h
    simp only [List.cons_append, run, h1]
    exact ih h2

/-- What is true of the model's state `t` when a run of the scheduler stops. -/
def Outcome.fits [Remove Async es es'] {W : Type} (t : State es α W) : Outcome α → Prop
  | .done x => t.complete = true ∧ t.result = x
  | .stuck x => ∃ s, Sim s t ∧ s.result = x
  | _ => True

/-- When the queue is empty, every fiber of the model has ended. -/
theorem Sim.done [Remove Async es es'] {W : Type} {s : Sched es α} {t : State es α W} (h : Sim s t) (hq : s.queue = []) :
    t.complete = true ∧ t.result = s.res := by
  have all : ∀ i m, t.fibers i = some m → m.ended = true := fun i m hm => by
    rcases (h.gone i m hm).2.2 with he | ⟨g, hg, -⟩
    · exact he
    · rw [hq] at hg; cases hg
  refine ⟨List.all_eq_true.2 fun ⟨n, p⟩ _ => ?_, ?_⟩
  · show t.gone n = true
    unfold State.gone
    split
    · next m hm => exact all n m hm
    · rfl
  · obtain ⟨m, h1, h2, h3⟩ := h.main
    rw [h2 (all 0 m h1)]
    unfold State.result
    rw [h1]
    obtain ⟨_, _, c, _⟩ := m
    cases c <;> rfl

theorem Sim.run [r : Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) :
    ∀ {s : Sched es α} {t : State es α R.World}, Sim s t →
      ∃ t', run R t (sched A n s t.world).1 = some t' ∧ (sched A n s t.world).2.fits t' := by
  induction n with
  | zero =>
    intro s t h
    cases hq : s.queue with
    | nil => simp only [sched, hq]; exact ⟨t, rfl, h.done hq⟩
    | cons f rest => simp only [sched, hq]; exact ⟨t, rfl, trivial⟩
  | succ n ih =>
    intro s t h
    cases hq : s.queue with
    | nil => simp only [sched, hq]; exact ⟨t, rfl, h.done hq⟩
    | cons f rest =>
      simp only [sched, hq]
      by_cases hb : f.blocked s.now (f :: rest) = true
      · simp only [hb, ite_true]
        cases hp : s.pass [] with
        | none => exact ⟨t, rfl, s, h, rfl⟩
        | some s' =>
          refine ih (s := s') ?_
          unfold Async.Sched.pass Async.Sched.passAmong at hp
          split at hp
          · simp only [Option.map_eq_some_iff] at hp
            obtain ⟨τ, -, rfl⟩ := hp
            exact h.move (.refl _) (Nat.le_max_left _ _)
          · next g post hd =>
            cases hp
            refine h.move ?_ (Nat.le_refl _)
            rw [← hd]
            exact List.perm_append_comm.trans (.of_eq List.takeWhile_append_dropWhile)
      · simp only [hb, Bool.false_eq_true, ite_false]
        have hb : f.blocked s.now s.queue = false := by rw [hq]; simpa using hb
        by_cases ho : f.over = true
        · simp only [ho, ite_true]
          have hbusy : busy s.queue f.id = false := by
            simp only [Async.Fiber.blocked, Bool.or_eq_false_iff, Async.Fiber.waits, ho, ite_true] at hb
            exact hb.2
          obtain ⟨t₁, h1, h2, h3⟩ := h.close (R := R) hq ho hbusy
          obtain ⟨t', h4, h5⟩ := ih h2
          rw [h3] at h4 h5
          exact ⟨t', by simp only [Trace.run, h1]; exact h4, h5⟩
        · simp only [ho, Bool.false_eq_true, ite_false]
          have ho : f.over = false := by simpa using ho
          cases hc : f.comp with
          | pure a => rw [over_pure hc] at ho; cases ho
          | suspend u k =>
            simp only
            cases hv : r.view u with
            | hit o hr =>
              obtain ⟨t₁, h1, h2, h3⟩ := h.act (R := R) hq ho hb hc hv
              obtain ⟨t', h4, h5⟩ := ih h2
              rw [h3] at h4 h5
              exact ⟨t', (run_trans _ _ h1).trans h4, h5⟩
            | miss u' hr =>
              simp only
              cases ha : A.ans t.world u' with
              | none => exact ⟨t, rfl, trivial⟩
              | some y =>
                obtain ⟨t₁, h1, h2, h3⟩ := h.other A hq ho hc hv ha
                obtain ⟨t', h4, h5⟩ := ih h2
                rw [h3] at h4 h5
                exact ⟨t', by simp only [Trace.run, h1]; exact h4, h5⟩

theorem sim_start [Remove Async es es'] (R : Rules es') (x : Pending es α) :
    Sim { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } (start R x) where
  tree := rfl
  nodup := by simp
  live g hg := by
    rw [List.mem_singleton.1 hg]
    exact ⟨_, rfl, rfl, rfl, rfl, rfl, rfl, by simp, rfl, (fun hc => nomatch hc), Nat.le_refl _, (fun _ hc => nomatch hc)⟩
  gone i m hm := by
    simp only [start] at hm
    split at hm
    · next hi => cases hm; subst hi; exact ⟨Nat.le_refl _, Nat.zero_lt_one, .inr ⟨_, List.mem_singleton_self _, rfl⟩⟩
    · cases hm
  main := ⟨_, rfl, (fun hc => nomatch hc), fun hc => absurd rfl hc⟩

/-- `Async.run`, with the other effects performed by `A`: what each fiber did,
and how the run stopped. -/
def traced [Remove Async es es'] {R : Rules es'} (A : Answers R) (fuel : Nat) (x : Pending es α) : List (Event es') × Outcome α :=
  sched A fuel { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } R.init

/-- `traced` is `Async.run`. -/
theorem traced_run [Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) (x : Pending es α) :
    A.run R.init (Async.run n x) = (traced A n x).2.back := sched_step A n _ _

/-- **The pure scheduler is one of the schedules that the model allows.** For
every program, any fuel, and other effects performed by anything that follows
the rules, the trace of the scheduler's run replays, so every law of
`Ele.TraceLaws` holds for it. If the run came to its end, every fiber has ended
in the model too, with the same result. -/
theorem traced_replays [Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) (x : Pending es α) :
    ∃ t, replay R x (traced A n x).1 = some t ∧ (traced A n x).2.fits t := (sim_start R x).run A n

/-- So on the scheduler, too, every finalizer is started exactly once in a run
that comes to its end. -/
theorem traced_finalizers_once [Remove Async es es'] {R : Rules es'} (A : Answers R) (n : Nat) (x : Pending es α) {r : Option α}
    (h : (traced A n x).2 = .done r) (i : Nat) :
    (traced A n x).1.countP (·.takes i) = (traced A n x).1.countP (·.guards i) := by
  obtain ⟨t, h1, h2⟩ := traced_replays A n x
  rw [h] at h2
  exact finalizers_once h1 h2.1 i

end Ele.Trace
