import Ele.Deadline

/-!
# `collectAll` gives every result, in order

`Async.collectAll ε xs` runs each program in a fiber of its own. Each fiber leaves its result
in a slot that all fibers share, under its own id, and the caller waits for them and takes the
results out. This file proves for whole runs, on **every** schedule that the trace model
allows, that the caller gets a result of each program, in order, or the failure of the first
program that failed. No result is lost, taken twice or given to another caller, also when
calls nest, when a `timeout` stops some of them, and when fibers outlive each other.

- `EndsIn τ P E x`: the program `x` ends in a value of which `P` holds, or in an `ε` failure
  of which `E` holds. The rules `EndsIn.bind`, `EndsIn.collectAll`, `EndsIn.timeout`,
  `EndsIn.fork`, `EndsIn.ensuring` … build it up along a program.
- `EndsIn.collectAll`: the law of `collectAll`. If each `xs[n]` ends as `P n` and `E n` say,
  then `collectAll` gives as many values as there are programs, the `n`th one as `P n` says, or
  a failure as `E n` says for an `n` before which every program gave a value.
- `EndsIn.replayed`, `EndsIn.run`, `EndsIn.run_chan`: what a run gives is what `EndsIn` says,
  for every trace that replays, and so for `Async.run` and `Chan.run`.

The condition is in the rules: a program may not interrupt a child of `collectAll` by its id,
nor touch the slots by itself, and a fiber or a finalizer it starts may not fail with an `ε` of
its own. The slots are those of one failure type and one result type.

The proof gives each fiber notes: what it has to leave in its slot, whose slots it will read,
and which fibers it may interrupt. `Fine` says that a program keeps to its notes, `Kept` that
the slots and the notes of all fibers agree, and `step_kept` that every event keeps that. The
main point is about interruption: a child that is stopped leaves no result, but then the
fiber that started it is stopped too (`Kept.mark`), so nobody is left to miss it. After the
`join`, every child has ended, so its slot is filled.
-/

namespace Ele.Trace
open Async (descendants)

variable {es es₁ es₂ es₃ : List Sig} {α β ρ ε τ : Type}

/-! ## What a program does with the slots -/

/-- A fiber that this one started, and whose slot it will read: what the result there
satisfies; whether no one may interrupt it but by interrupting this one too (`strict`);
and whether this one has waited for it (`ready`). -/
structure Kid (ρ : Type) where
  id     : Nat
  gives  : ρ → Prop
  strict : Bool
  ready  : Bool := false

/-- What this fiber has to leave in its own slot: its id, and what the result satisfies. -/
abbrev Due (ρ : Type) := Option (Nat × (ρ → Prop))

/-- What a fiber knows of the slots `L` when it reads the one of `k`. -/
def Kid.reads (L : List (Nat × ρ)) (k : Kid ρ) : Prop :=
  (∀ r, L.lookup k.id = some r → k.gives r) ∧ (k.strict = true → k.ready = true → L.lookup k.id ≠ none)

/-- After a `join ids`. -/
def Kid.joined (ids : List Nat) (k : Kid ρ) : Kid ρ := { k with ready := k.ready || ids.contains k.id }

/-- Operations of `Async` that have nothing to do with the slots. -/
def plainOp : AsyncOp → Prop
  | .yield | .awaitAll | .sleep _ | .now | .release => True
  | _ => False

/-- `Fine Q E d ks pl x`: what is left of a fiber is `x`. It has `d` to leave in its slot,
reads the slots of `ks` and no others, interrupts fibers of `pl` only, and ends in a value
as `Q` says or in an `ε` failure as `E` says. -/
inductive Fine [ra : Remove Async es es₁] [rs : Remove (Slots ρ) es₁ es₂] [re : Remove (Abort ε) es es₃]
    (Q : Due ρ → α → Prop) (E : Due ρ → ε → Prop) : Due ρ → List (Kid ρ) → List Nat → Pending es α → Prop where
  | pure {d pl a} : Q d a → Fine Q E d [] pl (.pure a)
  | fail {d pl u k e h u₁ h₁} : ra.view u = .miss u₁ h₁ → re.view u = .hit (.fail e) h → E d e → Fine Q E d [] pl (.suspend u k)
  | done {ks pl u k h} : ra.view u = .hit .done h → Fine Q E none ks pl (.suspend u k)
  | plain {d ks pl u k o h} : ra.view u = .hit o h → plainOp o → (∀ y, Fine Q E d ks pl (k y)) → Fine Q E d ks pl (.suspend u k)
  | fork {d ks pl u k h} : ra.view u = .hit .fork h → Fine Q E d ks pl (k (cast h.symm false)) →
      Fine Q E none [] pl (k (cast h.symm true)) → Fine Q E d ks pl (.suspend u k)
  | guard {d ks pl u k h} : ra.view u = .hit .guard h → Fine Q E d ks pl (k (cast h.symm false)) →
      Fine Q E none [] pl (k (cast h.symm true)) → Fine Q E d ks pl (.suspend u k)
  /-- It starts a fiber that may be interrupted by name, and has no slot. -/
  | spawn {d ks pl u k h} : ra.view u = .hit .spawn h → (∀ i, Fine Q E d ks (i :: pl) (k (cast h.symm (false, i)))) →
      (∀ i, Fine Q E none [] (i :: pl) (k (cast h.symm (true, i)))) → Fine Q E d ks pl (.suspend u k)
  /-- It starts a fiber that leaves its result in a slot. -/
  | child {d ks pl u k h} (C : ρ → Prop) (b : Bool) : ra.view u = .hit .spawn h →
      (∀ i, Fine Q E d (⟨i, C, b, false⟩ :: ks) (if b then pl else i :: pl) (k (cast h.symm (false, i)))) →
      (∀ i, Fine Q E (some (i, C)) [] pl (k (cast h.symm (true, i)))) → Fine Q E d ks pl (.suspend u k)
  | join {d ks pl u k ids h} : ra.view u = .hit (.join ids) h → (∀ y, Fine Q E d (ks.map (·.joined ids)) pl (k y)) →
      Fine Q E d ks pl (.suspend u k)
  | interrupt {d ks pl u k ids h} : ra.view u = .hit (.interrupt ids) h → (∀ i ∈ ids, i ∈ pl) → (∀ y, Fine Q E d ks pl (k y)) →
      Fine Q E d ks pl (.suspend u k)
  | other {d ks pl u k u₁ h₁ u₂ h₂} : ra.view u = .miss u₁ h₁ → rs.view u₁ = .miss u₂ h₂ → (∀ o h, re.view u ≠ .hit o h) →
      (∀ y, Fine Q E d ks pl (k y)) → Fine Q E d ks pl (.suspend u k)
  | get {d ks pl u k u₁ h₁ h₂} : ra.view u = .miss u₁ h₁ → rs.view u₁ = .hit .get h₂ →
      (∀ L : List (Nat × ρ), (∀ k ∈ ks, k.reads L) → Fine Q E d ks pl (k (cast h₁.symm (cast h₂.symm L)))) →
      Fine Q E d ks pl (.suspend u k)
  /-- It leaves its result. -/
  | put {ks pl u k u₁ h₁ f h₂ i C r} : ra.view u = .miss u₁ h₁ → rs.view u₁ = .hit (.update f) h₂ → f = ((i, r) :: ·) → C r →
      (∀ y, Fine Q E none ks pl (k y)) → Fine Q E (some (i, C)) ks pl (.suspend u k)
  /-- It empties slots of its own fibers. -/
  | take {d ks pl u k u₁ h₁ f h₂} (ids : List Nat) : ra.view u = .miss u₁ h₁ → rs.view u₁ = .hit (.update f) h₂ →
      (∀ L i, (f L).lookup i = if i ∈ ids then none else L.lookup i) → (∀ i ∈ ids, ∃ k ∈ ks, k.id = i) →
      (∀ y, Fine Q E d (ks.filter fun k => !ids.contains k.id) pl (k y)) → Fine Q E d ks pl (.suspend u k)

/-! ## The invariant -/

/-- What the proof keeps beside the state: what each fiber has to do, and which fibers may
be interrupted by name. -/
structure Notes (ρ : Type) where
  due   : Nat → Due ρ
  kids  : Nat → List (Kid ρ)
  plain : Nat → List Nat
  loose : Nat → Prop

/-- `f`, but `x` at `i`. -/
def upd {γ : Type} (f : Nat → γ) (i : Nat) (x : γ) : Nat → γ := fun n => if n = i then x else f n

@[simp] theorem upd_same {γ : Type} (f : Nat → γ) (i : Nat) (x : γ) : upd f i x i = x := by simp [upd]
theorem upd_ne {γ : Type} {f : Nat → γ} {i n : Nat} {x : γ} (h : n ≠ i) : upd f i x n = f n := by simp [upd, h]

abbrev Fibers (es : List Sig) (α : Type) := Nat → Option (Fiber es α)

/-- Fiber `n` started `k`, and will find in its slot what it expects. -/
def Right (F : Fibers es α) (L : List (Nat × ρ)) (due : Nat → Due ρ) (loose : Nat → Prop) (n : Nat) (k : Kid ρ) : Prop :=
  ∃ c p, F k.id = some c ∧ F n = some p ∧ c.parent = n ∧ c.final = false ∧
    (∀ r, L.lookup k.id = some r → k.gives r) ∧
    (∀ x, due k.id = some x → x = (k.id, k.gives)) ∧
    (due k.id ≠ none ∨ L.lookup k.id ≠ none ∨ c.stop ≠ .no) ∧
    (k.strict = true → ¬ loose k.id ∧ (c.stop ≠ .no → p.stop ≠ .no ∨ p.ended = true) ∧
      (k.ready = true → L.lookup k.id ≠ none ∨ p.stop = .halted))

structure Kept [Remove Async es es₁] [Remove (Slots ρ) es₁ es₂] [Remove (Abort ε) es es₃] (Q : Due ρ → α → Prop) (E : Due ρ → ε → Prop)
    (F : Fibers es α) (tree : List (Nat × Nat)) (L : List (Nat × ρ)) (N : Notes ρ) : Prop where
  fine  : ∀ n g, F n = some g → Fine Q E (N.due n) (N.kids n) (N.plain n) g.comp ∧ ∀ z ∈ g.fins, Fine Q E none [] (N.plain n) z
  own   : ∀ n g x, F n = some g → N.due n = some x → x.1 = n
  fresh : ∀ i, L.lookup i ≠ none → ∃ g, F i = some g
  plain : ∀ n g, F n = some g → ∀ i ∈ N.plain n, N.loose i
  loose : ∀ i, N.loose i → ∃ g, F i = some g ∧ g.final = false
  kids  : ∀ n g, F n = some g → ∀ k ∈ N.kids n, Right F L N.due N.loose n k
  tree  : ∀ n p, (n, p) ∈ tree → ∃ g, F n = some g ∧ g.parent = p
  final : ∀ n g, F n = some g → g.final = true → g.parent = n
  ended : ∀ n g, F n = some g → g.ended = true → g.stop = .no → N.due n = none

section
variable [ra : Remove Async es es₁] [rs : Remove (Slots ρ) es₁ es₂] [re : Remove (Abort ε) es es₃]
  {Q : Due ρ → α → Prop} {E : Due ρ → ε → Prop} {F : Fibers es α} {tree : List (Nat × Nat)} {L : List (Nat × ρ)} {N : Notes ρ}

/-- Fiber `q` goes from `f` to `f'`, and changes the slots to `L'`: its own, or those of
its own fibers that it is done with. -/
theorem Kept.turn (h : Kept Q E F tree L N) {q : Nat} {f f' : Fiber es α} {L' : List (Nat × ρ)} {d' : Due ρ} {ks' : List (Kid ρ)}
    {pl' : List Nat}
    (hf : F q = some f) (hp : f'.parent = f.parent) (hl : f'.final = f.final)
    (hs : f.stop ≠ .no ↔ f'.stop ≠ .no) (hs' : f.stop = .halted → f'.stop = .halted) (he : f.ended = true → f'.ended = true)
    (hfine : Fine Q E d' ks' pl' f'.comp ∧ ∀ z ∈ f'.fins, Fine Q E none [] pl' z) (hpl : ∀ i ∈ pl', N.loose i)
    (hend : f'.ended = true → f'.stop = .no → d' = none)
    (hd : d' = N.due q ∨ (d' = none ∧ L'.lookup q ≠ none))
    (hL : ∀ i, L'.lookup i = L.lookup i ∨ (L'.lookup i = none ∧ (∃ k ∈ N.kids q, k.id = i) ∧ ∀ k ∈ ks', k.id ≠ i) ∨
      (i = q ∧ ∃ C r, N.due q = some (q, C) ∧ L'.lookup q = some r ∧ C r))
    (hk : ∀ k ∈ ks', ∃ b, Right F L N.due N.loose q { k with ready := b } ∧
      (k.strict = true → k.ready = true → b = true ∨ L'.lookup k.id ≠ none ∨ f'.stop = .halted)) :
    Kept Q E (upd F q (some f')) tree L' { N with due := upd N.due q d', kids := upd N.kids q ks', plain := upd N.plain q pl' } := by
  -- What was there still is, with the same parent.
  have there : ∀ {n g}, F n = some g → ∃ g', upd F q (some f') n = some g' ∧ g'.parent = g.parent ∧ g'.final = g.final ∧
      (g.stop ≠ .no ↔ g'.stop ≠ .no) ∧ (g.stop = .halted → g'.stop = .halted) ∧ (g.ended = true → g'.ended = true) := by
    intro n g hg
    by_cases hn : n = q
    · subst hn; rw [hf] at hg; cases hg; exact ⟨f', by simp, hp, hl, hs, hs', he⟩
    · exact ⟨g, by rw [upd_ne hn, hg], rfl, rfl, .rfl, id, id⟩
  have back : ∀ {n g'}, upd F q (some f') n = some g' → ∃ g, F n = some g := by
    intro n g' hg
    by_cases hn : n = q
    · subst hn; exact ⟨f, hf⟩
    · rw [upd_ne hn] at hg; exact ⟨g', hg⟩
  have right : ∀ {n k b}, Right F L N.due N.loose n { k with ready := b } → (n = q → k ∈ ks') →
      (k.strict = true → k.ready = true → b = true ∨ L'.lookup k.id ≠ none ∨ (n = q ∧ f'.stop = .halted)) →
      Right (upd F q (some f')) L' (upd N.due q d') N.loose n k := by
    rintro n k b ⟨c, p, h1, h2, h3, h4, h5, h6, h7, h8⟩ hin hb
    obtain ⟨c', c1, c2, c3, c4, -, -⟩ := there h1
    obtain ⟨p', p1, -, -, p4, p5, p6⟩ := there h2
    -- The slot is as it was, or the fiber has just left its result there.
    have slot : L'.lookup k.id = L.lookup k.id ∨ ∃ r, L'.lookup k.id = some r ∧ k.gives r := by
      rcases hL k.id with h | ⟨-, ⟨k₀, hk₀, hi⟩, hne⟩ | ⟨hi, C, r, hC, hr, hCr⟩
      · exact .inl h
      · obtain ⟨c₀, p₀, q1, q2, q3, -⟩ := h.kids q f hf k₀ hk₀
        rw [hi] at q1
        have := h1.symm.trans q1; cases this
        exact absurd rfl (hne k (hin (h3.symm.trans q3)))
      · refine .inr ⟨r, by rw [hi]; exact hr, ?_⟩
        have := h6 _ (show N.due k.id = some (q, C) by rw [hi]; exact hC)
        simp only [Prod.mk.injEq] at this
        rw [← this.2]; exact hCr
    have some_of : L.lookup k.id ≠ none → L'.lookup k.id ≠ none := fun h => by
      rcases slot with e | ⟨r, e, -⟩ <;> rw [e]
      · exact h
      · exact nofun
    refine ⟨c', p', c1, p1, c2.trans h3, c3.trans h4, fun r hr => ?_, fun x hx => ?_, ?_, fun hstr => ?_⟩
    · rcases slot with e | ⟨r', e, hr'⟩
      · exact h5 r (e ▸ hr)
      · rw [e] at hr; cases hr; exact hr'
    · by_cases hq : k.id = q
      · rw [hq, upd_same] at hx
        rcases hd with rfl | ⟨rfl, -⟩
        · exact h6 x (by rw [show ({ k with ready := b } : Kid ρ).id = q from hq]; exact hx)
        · cases hx
      · rw [upd_ne hq] at hx; exact h6 x hx
    · rcases h7 with h | h | h
      · by_cases hq : k.id = q
        · rcases hd with rfl | ⟨rfl, hn⟩
          · left; rw [hq, upd_same, ← hq]; exact h
          · right; left; rw [hq]; exact hn
        · left; rw [upd_ne hq]; exact h
      · exact .inr (.inl (some_of h))
      · exact .inr (.inr (c4.1 h))
    · obtain ⟨h9, h10, h11⟩ := h8 hstr
      refine ⟨h9, fun hc => ?_, fun hr => ?_⟩
      · exact (h10 (c4.2 hc)).imp p4.1 p6
      · rcases hb hstr hr with hb | hb | ⟨hn, hb⟩
        · exact (h11 hb).imp some_of p5
        · exact .inl hb
        · rw [hn, upd_same] at p1; cases p1; exact .inr hb
  refine ⟨fun n g hg => ?_, fun n g x hg hx => ?_, fun i hi => ?_, fun n g hg => ?_, fun i hi => ?_, fun n g hg k hk' => ?_, fun n p hn => ?_, fun n g hg hgf => ?_, fun n g hg h1 h2 => ?_⟩
  · by_cases hn : n = q
    · subst hn; rw [upd_same] at hg; cases hg; simpa using hfine
    · rw [upd_ne hn] at hg; simp only [upd_ne hn]; exact h.fine n g hg
  · obtain ⟨g₀, hg₀⟩ := back hg
    by_cases hn : n = q
    · subst hn
      simp only [upd_same] at hx
      rcases hd with rfl | ⟨rfl, -⟩
      · exact h.own _ _ x hg₀ hx
      · cases hx
    · simp only [upd_ne hn] at hx; exact h.own _ _ x hg₀ hx
  · have : ∃ g, F i = some g := by
      rcases hL i with e | ⟨e, -⟩ | ⟨rfl, -⟩
      · exact h.fresh i (e ▸ hi)
      · exact absurd e hi
      · exact ⟨f, hf⟩
    obtain ⟨g, hg⟩ := this
    obtain ⟨g', hg', -⟩ := there hg
    exact ⟨g', hg'⟩
  · obtain ⟨g₀, hg₀⟩ := back hg
    by_cases hn : n = q
    · subst hn; simpa only [upd_same] using hpl
    · simp only [upd_ne hn]; exact h.plain n g₀ hg₀
  · obtain ⟨g, hg, hgf⟩ := h.loose i hi
    obtain ⟨g', hg', -, hf', -⟩ := there hg
    exact ⟨g', hg', hf'.trans hgf⟩
  · obtain ⟨g₀, hg₀⟩ := back hg
    by_cases hn : n = q
    · subst hn
      simp only [upd_same] at hk'
      obtain ⟨b, h1, h2⟩ := hk k hk'
      exact right h1 (fun _ => hk') fun a b => (h2 a b).imp_right (·.imp_right fun h => ⟨rfl, h⟩)
    · simp only [upd_ne hn] at hk'
      exact right (b := k.ready) (h.kids n g₀ hg₀ k hk') (fun h => absurd h hn) fun _ h => .inl h
  · obtain ⟨g, hg, hgp⟩ := h.tree n p hn
    obtain ⟨g', hg', hp', -⟩ := there hg
    exact ⟨g', hg', hp'.trans hgp⟩
  · obtain ⟨g₀, hg₀⟩ := back hg
    obtain ⟨g', hg', hp', hf', -⟩ := there hg₀
    rw [hg] at hg'; cases hg'
    exact hp'.trans (h.final n g₀ hg₀ (hf' ▸ hgf))
  · by_cases hn : n = q
    · subst hn; rw [upd_same] at hg; cases hg; simpa only [upd_same] using hend h1 h2
    · rw [upd_ne hn] at hg; simp only [upd_ne hn]; exact h.ended n g hg h1 h2

/-- A fiber `j` starts. -/
theorem Kept.add (h : Kept Q E F tree L N) {j : Nat} {g : Fiber es α} {d : Due ρ} {pl : List Nat} {l : Prop} (hj : F j = none)
    (hfine : Fine Q E d [] pl g.comp) (hfins : g.fins = []) (he : g.ended = false) (hd : ∀ x, d = some x → x.1 = j) (hf : g.final = true → g.parent = j)
    (hl : l → g.final = false) (hpl : ∀ i ∈ pl, N.loose i ∨ (i = j ∧ l)) :
    Kept Q E (upd F j (some g)) ((j, g.parent) :: tree) L
      ⟨upd N.due j d, upd N.kids j [], upd N.plain j pl, fun i => N.loose i ∨ (i = j ∧ l)⟩ := by
  have ne : ∀ {n g'}, F n = some g' → n ≠ j := fun hg hn => by rw [hn, hj] at hg; cases hg
  have keep : ∀ {n g'}, F n = some g' → upd F j (some g) n = some g' := fun hg => by rw [upd_ne (ne hg), hg]
  refine ⟨fun n g' hg => ?_, fun n g' x hg hx => ?_, fun i hi => ?_, fun n g' hg i hi => ?_, fun i hi => ?_, fun n g' hg k hk => ?_, fun n p hn => ?_, fun n g' hg hgf => ?_, fun n g' hg h1 h2 => ?_⟩
  · by_cases hn : n = j
    · subst hn; rw [upd_same] at hg; cases hg; simpa [hfins] using hfine
    · rw [upd_ne hn] at hg; simp only [upd_ne hn]; exact h.fine n g' hg
  · by_cases hn : n = j
    · subst hn; simp only [upd_same] at hx; exact hd x hx
    · rw [upd_ne hn] at hg; simp only [upd_ne hn] at hx; exact h.own n g' x hg hx
  · obtain ⟨g', hg'⟩ := h.fresh i hi; exact ⟨g', keep hg'⟩
  · by_cases hn : n = j
    · subst hn; simp only [upd_same] at hi; exact hpl i hi
    · rw [upd_ne hn] at hg; simp only [upd_ne hn] at hi; exact .inl (h.plain n g' hg i hi)
  · rcases hi with hi | ⟨rfl, hi⟩
    · obtain ⟨g', hg', hgf⟩ := h.loose i hi; exact ⟨g', keep hg', hgf⟩
    · exact ⟨g, by simp, hl hi⟩
  · by_cases hn : n = j
    · subst hn; simp at hk
    · rw [upd_ne hn] at hg; simp only [upd_ne hn] at hk
      obtain ⟨c, p, h1, h2, h3, h4, h5, h6, h7, h8⟩ := h.kids n g' hg k hk
      refine ⟨c, p, keep h1, keep h2, h3, h4, h5, fun x => ?_, ?_, fun hs => ?_⟩
      · simp only [upd_ne (ne h1)]; exact h6 x
      · simp only [upd_ne (ne h1)]; exact h7
      · obtain ⟨h9, h10⟩ := h8 hs
        exact ⟨fun h => h.elim h9 fun h => ne h1 h.1, h10⟩
  · rcases List.mem_cons.1 hn with hn | hn
    · cases hn; exact ⟨g, by simp, rfl⟩
    · obtain ⟨g', hg', hp⟩ := h.tree n p hn; exact ⟨g', keep hg', hp⟩
  · by_cases hn : n = j
    · subst hn; rw [upd_same] at hg; cases hg; exact hf hgf
    · rw [upd_ne hn] at hg; exact h.final n g' hg hgf
  · by_cases hn : n = j
    · subst hn; rw [upd_same] at hg; cases hg; rw [he] at h1; cases h1
    · rw [upd_ne hn] at hg; simp only [upd_ne hn]; exact h.ended n g' hg h1 h2

theorem mark_stop (g : Fiber es α) {x : Stop} (hx : x ≠ .no) (hf : g.final = false) (he : g.ended = false) : (g.mark x).stop ≠ .no := by
  rcases mark_eq g x with h | ⟨-, -, -, h⟩
  · by_cases hh : g.stop = .halted
    · rw [h, hh]; exact nofun
    · have e : g.mark x = { g with stop := x } := by simp [Fiber.mark, hf, he, hh]
      rw [e]; exact hx
  · rw [h]; exact hx

theorem below_final {n p : Nat} (h : ∀ q, (n, q) ∈ tree → q = n) (hb : Below tree p n) : p = n := by
  induction hb with
  | self => rfl
  | child h1 _ ih => have := h _ h1; subst this; exact ih h

/-- Fibers that may be interrupted by name are, and those they started. -/
theorem Kept.mark (h : Kept Q E F tree L N) {ids : List Nat} (hi : ∀ i ∈ ids, N.loose i) (q : Nat) :
    Kept Q E (fun n => (F n).map fun g => if (descendants tree ids).contains n then g.mark (if n = q then .halted else .asked) else g) tree L N := by
  generalize hm : (fun n (g : Fiber es α) => if (descendants tree ids).contains n then g.mark (if n = q then .halted else .asked) else g) = m
  have hF : (fun n => (F n).map fun g => if (descendants tree ids).contains n then g.mark (if n = q then .halted else .asked) else g) =
      fun n => (F n).map (m n) := by subst hm; rfl
  rw [hF]
  have same : ∀ n g, ∃ x, m n g = { g with stop := x } ∧ (g.stop ≠ .no → x ≠ .no) ∧ (g.stop = .halted → x = .halted) := by
    intro n g
    subst hm
    simp only
    split
    · rcases mark_eq g (if n = q then .halted else .asked) with e | ⟨-, -, hh, e⟩ <;> rw [e]
      · exact ⟨g.stop, rfl, id, id⟩
      · exact ⟨_, rfl, fun _ => by split <;> exact nofun, fun h => absurd h hh⟩
    · exact ⟨g.stop, rfl, id, id⟩
  have there : ∀ {n g}, F n = some g → (F n).map (m n) = some (m n g) := fun h => by rw [h]; rfl
  refine ⟨fun n g hg => ?_, fun n g x hg hx => ?_, fun i hi => ?_, fun n g hg => ?_, fun i hi => ?_, fun n g hg k hk => ?_, fun n p hn => ?_, fun n g hg hgf => ?_, fun n g hg h1 h2 => ?_⟩
  all_goals try (obtain ⟨g₀, hg₀, rfl⟩ := Option.map_eq_some_iff.1 hg; obtain ⟨x₀, e, hx₀, -⟩ := same n g₀)
  · rw [e]; exact h.fine n g₀ hg₀
  · exact h.own n g₀ x hg₀ hx
  · obtain ⟨g, hg⟩ := h.fresh i hi; exact ⟨_, there hg⟩
  · exact h.plain n g₀ hg₀
  · obtain ⟨g, hg, hgf⟩ := h.loose i hi
    obtain ⟨x, e, -⟩ := same i g
    exact ⟨_, there hg, by rw [e]; exact hgf⟩
  · obtain ⟨c, p, h1, h2, h3, h4, h5, h6, h7, h8⟩ := h.kids n g₀ hg₀ k hk
    obtain ⟨xc, ec, hc, -⟩ := same k.id c
    obtain ⟨xp, ep, hp, hp'⟩ := same n p
    refine ⟨_, _, there h1, there h2, by rw [ec]; exact h3, by rw [ec]; exact h4, h5, h6, h7.imp_right (·.imp_right fun h => by rw [ec]; exact hc h), fun hs => ?_⟩
    obtain ⟨h9, h10, h11⟩ := h8 hs
    refine ⟨h9, fun hstop => ?_, fun hr => (h11 hr).imp_right fun h => by rw [ep]; exact hp' h⟩
    by_cases hcs : c.stop = .no
    · -- It has just been interrupted, so whoever started it has been too.
      have hhit : k.id ∈ descendants tree ids := by
        subst hm
        simp only at hstop
        split at hstop
        · next hh => simpa using hh
        · exact absurd hcs hstop
      have hpar : ∃ i ∈ ids, Below tree i n := by
        have := descendants_out (tree := tree) (out := fun n => ¬ ∃ i ∈ ids, Below tree i n)
          (fun e he h ⟨i, hi, hb⟩ => h ⟨i, hi, .child he hb⟩) (ids := ids) (fun i hi h => h ⟨i, hi, .self⟩) _ hhit
        obtain ⟨i, hi', hb⟩ := Classical.not_not.1 this
        cases hb with
        | self => exact absurd (hi _ hi') h9
        | child ht hb =>
          obtain ⟨c', hc', hp⟩ := h.tree _ _ ht
          rw [h1] at hc'; cases hc'
          rw [← h3, hp]; exact ⟨i, hi', hb⟩
      obtain ⟨i, hi', hb⟩ := hpar
      have hpf : p.final = false := by
        cases hpf : p.final with
        | false => rfl
        | true =>
          have := below_final (fun q hq => by
            obtain ⟨p', hp', e⟩ := h.tree _ _ hq
            rw [h2] at hp'; cases hp'
            rw [← e]; exact h.final n p h2 hpf) hb
          subst this
          obtain ⟨p', hp', e⟩ := h.loose _ (hi _ hi')
          rw [h2] at hp'; cases hp'
          rw [hpf] at e; cases e
      cases hpe : p.ended with
      | true => right; rw [ep]; exact hpe
      | false =>
        left
        subst hm
        have := descendants_below hi' hb
        simp only [List.contains_iff_mem.2 this, ite_true]
        exact mark_stop p (by split <;> exact nofun) hpf hpe
    · rcases h10 hcs with h | h
      · left; rw [ep]; exact hp h
      · right; rw [ep]; exact h
  · obtain ⟨g, hg, hp⟩ := h.tree n p hn
    obtain ⟨x, e, -⟩ := same n g
    exact ⟨_, there hg, by rw [e]; exact hp⟩
  · rw [e] at hgf ⊢; exact h.final n g₀ hg₀ hgf
  · rw [e] at h1 h2
    refine h.ended n g₀ hg₀ h1 (Classical.not_not.1 fun hc => hx₀ hc h2)

theorem Fine.more {d : Due ρ} {ks : List (Kid ρ)} {pl : List Nat} {x : Pending es α} (h : Fine Q E d ks pl x) :
    ∀ {pl' : List Nat}, (∀ i ∈ pl, i ∈ pl') → Fine Q E d ks pl' x := by
  have cons : ∀ {pl pl' : List Nat}, (∀ i ∈ pl, i ∈ pl') → ∀ j, ∀ i ∈ j :: pl, i ∈ j :: pl' := fun h j i hi => by
    rcases List.mem_cons.1 hi with rfl | hi
    · exact List.mem_cons_self
    · exact List.mem_cons_of_mem _ (h i hi)
  induction h with
  | pure h => exact fun _ => .pure h
  | fail h0 h1 h2 => exact fun _ => .fail h0 h1 h2
  | done h => exact fun _ => .done h
  | plain h1 h2 _ ih => exact fun h => .plain h1 h2 fun y => ih y h
  | fork h1 _ _ ih1 ih2 => exact fun h => .fork h1 (ih1 h) (ih2 h)
  | guard h1 _ _ ih1 ih2 => exact fun h => .guard h1 (ih1 h) (ih2 h)
  | spawn h1 _ _ ih1 ih2 => exact fun h => .spawn h1 (fun i => ih1 i (cons h i)) fun i => ih2 i (cons h i)
  | child C b h1 _ _ ih1 ih2 =>
    refine fun {pl'} h => .child C b h1 (fun i => ih1 i (pl' := if b then pl' else i :: pl') ?_) fun i => ih2 i h
    cases b with
    | true => exact h
    | false => exact cons h i
  | join h1 _ ih => exact fun h => .join h1 fun y => ih y h
  | interrupt h1 h2 _ ih => exact fun h => .interrupt h1 (fun i hi => h i (h2 i hi)) fun y => ih y h
  | other h1 h2 h3 _ ih => exact fun h => .other h1 h2 h3 fun y => ih y h
  | get h1 h2 _ ih => exact fun h => .get h1 h2 fun L hL => ih L hL h
  | put h1 h2 h3 h4 _ ih => exact fun h => .put h1 h2 h3 h4 fun y => ih y h
  | take ids h1 h2 h3 h4 _ ih => exact fun h => .take ids h1 h2 h3 h4 fun y => ih y h

/-! ## One event -/

/-- Where the slots are in the world of the rules `R`, and that they are kept as state that
all fibers share. -/
structure Cell (ρ : Type) [rs : Remove (Slots ρ) es₁ es₂] (R : Rules es₁) where
  at_    : R.World → List (Nat × ρ)
  init   : at_ R.init = []
  other  : ∀ {w i u u₂ h v x w' y}, rs.view u = .miss u₂ h → R.step w i u v x = some (w', y) → at_ w' = at_ w
  get    : ∀ {w i u h v x w' y}, rs.view u = .hit .get h → R.step w i u v x = some (w', y) → at_ w' = at_ w ∧ cast h y = at_ w
  update : ∀ {w i u f h v x w' y}, rs.view u = .hit (.update f) h → R.step w i u v x = some (w', y) → at_ w' = f (at_ w)

theorem Fine.over {d : Due ρ} {ks : List (Kid ρ)} {pl : List Nat} {x : Pending es α} (h : Fine Q E d ks pl x) (hQ : ∀ d a, Q d a → d = none)
    (ho : Async.over x false = true) : d = none := by
  cases h with
  | pure h => exact hQ _ _ h
  | done => rfl
  | plain hv ho' => rename_i o _ _; cases o <;> simp_all [Async.over, plainOp]
  | _ => simp_all [Async.over]

theorem enter_child {W : Type} {s s₁ : State es α W} {q j : Nat} {f' g : Fiber es α} {w : W} 
    (h : State.enter { s with fibers := fun n => if n = q then some f' else s.fibers n, world := w } (some (j, g)) = some s₁) :
    s.fibers j = none ∧
      s₁ = { fibers := fun n => if n = j then some g else if n = q then some f' else s.fibers n, tree := (j, g.parent) :: s.tree, world := w } := by
  simp only [State.enter] at h
  split at h
  · cases h
  · next hj =>
    cases h
    refine ⟨?_, rfl⟩
    split at hj
    · cases hj
    · exact hj

/-- **What one event does to the notes.** -/
theorem step_kept {R : Rules es₁} (c : Cell ρ R) (hQ : ∀ d a, Q d a → d = none) {s s' : State es α R.World} {e : Event es₁}
    (h : step R s e = some s') (hk : Kept Q E s.fibers s.tree (c.at_ s.world) N) :
    ∃ N', Kept Q E s'.fibers s'.tree (c.at_ s'.world) N' := by
  obtain ⟨f, m, s₁, hf, hal, hm, hent, rfl⟩ := step_cases h
  generalize hq : e.who = q at *
  obtain ⟨hfc, hff⟩ := hk.fine q f hf
  have tick : f.stop ≠ .no ↔ f.tick.stop ≠ .no := by rw [tick_stop]; split <;> simp_all
  have tick' : f.stop = .halted → f.tick.stop = .halted := fun h => by rw [tick_stop, h]; rfl
  have old : ∀ k ∈ N.kids q, ∃ b, Right s.fibers (c.at_ s.world) N.due N.loose q { k with ready := b } ∧
      (k.strict = true → k.ready = true → b = true ∨ (c.at_ s.world).lookup k.id ≠ none ∨ f.tick.stop = .halted) := fun k hk' =>
    ⟨k.ready, hk.kids q f hf k hk', fun _ h => .inl h⟩
  -- The fiber goes on, and nothing else changes.
  have go : ∀ {f' : Fiber es α} {w : R.World}, f'.parent = f.parent → f'.final = f.final → (f.stop ≠ .no ↔ f'.stop ≠ .no) →
      (f.stop = .halted → f'.stop = .halted) → (f.ended = true → f'.ended = true) → (f'.ended = true → f'.stop = .no → N.due q = none) →
      Fine Q E (N.due q) (N.kids q) (N.plain q) f'.comp → (∀ z ∈ f'.fins, Fine Q E none [] (N.plain q) z) → c.at_ w = c.at_ s.world →
      Kept Q E (upd s.fibers q (some f')) s.tree (c.at_ w) { N with due := upd N.due q (N.due q), kids := upd N.kids q (N.kids q), plain := upd N.plain q (N.plain q) } :=
    fun h1 h2 h3 h4 h5 h6 h7 h8 h9 => by
      rw [h9]
      exact hk.turn hf h1 h2 h3 h4 h5 ⟨h7, h8⟩ (hk.plain q f hf) h6 (.inl rfl) (fun _ => .inl rfl)
        fun k hk' => ⟨k.ready, hk.kids q f hf k hk', fun _ h => .inl h⟩
  -- A fiber starts.
  have birth : ∀ {j : Nat} {g f' : Fiber es α} {w : R.World} {d d' : Due ρ} {ks' : List (Kid ρ)} {pl pl' : List Nat} {l : Prop},
      s₁ = { fibers := fun n => if n = j then some g else if n = q then some f' else s.fibers n, tree := (j, g.parent) :: s.tree, world := w } →
      s.fibers j = none → c.at_ w = c.at_ s.world → f'.parent = f.parent → f'.final = f.final → (f.stop ≠ .no ↔ f'.stop ≠ .no) →
      (f.stop = .halted → f'.stop = .halted) → (f.ended = true → f'.ended = true) → (f'.ended = true → f'.stop = .no → d' = none) →
      d' = N.due q →
      Fine Q E d [] pl g.comp → g.fins = [] → g.ended = false → (∀ x, d = some x → x.1 = j) → (g.final = true → g.parent = j) →
      (l → g.final = false) → (∀ i ∈ pl, N.loose i ∨ (i = j ∧ l)) →
      Fine Q E d' ks' pl' f'.comp → (∀ z ∈ f'.fins, Fine Q E none [] pl' z) → (∀ i ∈ pl', N.loose i ∨ (i = j ∧ l)) →
      (ks' = N.kids q ∨ ∃ C b, ks' = ⟨j, C, b, false⟩ :: N.kids q ∧ d = some (j, C) ∧ g.parent = q ∧ g.final = false ∧
        (g.stop ≠ .no → f.stop ≠ .no) ∧ (b = true → ¬ l)) →
      ∃ N', Kept Q E s₁.fibers s₁.tree (c.at_ s₁.world) N' := by
    intro j g f' w d d' ks' pl pl' l e hj hw h1 h2 h3 h4 h5 h6 hd' g1 g2 g3 g4 g5 g6 g7 f1 f2 f3 hks
    subst e
    have hjq : j ≠ q := fun h => by rw [h, hf] at hj; cases hj
    have hF : (fun n => if n = j then some g else if n = q then some f' else s.fibers n) = upd (upd s.fibers j (some g)) q (some f') := by
      funext n
      by_cases hn : n = j
      · subst hn; simp [upd, hjq]
      · simp [upd, hn]
    have hadd := hk.add hj g1 g2 g3 g4 g5 g6 g7
    have hf₁ : upd s.fibers j (some g) q = some f := by rw [upd_ne hjq.symm, hf]
    simp only [hF, hw]
    refine ⟨_, hadd.turn (d' := d') hf₁ h1 h2 h3 h4 h5 ⟨f1, f2⟩ f3 h6 (.inl (by rw [hd']; exact (upd_ne hjq.symm).symm)) (fun _ => .inl rfl) ?_⟩
    have olds : ∀ k ∈ N.kids q, Right (upd s.fibers j (some g)) (c.at_ s.world) (upd N.due j d) (fun i => N.loose i ∨ (i = j ∧ l)) q k := by
      intro k hk'
      exact hadd.kids q f hf₁ k (by simpa only [upd_ne hjq.symm] using hk')
    rcases hks with rfl | ⟨C, b, rfl, rfl, g8, g9, g10, g11⟩
    · exact fun k hk' => ⟨k.ready, olds k hk', fun _ h => .inl h⟩
    · intro k hk'
      rcases List.mem_cons.1 hk' with rfl | hk'
      · have hno : (c.at_ s.world).lookup j = none := by
          cases hl : (c.at_ s.world).lookup j with
          | none => rfl
          | some r => obtain ⟨g, hg⟩ := hk.fresh j (by rw [hl]; exact nofun); rw [hj] at hg; cases hg
        refine ⟨false, ⟨g, f, upd_same .., hf₁, g8, g9, fun r hr => ?_, fun x hx => ?_, .inl ?_, fun hb => ⟨?_, fun h => .inl (g10 h), nofun⟩⟩, nofun⟩
        · rw [hno] at hr; cases hr
        · simp only [upd_same] at hx; cases hx; rfl
        · simp only [upd_same]; exact nofun
        · rintro (h | ⟨-, h⟩)
          · obtain ⟨g, hg, -⟩ := hk.loose j h; rw [hj] at hg; cases hg
          · exact g11 hb h
      · exact ⟨k.ready, olds k hk', fun _ h => .inl h⟩
  have quiet : ∀ {f' : Fiber es α} {w : R.World}, s₁ = { s with fibers := fun n => if n = q then some f' else s.fibers n, world := w } →
      f'.parent = f.parent → f'.final = f.final → (f.stop ≠ .no ↔ f'.stop ≠ .no) →
      (f.stop = .halted → f'.stop = .halted) → (f.ended = true → f'.ended = true) → (f'.ended = true → f'.stop = .no → N.due q = none) →
      Fine Q E (N.due q) (N.kids q) (N.plain q) f'.comp → (∀ z ∈ f'.fins, Fine Q E none [] (N.plain q) z) → c.at_ w = c.at_ s.world →
      ∃ N', Kept Q E s₁.fibers s₁.tree (c.at_ s₁.world) N' := by
    intro f' w e h1 h2 h3 h4 h5 h6 h7 h8 h9
    subst e
    exact ⟨_, go h1 h2 h3 h4 h5 h6 h7 h8 h9⟩
  have turn := fun {f' : Fiber es α} {L' d' ks' pl'} => hk.turn (f' := f') (L' := L') (d' := d') (ks' := ks') (pl' := pl') hf
  have hkids := hk.kids q f hf
  have hplain := hk.plain q f hf
  have hown := fun x => hk.own q f x hf
  obtain ⟨d₀, hd₀⟩ : ∃ d, N.due q = d := ⟨_, rfl⟩
  obtain ⟨ks₀, hks₀⟩ : ∃ ks, N.kids q = ks := ⟨_, rfl⟩
  obtain ⟨pl₀, hpl₀⟩ : ∃ pl, N.plain q = pl := ⟨_, rfl⟩
  simp only [hd₀, hks₀, hpl₀] at hfc hff birth quiet turn hkids hplain hown
  unfold Fiber.move at hm
  split at hm
  · next i o x =>
    obtain rfl : q = i := hq.symm
    split at hm
    · cases hm
    · next u k hc =>
      split at hm
      · cases hm
      · next o' h hv =>
        split at hm
        · next hmay =>
          obtain ⟨rfl, hmay⟩ := hmay
          have hlive : f.ended = false := by
            simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true'] at hmay; exact hmay.1.2
          have alive : ∀ {P : Prop}, f.tick.ended = true → P := fun h => by rw [show f.tick.ended = f.ended from rfl, hlive] at h; cases h
          rw [hc] at hfc
          -- An operation that has nothing to do with the slots.
          have easy : plainOp o → ∀ y, Fine Q E d₀ ks₀ pl₀ (k (cast h.symm y)) := by
            intro hp y
            cases hfc with
            | plain hv' _ hk => exact hk _
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | fork hv' | guard hv' | spawn hv' | child _ _ hv' | join hv' | interrupt hv' => rw [hv] at hv'; cases hv'; cases hp
          cases o with
          | done => cases hm
          | yield | awaitAll | sleep =>
            cases hm; cases hent
            exact quiet rfl rfl rfl tick tick' id alive (easy trivial _) hff rfl
          | now =>
            simp only [Fiber.act] at hm
            split at hm <;> cases hm
            cases hent
            exact quiet rfl rfl rfl tick tick' id alive (easy trivial _) hff rfl
          | release =>
            simp only [Fiber.act] at hm
            cases hfs : f.fins with
            | nil => simp only [hfs] at hm; cases hm
            | cons z zs =>
              simp only [hfs] at hm; cases hm
              rw [hfs] at hff
              obtain ⟨hj, e⟩ := enter_child hent
              exact birth (l := False) (d := none) (pl := pl₀) e hj rfl rfl rfl tick tick' id alive rfl
                (hff z List.mem_cons_self) rfl rfl nofun (fun _ => rfl) nofun (fun i hi => .inl (hplain i hi))
                (easy trivial _) (fun z hz => hff z (List.mem_cons_of_mem _ hz)) (fun i hi => .inl (hplain i hi)) (.inl rfl)
          | fork =>
            cases hm
            obtain ⟨hj, e⟩ := enter_child hent
            cases hfc with
            | fork hv' h1 h2 =>
              rw [hv] at hv'; cases hv'
              exact birth (l := False) (d := none) (pl := pl₀) e hj rfl rfl rfl tick tick' id alive rfl
                h2 rfl rfl nofun nofun nofun (fun i hi => .inl (hplain i hi))
                h1 hff (fun i hi => .inl (hplain i hi)) (.inl rfl)
            | plain hv' hp => rw [hv] at hv'; cases hv'; cases hp
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | guard hv' | spawn hv' | child _ _ hv' | join hv' | interrupt hv' => rw [hv] at hv'; cases hv'
          | guard =>
            cases hm; cases hent
            cases hfc with
            | guard hv' h1 h2 =>
              rw [hv] at hv'; cases hv'
              refine quiet rfl rfl rfl .rfl id id alive h1 (fun z hz => ?_) rfl
              rcases List.mem_cons.1 hz with rfl | hz
              · exact h2
              · exact hff z hz
            | plain hv' hp => rw [hv] at hv'; cases hv'; cases hp
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | fork hv' | spawn hv' | child _ _ hv' | join hv' | interrupt hv' => rw [hv] at hv'; cases hv'
          | spawn =>
            cases hm
            obtain ⟨hj, e⟩ := enter_child hent
            cases hfc with
            | spawn hv' h1 h2 =>
              rw [hv] at hv'; cases hv'
              have hpl : ∀ i ∈ x :: pl₀, N.loose i ∨ (i = x ∧ True) := fun i hi =>
                (List.mem_cons.1 hi).symm.imp (hplain i) fun h => ⟨h, trivial⟩
              exact birth (l := True) (d := none) (pl := x :: pl₀) e hj rfl rfl rfl tick tick' id alive rfl
                (h2 x) rfl rfl nofun nofun (fun _ => rfl) hpl (h1 x) (fun z hz => (hff z hz).more fun i hi => List.mem_cons_of_mem _ hi) hpl (.inl rfl)
            | child C b hv' h1 h2 =>
              rw [hv] at hv'; cases hv'
              refine birth (l := b = false) (d := some (x, C)) (pl := pl₀) e hj rfl rfl rfl tick tick' id alive rfl
                (h2 x) rfl rfl (fun _ h => by cases h; rfl) nofun (fun _ => rfl) (fun i hi => .inl (hplain i hi)) (h1 x) (fun z hz => (hff z hz).more fun i hi => by cases b <;> simp [hi]) (fun i hi => ?_)
                (.inr ⟨C, b, rfl, rfl, rfl, rfl, tick.2, fun h => by simp [h]⟩)
              cases b with
              | true => exact .inl (hplain i hi)
              | false => exact (List.mem_cons.1 hi).symm.imp (hplain i) fun h => ⟨h, rfl⟩
            | plain hv' hp => rw [hv] at hv'; cases hv'; cases hp
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | fork hv' | guard hv' | join hv' | interrupt hv' => rw [hv] at hv'; cases hv'
          | interrupt ids =>
            cases hm; cases hent
            cases hfc with
            | interrupt hv' h1 h2 =>
              rw [hv] at hv'; cases hv'
              have hu : Unit = Union.Ret es u := Eq.symm (by assumption)
              exact ⟨_, (turn (f' := { f.tick with comp := k (cast hu ()) }) (d' := d₀) (ks' := ks₀) rfl rfl tick tick' id ⟨h2 _, hff⟩ hplain alive (.inl rfl) (fun _ => .inl rfl)
                fun k hk' => ⟨k.ready, hkids k hk', fun _ h => .inl h⟩).mark (ids := ids) (fun i hi => hplain i (h1 i hi)) q⟩
            | plain hv' hp => rw [hv] at hv'; cases hv'; cases hp
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | fork hv' | guard hv' | spawn hv' | child _ _ hv' | join hv' => rw [hv] at hv'; cases hv'
          | join ids =>
            cases hm; cases hent
            cases hfc with
            | join hv' h1 =>
              rw [hv] at hv'; cases hv'
              refine ⟨_, turn (d' := d₀) rfl rfl tick tick' id ⟨h1 _, hff⟩ (hplain) alive (.inl rfl) (fun _ => .inl rfl) ?_⟩
              intro k' hk'
              obtain ⟨k₀, hk₀, rfl⟩ := List.mem_map.1 hk'
              have hr := hkids k₀ hk₀
              refine ⟨k₀.ready, hr, fun hs hr' => ?_⟩
              simp only [Kid.joined, Bool.or_eq_true, List.contains_iff_mem] at hr'
              refine hr'.imp_right fun hi => ?_
              obtain ⟨c₀, p, h2, h3, h4, h5, h6, h7, h8, h9⟩ := hr
              rw [hf] at h3; cases h3
              have hgone : c₀.ended = true := by
                have := List.all_eq_true.1 hal _ hi
                simpa [State.gone, h2] using this
              by_cases hst : c₀.stop = .no
              · have := hk.ended _ _ h2 hgone hst
                exact .inl ((h8.resolve_left (absurd this)).resolve_right (absurd hst))
              · right
                have := ((h9 hs).2.1 hst).resolve_right (by rw [hlive]; exact nofun)
                show f.tick.stop = .halted
                rw [tick_stop, ite_eq_right this]
            | plain hv' hp => rw [hv] at hv'; cases hv'; cases hp
            | fail hv' | other hv' | get hv' | put hv' | take _ hv' => rw [hv] at hv'; cases hv'
            | done hv' | fork hv' | guard hv' | spawn hv' | child _ _ hv' | interrupt hv' => rw [hv] at hv'; cases hv'
        · cases hm
  · next i v x =>
    obtain rfl : q = i := hq.symm
    split at hm
    · cases hm
    · next u k hc =>
      split at hm
      · cases hm
      · next u₁ h₁ hv =>
        split at hm
        · next hmay =>
          simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true', Bool.or_eq_true, beq_iff_eq, reduceCtorEq, false_or, bne_iff_ne] at hmay
          obtain ⟨⟨-, hlive⟩, hstop⟩ := hmay
          have alive : ∀ {P : Prop}, f.tick.ended = true → P := fun h => by rw [show f.tick.ended = f.ended from rfl, hlive] at h; cases h
          simp only [Option.map_eq_some_iff] at hm
          obtain ⟨⟨w', y⟩, hR, rfl⟩ := hm
          cases hent
          rw [hc] at hfc
          cases hfc with
          | plain hv' | done hv' | fork hv' | guard hv' | spawn hv' | child _ _ hv' | join hv' | interrupt hv' => rw [hv] at hv'; cases hv'
          | fail hv' hf' => rw [hv] at hv'; cases hv'; exact (show Empty from cast (by assumption) (cast h₁.symm y)).elim
          | other hv' hu _ h1 =>
            rw [hv] at hv'; cases hv'
            exact quiet rfl rfl rfl tick tick' id alive (h1 _) hff (c.other hu hR)
          | get hv' hu h1 =>
            rw [hv] at hv'; cases hv'
            rename_i h₂
            obtain ⟨h2, h3⟩ := c.get hu hR
            refine quiet rfl rfl rfl tick tick' id alive ?_ hff h2
            have := h1 (c.at_ s.world) fun k' hk' => ?_
            · rw [← h3] at this; simpa using this
            · obtain ⟨c₀, p, h2, h3, h4, h5, h6, h7, h8, h9⟩ := hkids k' hk'
              rw [hf] at h3; cases h3
              exact ⟨h6, fun h h' => ((h9 h).2.2 h').resolve_right hstop⟩
          | put hv' hu hfn hC h1 =>
            rw [hv] at hv'; cases hv'
            rename_i f₀ i' C r _ _
            have := hown _ rfl
            simp only at this
            subst this
            have hL := c.update hu hR
            have hl : (c.at_ w').lookup i' = some r := by rw [hL, hfn]; simp
            refine ⟨_, turn (d' := none) (ks' := ks₀) rfl rfl tick tick' id ⟨h1 _, hff⟩ hplain alive (.inr ⟨rfl, ?_⟩) (fun i => ?_) fun k hk' => ⟨k.ready, hkids k hk', fun _ h => .inl h⟩⟩
            · exact fun h => nomatch hl.symm.trans h
            · by_cases hi : i = i'
              · exact .inr (.inr ⟨hi, C, r, rfl, hl, hC⟩)
              · have : (c.at_ w').lookup i = (c.at_ s.world).lookup i := by rw [hL, hfn, List.lookup_cons, beq_eq_false_iff_ne.2 hi]
                exact .inl this
          | take ids hv' hu hfn hids h1 =>
            rw [hv] at hv'; cases hv'
            have hL := c.update hu hR
            refine ⟨_, turn (d' := d₀) rfl rfl tick tick' id ⟨h1 _, hff⟩ hplain alive (.inl rfl) (fun i => ?_) fun k hk' => ⟨k.ready, hkids k (List.mem_filter.1 hk').1, fun _ h => .inl h⟩⟩
            have hlk : (c.at_ w').lookup i = if i ∈ ids then none else (c.at_ s.world).lookup i := by rw [hL, hfn]
            by_cases hi : i ∈ ids
            · refine .inr (.inl ⟨hlk.trans (ite_eq_left hi), hids i hi, fun k hk' he => ?_⟩)
              have := (List.mem_filter.1 hk').2
              simp [he, hi] at this
            · exact .inl (hlk.trans (ite_eq_right hi))
        · cases hm
  · next i j =>
    obtain rfl : q = i := hq.symm
    split at hm
    · next hlo =>
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hlo
      cases hfs : f.fins with
      | nil => simp only [hfs] at hm; cases hm
      | cons z zs =>
        simp only [hfs] at hm; cases hm
        rw [hfs] at hff
        obtain ⟨hj, e⟩ := enter_child hent
        exact birth (l := False) (d := none) (pl := pl₀) e hj rfl rfl rfl .rfl id id (fun h => by rw [show f.ended = true from h] at hlo; cases hlo.1) rfl
          (hff z List.mem_cons_self) rfl rfl nofun (fun _ => rfl) nofun (fun i hi => .inl (hplain i hi))
          hfc (fun z hz => hff z (List.mem_cons_of_mem _ hz)) (fun i hi => .inl (hplain i hi)) (.inl rfl)
    · cases hm
  · next i =>
    obtain rfl : q = i := hq.symm
    split at hm
    · next hlo =>
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hlo
      cases hm; cases hent
      refine quiet rfl rfl rfl .rfl id (fun _ => rfl) (fun _ hs => ?_) hfc hff rfl
      have hs : f.stop = .no := hs
      have ho := hlo.1.2
      simp only [Fiber.over, hs, bne_self_eq_false] at ho
      exact hfc.over hQ ho
    · cases hm

/-! ## A whole run -/

theorem run_kept {R : Rules es₁} (c : Cell ρ R) (hQ : ∀ d a, Q d a → d = none) (tr : List (Event es₁)) :
    ∀ {s s' : State es α R.World} {N : Notes ρ}, run R s tr = some s' → Kept Q E s.fibers s.tree (c.at_ s.world) N →
      ∃ N', Kept Q E s'.fibers s'.tree (c.at_ s'.world) N' := by
  induction tr with
  | nil => intro s s' N h hk; cases h; exact ⟨N, hk⟩
  | cons e tr ih =>
    intro s s' N h hk
    obtain ⟨s₁, h1, h2⟩ := run_cons h
    obtain ⟨_, hk₁⟩ := step_kept c hQ h1 hk
    exact ih h2 hk₁

theorem start_kept {R : Rules es₁} (c : Cell ρ R) {x : Pending es α} (hx : Fine Q E none [] [] x) :
    Kept Q E (start R x).fibers (start R x).tree (c.at_ (start R x).world) ⟨fun _ => none, fun _ => [], fun _ => [], fun _ => False⟩ := by
  have key : ∀ {n g}, (start R x).fibers n = some g → n = 0 ∧ g = { parent := 0, under := 0, comp := x } := by
    intro n g h
    simp only [start] at h
    split at h
    · next hn => cases h; exact ⟨hn, rfl⟩
    · cases h
  refine ⟨fun n g h => ?_, nofun, fun i h => ?_, nofun, nofun, nofun, fun n p h => ?_, fun n g h hf => ?_, fun _ _ _ _ _ => rfl⟩
  · obtain ⟨-, rfl⟩ := key h; exact ⟨hx, nofun⟩
  · rw [show c.at_ (start R x).world = [] from c.init] at h; exact absurd rfl h
  · cases List.mem_singleton.1 h; exact ⟨_, rfl, rfl⟩
  · obtain ⟨-, rfl⟩ := key h; cases hf

/-! ## Rules for programs -/

theorem Fine.bind {Q' : Due ρ → β → Prop} {E' : Due ρ → ε → Prop} {d : Due ρ} {ks : List (Kid ρ)} {pl : List Nat} {x : Pending es α}
    {f : α → Pending es β} (hx : Fine Q E d ks pl x) (hf : ∀ d a pl, Q d a → Fine Q' E' d [] pl (f a)) (hE : ∀ d e, E d e → E' d e) :
    Fine Q' E' d ks pl (x.bind f) := by
  induction hx with
  | pure h => exact hf _ _ _ h
  | fail h0 h1 h2 => exact .fail h0 h1 (hE _ _ h2)
  | done h => exact .done h
  | plain h1 h2 _ ih => exact .plain h1 h2 ih
  | fork h1 _ _ ih1 ih2 => exact .fork h1 ih1 ih2
  | guard h1 _ _ ih1 ih2 => exact .guard h1 ih1 ih2
  | spawn h1 _ _ ih1 ih2 => exact .spawn h1 ih1 ih2
  | child C b h1 _ _ ih1 ih2 => exact .child C b h1 ih1 ih2
  | join h1 _ ih => exact .join h1 ih
  | interrupt h1 h2 _ ih => exact .interrupt h1 h2 ih
  | other h1 h2 h3 _ ih => exact .other h1 h2 h3 ih
  | get h1 h2 _ ih => exact .get h1 h2 ih
  | put h1 h2 h3 h4 _ ih => exact .put h1 h2 h3 h4 ih
  | take ids h1 h2 h3 h4 _ ih => exact .take ids h1 h2 h3 h4 ih

/-- Catching the failures: they become results. -/
theorem Fine.catch [he : Embeds (Abort ε) es] [hs : Spares (Abort ε) es (es₁ := es₁)] {Q' : Due ρ → Except ε α → Prop} {E' : Due ρ → ε → Prop}
    {d : Due ρ} {ks : List (Kid ρ)} {pl : List Nat} {x : Pending es α} (hx : Fine Q E d ks pl x) (h1 : ∀ d a, Q d a → Q' d (.ok a))
    (h2 : ∀ d e, E d e → Q' d (.error e)) : Fine Q' E' d ks pl (Pending.weaken (r := re) (Abort.run ε x)) := by
  -- An operation that gets an answer is no failure.
  have step : ∀ {u : Union es} {k : Union.Ret es u → Pending es α}, Nonempty (Union.Ret es u) →
      Pending.weaken (r := re) (Abort.run ε (.suspend u k)) = .suspend u fun y => Pending.weaken (r := re) (Abort.run ε (k y)) := by
    intro u k ⟨y⟩
    rcases catch_suspend (r := re) (ε := ε) u k with ⟨h, -⟩ | h
    · exact (show Empty from cast h y).elim
    · exact h
  induction hx with
  | pure h => exact .pure (h1 _ _ h)
  | fail h0 h h3 =>
    rename_i u k _ _ _ _
    have : ∀ e h, re.view u = .hit (.fail e) h → Pending.weaken (r := re) (Abort.run ε (.suspend u k)) = .pure (.error e) := by
      intro e h hv; simp only [Abort.run, Pending.handle, hv]; rfl
    rw [this _ _ h]; exact .pure (h2 _ _ h3)
  | done h => rw [catch_async (es₁ := es₁) h]; exact .done h
  | plain h1 h2 _ ih => rw [catch_async (es₁ := es₁) h1]; exact .plain h1 h2 ih
  | fork h1 _ _ ih1 ih2 => rw [catch_async (es₁ := es₁) h1]; exact .fork h1 ih1 ih2
  | guard h1 _ _ ih1 ih2 => rw [catch_async (es₁ := es₁) h1]; exact .guard h1 ih1 ih2
  | spawn h1 _ _ ih1 ih2 => rw [catch_async (es₁ := es₁) h1]; exact .spawn h1 ih1 ih2
  | child C b h1 _ _ ih1 ih2 => rw [catch_async (es₁ := es₁) h1]; exact .child C b h1 ih1 ih2
  | join h1 _ ih => rw [catch_async (es₁ := es₁) h1]; exact .join h1 ih
  | interrupt h1 h2 _ ih => rw [catch_async (es₁ := es₁) h1]; exact .interrupt h1 h2 ih
  | @other _ _ _ u k _ _ _ _ h1 h2 h3 _ ih =>
    cases hv : re.view u with
    | hit o h => exact absurd hv (h3 o h)
    | miss u' h =>
      have : Pending.weaken (r := re) (Abort.run ε (.suspend u k)) = .suspend u fun y => Pending.weaken (r := re) (Abort.run ε (k y)) := by
        simp only [Abort.run, Pending.handle, hv, Pending.weaken]
        have e := he.embed_view u u' h hv
        subst e
        simp only [cast_cast, cast_eq]
      rw [this]; exact .other h1 h2 h3 ih
  | @get _ _ _ _ _ _ h h' h1 h2 _ ih => rw [step ⟨cast (h.trans h').symm []⟩]; exact .get h1 h2 ih
  | @put _ _ _ _ _ h _ h' _ _ _ h1 h2 h3 h4 _ ih => rw [step ⟨cast (h.trans h').symm ()⟩]; exact .put h1 h2 h3 h4 ih
  | @take _ _ _ _ _ _ h _ h' ids h1 h2 h3 h4 _ ih => rw [step ⟨cast (h.trans h').symm ()⟩]; exact .take ids h1 h2 h3 h4 ih
end

/-- A row in which the operations on the slots are the ones that are shared outside the
scheduler. -/
class Shares (ρ : Type) (es : List Sig) {es₁ es₂ : List Sig} [ra : Remove Async es es₁] [rs : Remove (Slots ρ) es₁ es₂]
    [ms : Member (Slots ρ) es] : Prop where
  sees : ∀ o, ∃ u₁ h₁ h₂, ra.view (ms.inj o) = .miss u₁ h₁ ∧ rs.view u₁ = .hit o h₂

instance {es₁ es₂ : List Sig} [rs : Remove (Slots ρ) es₁ es₂] : Shares ρ (Async :: es₁) where
  sees o := ⟨rs.inj o, rfl, rs.inj_ret o, rfl, rs.view_inj o⟩

section
variable [ra : Remove Async es es₁] [rs : Remove (Slots (Except ε τ)) es₁ es₂] [re : Remove (Abort ε) es es₃]
  [ms : Member (Slots (Except ε τ)) es] [sh : Shares (Except ε τ) es] [hb : Beside (Abort ε) es (es₁ := es₁)]
  [he : Embeds (Abort ε) es] [hsp : Spares (Abort ε) es (es₁ := es₁)]
  {Q : Due (Except ε τ) → β → Prop} {E : Due (Except ε τ) → ε → Prop} {d : Due (Except ε τ)} {ks : List (Kid (Except ε τ))} {pl : List Nat}

/-- **`EndsIn P E x`**: the program `x` ends in a value of which `P` holds, or in an `ε`
failure of which `E` holds. It uses the slots only through `collectAll` and `timeout`, and
interrupts no fiber but through `timeout`. -/
def EndsIn (τ : Type) [ra : Remove Async es es₁] [rs : Remove (Slots (Except ε τ)) es₁ es₂] [re : Remove (Abort ε) es es₃]
    (P : β → Prop) (E : ε → Prop) (x : Pending es β) : Prop :=
  ∀ (d : Due (Except ε τ)) (pl : List Nat), Fine (fun d' a => d' = d ∧ P a) (fun d' e => d' = d ∧ E e) d [] pl x

omit ms sh hb he hsp in
theorem Fine.async {o : AsyncOp} {f : Async.Ret o → Pending es β} (h : plainOp o) (hf : ∀ y, Fine Q E d ks pl (f y)) :
    Fine Q E d ks pl ((send Async o).bind f) :=
  .plain (ra.view_inj o) h fun _ => hf _

omit ms sh hb he hsp in
theorem Fine.finish : Fine Q E none ks pl (Async.done : Pending es β) := .done (ra.view_inj .done)

omit ms sh hb he hsp in
/-- A fiber that leaves what satisfies `C` in its slot. -/
theorem Fine.forkSlot (C : Except ε τ → Prop) (b : Bool) {x : Nat → Pending es Unit} {f : Nat → Pending es β}
    (hx : ∀ i, Fine (ε := ε) (fun d _ => d = none) (fun _ _ => False) (some (i, C)) [] pl (x i))
    (hf : ∀ i, Fine Q E d (⟨i, C, b, false⟩ :: ks) (if b then pl else i :: pl) (f i)) : Fine Q E d ks pl ((Async.forkWith x).bind f) := by
  refine .child C b (ra.view_inj .spawn) (fun i => ?_) fun i => ?_
  · simpa only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false] using hf i
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true, Pending.bind_assoc]
    exact (hx i).bind (fun d _ _ h => by subst h; exact .done (ra.view_inj .done)) nofun

/-- What a child of `collectAll` or `timeout` runs. -/
def worker (ε : Type) {τ : Type} [Remove (Abort ε) es es₃] [Member (Slots (Except ε τ)) es] (x : Pending es τ) (me : Nat) : Pending es Unit :=
  (Abort.tryCatch (ε := ε) (x.bind fun v => .pure (Except.ok v)) (fun e => .pure (Except.error e))).bind fun r =>
    Var.update (σ := List (Nat × Except ε τ)) ((me, r) :: ·)

/-- What the result of `x` can be. -/
def result (P : τ → Prop) (E : ε → Prop) : Except ε τ → Prop
  | .ok v => P v
  | .error e => E e

omit hb in
theorem worker_fine {P : τ → Prop} {E : ε → Prop} {x : Pending es τ} (hx : EndsIn τ P E x) (i : Nat) :
    Fine (ε := ε) (fun d _ => d = none) (fun _ _ => False) (some (i, result P E)) [] pl (worker ε x i) := by
  have h1 : Fine (ε := ε) (fun d r => d = some (i, result P E) ∧ result P E r) (fun _ _ => False) (some (i, result P E)) [] pl
      (Abort.tryCatch (ε := ε) (x.bind fun v => .pure (Except.ok (ε := ε) v)) (fun e => .pure (Except.error e))) := by
    refine Fine.bind (ε := ε) (Q := fun d (r : Except ε (Except ε τ)) => d = some (i, result P E) ∧ match r with | .ok r => result P E r | .error e => E e)
      (E := fun _ _ => False) (Fine.catch (ε := ε) (Q := fun d r => d = some (i, result P E) ∧ result P E r) (E := fun d e => d = some (i, result P E) ∧ E e)
        ((hx _ pl).bind (fun d a pl h => .pure h) fun _ _ h => h) (fun _ _ h => h) fun _ _ h => h) ?_ nofun
    rintro d (e | r) pl ⟨h1, h2⟩
    · exact .pure ⟨h1, h2⟩
    · exact .pure ⟨h1, h2⟩
  refine h1.bind ?_ nofun
  rintro d r pl ⟨rfl, hr⟩
  obtain ⟨u₁, h₁, h₂, h3, h4⟩ := sh.sees (.update ((i, r) :: ·))
  exact .put h3 h4 rfl hr fun _ => .pure rfl

omit ms sh hb he hsp in
/-- All of them start. -/
theorem fork_all {w : Pending es τ → Nat → Pending es Unit} : ∀ {xs : List (Pending es τ)} {C : Nat → Except ε τ → Prop}
    {ks : List (Kid (Except ε τ))} {f : List Nat → Pending es β},
    (∀ n (h : n < xs.length) i, Fine (ε := ε) (fun d _ => d = none) (fun _ _ => False) (some (i, C n)) [] pl (w xs[n] i)) →
    (∀ (ids : List Nat) ks', ids.length = xs.length → (∀ n (h : n < ids.length), ⟨ids[n], C n, true, false⟩ ∈ ks') →
      (∀ k ∈ ks', k.id ∈ ids ∨ k ∈ ks) → (∀ k ∈ ks, k ∈ ks') → Fine Q E d ks' pl (f ids)) →
    Fine Q E d ks pl ((xs.mapM fun x => Async.forkWith (w x)).bind f)
  | [], _, _, _, _, hf => hf [] _ rfl nofun (fun _ h => .inr h) fun _ h => h
  | x :: xs, C, ks, f, hx, hf => by
    rw [List.mapM_cons]
    show Fine Q E d ks pl (Pending.bind (Pending.bind _ fun i => Pending.bind _ fun ids => Pending.pure (i :: ids)) f)
    simp only [Pending.bind_assoc, Pending.pure_bind]
    refine Fine.forkSlot (C 0) true (hx 0 (Nat.zero_lt_succ _)) fun i => ?_
    refine fork_all (C := fun n => C (n + 1)) (fun n h => hx (n + 1) (Nat.succ_lt_succ h)) fun ids ks' h1 h2 h3 h4 => ?_
    refine hf _ ks' (by simp [h1]) (fun n h => ?_) (fun k hk => ?_) fun k hk => h4 k (List.mem_cons_of_mem _ hk)
    · cases n with
      | zero => exact h4 _ List.mem_cons_self
      | succ n => exact h2 n (Nat.lt_of_succ_lt_succ h)
    · rcases h3 k hk with h | h
      · exact .inl (List.mem_cons_of_mem _ h)
      · rcases List.mem_cons.1 h with rfl | h
        · exact .inl List.mem_cons_self
        · exact .inr h

theorem slots_filter {γ : Type} {p : Nat → Bool} (L : List (Nat × γ)) (i : Nat) :
    (L.filter fun x => p x.1).lookup i = if p i = true then L.lookup i else none := by
  induction L with
  | nil => simp
  | cons x L ih =>
    obtain ⟨j, r⟩ := x
    by_cases hj : i = j
    · subst hj; by_cases hp : p i = true <;> simp [hp, ih]
    · have hb : (i == j) = false := beq_eq_false_iff_ne.2 hj
      by_cases hp : p j = true <;> simp [hp, ih, List.lookup_cons, hb]

/-- When every slot is filled, as `C` says, so are the results, in order. -/
theorem slots_found {γ : Type} {L : List (Nat × γ)} : ∀ {ids : List Nat} {C : Nat → γ → Prop},
    (∀ n (h : n < ids.length), ∃ r, L.lookup ids[n] = some r ∧ C n r) →
    (ids.filterMap fun i => L.lookup i).length = ids.length ∧ ∀ n (h : n < (ids.filterMap fun i => L.lookup i).length), C n (ids.filterMap fun i => L.lookup i)[n]
  | [], _, _ => ⟨rfl, nofun⟩
  | i :: ids, C, h => by
    obtain ⟨r, h1, h2⟩ := h 0 (Nat.zero_lt_succ _)
    obtain ⟨h3, h4⟩ := slots_found (ids := ids) (C := fun n => C (n + 1)) fun n hn => h (n + 1) (Nat.succ_lt_succ hn)
    have h1 : L.lookup i = some r := h1
    have e : ((i :: ids).filterMap fun i => L.lookup i) = r :: ids.filterMap fun i => L.lookup i := by rw [List.filterMap_cons, h1]
    simp only [e]
    refine ⟨by simp [h3], fun n hn => ?_⟩
    cases n with
    | zero => exact h2
    | succ n => exact h4 n (Nat.lt_of_succ_lt_succ hn)

/-- All results, or the first failure. -/
theorem first_failure {P : Nat → τ → Prop} {E : Nat → ε → Prop} {rs : List (Except ε τ)} (h : ∀ n (h : n < rs.length), result (P n) (E n) rs[n]) :
    match rs.mapM id with
    | .ok vs => vs.length = rs.length ∧ ∀ n (h : n < vs.length), P n vs[n]
    | .error e => ∃ n, n < rs.length ∧ E n e ∧ ∀ m, m < n → ∃ v, P m v := by
  induction rs generalizing P E with
  | nil => exact ⟨rfl, nofun⟩
  | cons r rs ih =>
    have h0 := h 0 (Nat.zero_lt_succ _)
    have ih := ih (P := fun n => P (n + 1)) (E := fun n => E (n + 1)) fun n hn => h (n + 1) (Nat.succ_lt_succ hn)
    rw [List.mapM_cons]
    cases r with
    | error e => exact ⟨0, Nat.zero_lt_succ _, h0, nofun⟩
    | ok v =>
      show match (rs.mapM id >>= fun vs => pure (v :: vs) : Except ε (List τ)) with | .ok vs => _ | .error e => _
      cases hr : rs.mapM id with
      | error e =>
        rw [hr] at ih
        obtain ⟨n, h1, h2, h3⟩ := ih
        refine ⟨n + 1, Nat.succ_lt_succ h1, h2, fun m hm => ?_⟩
        cases m with
        | zero => exact ⟨v, h0⟩
        | succ m => exact h3 m (Nat.lt_of_succ_lt_succ hm)
      | ok vs =>
        rw [hr] at ih
        refine ⟨by simpa using ih.1, fun n hn => ?_⟩
        cases n with
        | zero => exact h0
        | succ n => exact ih.2 n (Nat.lt_of_succ_lt_succ hn)

omit ms sh he hsp in
theorem Fine.get_result {r : Except ε β} (h : match r with | .ok v => Q d v | .error e => E d e) : Fine Q E d [] pl (Abort.get r : Pending es β) := by
  cases r with
  | ok v => exact .pure h
  | error e =>
    obtain ⟨u₁, h₁, h1⟩ := hb.beside (.fail e)
    exact .fail h1 (re.view_inj (.fail e)) h

/-- **What `collectAll` gives**: a result for each program, in order, each one that its
program can give; or a failure that is the one of the first program that failed. -/
theorem EndsIn.collectAll {P : Nat → τ → Prop} {E : Nat → ε → Prop} {xs : List (Pending es τ)}
    (hx : ∀ n (h : n < xs.length), EndsIn τ (P n) (E n) xs[n]) :
    EndsIn τ (fun vs => vs.length = xs.length ∧ ∀ n (h : n < vs.length), P n vs[n])
      (fun e => ∃ n, n < xs.length ∧ E n e ∧ ∀ m, m < n → ∃ v, P m v) (Async.collectAll ε xs) := by
  intro d pl
  refine fork_all (w := worker ε) (C := fun n => result (P n) (E n)) (fun n h i => worker_fine (hx n h) i) fun ids ks hlen hin hout _ => ?_
  refine .join (ra.view_inj (.join ids)) fun _ => ?_
  obtain ⟨u₁, h₁, h₂, h1, h2⟩ := sh.sees .get
  refine .get h1 h2 fun L hL => ?_
  simp only [cast_cast, cast_eq, Pending.pure_bind]
  -- Every slot is there.
  have hfull : ∀ n (h : n < ids.length), ∃ r, L.lookup ids[n] = some r ∧ result (P n) (E n) r := fun n h => by
    have hr := hL _ (List.mem_map.2 ⟨_, hin n h, rfl⟩)
    have hne := hr.2 rfl (by simp [Kid.joined])
    cases hl : L.lookup ids[n] with
    | none => exact absurd hl hne
    | some r => exact ⟨r, rfl, hr.1 r hl⟩
  obtain ⟨u₁, h₁, h₂, h1, h2⟩ := sh.sees (.update (·.filter fun p => !ids.contains p.1))
  refine .take ids h1 h2 (fun L i => ?_) (fun i hi => ?_) fun _ => ?_
  · rw [slots_filter (p := fun i => !ids.contains i)]; by_cases hi : i ∈ ids <;> simp [hi]
  · obtain ⟨n, hn, rfl⟩ := List.getElem_of_mem hi
    exact ⟨_, List.mem_map.2 ⟨_, hin n hn, rfl⟩, rfl⟩
  · have hnil : (ks.map (·.joined ids)).filter (fun k => !ids.contains k.id) = [] := by
      refine List.filter_eq_nil_iff.2 fun k hk => ?_
      obtain ⟨k₀, hk₀, rfl⟩ := List.mem_map.1 hk
      have := (hout k₀ hk₀).resolve_right nofun
      simpa [Kid.joined] using this
    rw [hnil]
    obtain ⟨h3, h4⟩ := slots_found hfull
    have := first_failure h4
    refine Fine.get_result ?_
    split
    · next vs he => rw [he] at this; exact ⟨rfl, this.1.trans (h3.trans hlen), this.2⟩
    · next e he =>
      rw [he] at this
      obtain ⟨n, h5, h6⟩ := this
      exact ⟨rfl, n, by omega, h6⟩

omit ms sh hb he hsp in
/-- A fiber that has no slot, and may be interrupted by name. -/
theorem Fine.forkPlain {x : Nat → Pending es Unit} {f : Nat → Pending es β}
    (hx : ∀ i, Fine (ρ := Except ε τ) (ε := ε) (fun d _ => d = none) (fun _ _ => False) none [] (i :: pl) (x i))
    (hf : ∀ i, Fine Q E d ks (i :: pl) (f i)) : Fine Q E d ks pl ((Async.forkWith x).bind f) := by
  refine .spawn (ra.view_inj .spawn) (fun i => ?_) fun i => ?_
  · simpa only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false] using hf i
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true, Pending.bind_assoc]
    exact (hx i).bind (fun d _ _ h => by subst h; exact .done (ra.view_inj .done)) nofun

/-- **What `timeout` gives**: what its program can give, or nothing if it was stopped. -/
theorem EndsIn.timeout {P : τ → Prop} {E : ε → Prop} {limit : Nat} {x : Pending es τ} (hx : EndsIn τ P E x) :
    EndsIn τ (fun o => ∀ v, o = some v → P v) E (Async.timeout ε limit x) := by
  intro d pl
  refine Fine.forkSlot (x := worker ε x) (result P E) false (worker_fine hx) fun body => Fine.forkPlain (fun timer => ?_) fun timer => ?_
  · refine Fine.async (o := .sleep limit) trivial fun _ => Fine.async (o := .yield) trivial fun _ => ?_
    exact .interrupt (ra.view_inj (.interrupt [body])) (fun i hi => by rw [List.mem_singleton.1 hi]; simp) fun _ => .pure rfl
  · refine .join (ra.view_inj (.join [body])) fun _ => ?_
    refine .interrupt (ra.view_inj (.interrupt [timer])) (fun i hi => by rw [List.mem_singleton.1 hi]; simp) fun _ => ?_
    obtain ⟨u₁, h₁, h₂, h1, h2⟩ := sh.sees .get
    refine .get h1 h2 fun L hL => ?_
    simp only [cast_cast, cast_eq, Pending.pure_bind]
    have hread := (hL _ List.mem_cons_self).1
    obtain ⟨u₁, h₁, h₂, h1, h2⟩ := sh.sees (.update (·.filter fun p => p.1 != body))
    refine .take [body] h1 h2 (fun L i => ?_) (fun i hi => ⟨_, List.mem_cons_self, (List.mem_singleton.1 hi).symm⟩) fun _ => ?_
    · rw [slots_filter (p := fun i => i != body)]; by_cases hi : i = body <;> simp [hi]
    · simp only [List.map_cons, List.map_nil, Kid.joined, List.filter_cons, List.contains_cons, beq_self_eq_true,
        Bool.true_or, Bool.not_true, Bool.false_eq_true, ite_false, List.filter_nil, Pending.pure_bind]
      split
      · next r hr =>
        have := hread r hr
        refine Fine.bind (Q := fun d' v => d' = d ∧ P v) (E := fun d' e => d' = d ∧ E e) (Fine.get_result ?_) (fun _ v _ h => .pure ⟨h.1, fun _ e => by cases e; exact h.2⟩) fun _ _ h => h
        cases r <;> exact ⟨rfl, this⟩
      · exact .pure ⟨rfl, nofun⟩

/-! Programs built from these, and from operations that have nothing to do with the slots. -/

omit ms sh hb he hsp in
theorem EndsIn.pure {P : β → Prop} {E : ε → Prop} {a : β} (h : P a) : EndsIn τ P E (.pure a : Pending es β) := fun _ _ => .pure ⟨rfl, h⟩

omit ms sh hb he hsp in
theorem EndsIn.bind {γ : Type} {P : β → Prop} {P' : γ → Prop} {E E' : ε → Prop} {x : Pending es β} {f : β → Pending es γ} (hx : EndsIn τ P E x)
    (hf : ∀ a, P a → EndsIn τ P' E' (f a)) (hE : ∀ e, E e → E' e := by exact fun _ h => h) : EndsIn τ P' E' (x.bind f) := fun d pl =>
  (hx d pl).bind (fun d' a pl h => by obtain ⟨rfl, h⟩ := h; exact hf a h d' pl) fun _ e h => ⟨h.1, hE e h.2⟩

omit ms sh hb he hsp in
theorem EndsIn.imp {P P' : β → Prop} {E E' : ε → Prop} {x : Pending es β} (hx : EndsIn τ P E x) (hP : ∀ a, P a → P' a) (hE : ∀ e, E e → E' e) :
    EndsIn τ P' E' x := by
  rw [← Pending.bind_pure x]; exact hx.bind (fun a h => .pure (hP a h)) hE

omit ms sh he hsp in
theorem EndsIn.fail {P : β → Prop} {E : ε → Prop} {e : ε} (h : E e) : EndsIn τ P E (Abort.fail e : Pending es β) := fun _ _ =>
  Fine.get_result (r := .error e) ⟨rfl, h⟩

omit ms sh hb he hsp in
/-- A sleep, a look at the clock, a wait for all fibers. -/
theorem EndsIn.async {E : ε → Prop} {o : AsyncOp} (h : plainOp o) : EndsIn τ (fun _ => True) E (send Async o : Pending es _) := fun _ _ =>
  .plain (ra.view_inj o) h fun _ => .pure ⟨rfl, trivial⟩

omit ms sh hb he hsp in
/-- A fiber of its own. It must not fail with an `ε`: nobody would catch it there. -/
theorem EndsIn.fork {E : ε → Prop} {x : Pending es Unit} (hx : EndsIn (ε := ε) τ (fun _ => True) (fun _ => False) x) :
    EndsIn τ (fun _ => True) E (Async.fork x) := fun d pl => by
  refine .fork (ra.view_inj .fork) ?_ ?_
  · simp only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false]; exact .pure ⟨rfl, trivial⟩
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    exact (hx none pl).bind (fun d _ _ h => by obtain ⟨rfl, -⟩ := h; exact .done (ra.view_inj .done)) fun _ _ h => h.2.elim

omit ms sh hb he hsp in
/-- With a finalizer, which must not fail with an `ε` either. -/
theorem EndsIn.ensuring {P : β → Prop} {E : ε → Prop} {fin : Pending es Unit} {x : Pending es β} (hfin : EndsIn (ε := ε) τ (fun _ => True) (fun _ => False) fin)
    (hx : EndsIn τ P E x) : EndsIn τ P E (Async.ensuring fin x) := fun d pl => by
  refine .guard (ra.view_inj .guard) ?_ ?_
  · simp only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false]
    refine (hx d pl).bind (fun d' a pl h => ?_) fun _ _ h => h
    refine Fine.async (o := .release) trivial fun id => .join (ra.view_inj (.join [id])) fun _ => .pure h
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    exact (hfin none pl).bind (fun d _ _ h => by obtain ⟨rfl, -⟩ := h; exact .done (ra.view_inj .done)) fun _ _ h => h.2.elim

omit ms sh hb in
theorem EndsIn.tryCatch {P : β → Prop} {E E' : ε → Prop} {x : Pending es β} {f : ε → Pending es β} (hx : EndsIn τ P E x)
    (hf : ∀ e, E e → EndsIn τ P E' (f e)) : EndsIn τ P E' (Abort.tryCatch x f) := fun d pl => by
  refine Fine.bind (ε := ε) (Q := fun d' (r : Except ε β) => d' = d ∧ match r with | .ok a => P a | .error e => E e) (E := fun _ _ => False)
    (Fine.catch (hx d pl) (fun _ _ h => h) fun _ _ h => h) ?_ nofun
  rintro d' (e | a) pl ⟨rfl, h⟩
  · exact hf e h d' pl
  · exact .pure ⟨rfl, h⟩

/-- The effect `e` is none of `Async`, the slots and the failures that are caught. -/
class Unrelated (e : Sig) (es : List Sig) (ε τ : Type) {es₁ es₂ es₃ : List Sig} [m : Member e es] [ra : Remove Async es es₁]
    [rs : Remove (Slots (Except ε τ)) es₁ es₂] [re : Remove (Abort ε) es es₃] : Prop where
  apart : ∀ o, (∃ u₁ h₁ u₂ h₂, ra.view (m.inj o) = .miss u₁ h₁ ∧ rs.view u₁ = .miss u₂ h₂) ∧ ∀ o' h, re.view (m.inj o) ≠ .hit o' h

omit ms sh hb he hsp in
/-- An operation of another effect, whatever it answers. -/
theorem EndsIn.send {E : ε → Prop} {e : Sig} [m : Member e es] [h : Unrelated e es ε τ] (o : e.Op) :
    EndsIn τ (fun _ => True) E (send e o : Pending es _) := fun _ _ => by
  obtain ⟨⟨_, _, _, _, h1, h2⟩, h3⟩ := h.apart o
  exact .other h1 h2 h3 fun _ => .pure ⟨rfl, trivial⟩

omit ms sh hb he hsp in
/-- A call under a semaphore. -/
theorem EndsIn.withPermit {P : β → Prop} {E : ε → Prop} [Member (Chan Unit) es] [Unrelated (Chan Unit) es ε τ] {s : Semaphore} {x : Pending es β}
    (hx : EndsIn τ P E x) : EndsIn τ P E (s.withPermit x) :=
  EndsIn.bind (x := Chan.recv s.chan) (EndsIn.send (e := Chan Unit) (.recv s.chan)) fun _ _ => EndsIn.ensuring (EndsIn.send (e := Chan Unit) (.send s.chan ())) hx

/-! ## The theorem -/

omit ms sh hb he hsp in
/-- **Every run gives what the program can give**: on any schedule that the model allows,
whatever the other effects answer. -/
theorem EndsIn.replayed {R : Rules es₁} (c : Cell (Except ε τ) R) {P : β → Prop} {E : ε → Prop} {x : Pending es β} (hx : EndsIn τ P E x)
    {tr : List (Event es₁)} {t : State es β R.World} (h : replay R x tr = some t) {g : Fiber es β} (hg : t.fibers 0 = some g) {a : β}
    (ha : g.comp = .pure a) : P a := by
  obtain ⟨N, hk⟩ := run_kept c (fun _ _ h => h.1) tr h (start_kept c (hx none []))
  have := (hk.fine 0 g hg).1
  rw [ha] at this
  generalize N.kids 0 = ks at this
  generalize N.due 0 = d at this
  cases this with
  | pure h => exact h.2

end

/-! ## The schedulers -/

/-- What the scheduler gives is what the main fiber ended with in the model. -/
theorem Sim.main_pure [Remove Async es es₁] {W : Type} {s : Async.Sched es α} {t : State es α W} (h : Sim s t) {a : α}
    (hs : Gives s a) : ∃ g, t.fibers 0 = some g ∧ g.comp = .pure a := by
  rcases hs with h1 | ⟨f, hf, h0, hc⟩
  · obtain ⟨g, h2, h3, h4⟩ := h.main
    have := h3 (h4 (by rw [h1]; exact nofun))
    rw [h1] at this
    split at this
    · next hc => cases this; exact ⟨g, h2, hc⟩
    · cases this
  · obtain ⟨m, h1, h2⟩ := h.live f hf
    exact ⟨m, h0 ▸ h1, h2.comp.trans hc⟩

theorem result_pure {W : Type} {t : State es α W} {a : α} (h : t.result = some a) : ∃ g, t.fibers 0 = some g ∧ g.comp = .pure a := by
  unfold State.result at h
  split at h
  · next hg => cases h; exact ⟨_, hg, rfl⟩
  · cases h

section
variable [ra : Remove Async es es₁] [rs : Remove (Slots (Except ε τ)) es₁ es₂] [re : Remove (Abort ε) es es₃]
  {P : β → Prop} {E : ε → Prop} {x : Pending es β}

/-- **A result of `Async.run` is one that the program can give.** -/
theorem EndsIn.run (hx : EndsIn τ P E x) {R : Rules es₁} (c : Cell (Except ε τ) R) (A : Answers R) (n : Nat) {a : β}
    (h : A.run R.init (Async.run n x) = some (some a)) : P a := by
  rw [traced_run] at h
  replace h := result_of_back h
  obtain ⟨t, h1, h2⟩ := traced_replays A n x
  have : ∃ g, t.fibers 0 = some g ∧ g.comp = .pure a := by
    generalize (traced A n x).2 = o at h h2
    cases o with
    | done r => exact result_pure (h2.2.trans h)
    | stuck r => obtain ⟨s, h3, h4⟩ := h2; exact h3.main_pure (gives_result (h4.trans h))
    | failed | outOfFuel => cases h
  obtain ⟨g, hg, ha⟩ := this
  exact hx.replayed c h1 hg ha

/-- So is one of `Chan.run`, also when some fibers wait on channels for ever. -/
theorem EndsIn.run_chan (hx : EndsIn τ P E x) {κ : Type} [BEq κ] [ReflBEq κ] {es₄ : List Sig} [Remove (Chan κ) es₁ es₄] {R : Rules es₄}
    (c : Cell (Except ε τ) (Rules.chans (es₁ := es₁) κ R)) (A : Answers R) (n : Nat) {a : β}
    (h : A.run R.init (Chan.run κ n x) = some (some a)) : P a := by
  rw [chan_run] at h
  replace h := result_of_back h
  obtain ⟨s, t, h1, h2⟩ := chan_replays (es₁ := es₁) (τ := κ) A n x
  have : ∃ g, t.fibers 0 = some g ∧ g.comp = .pure a := by
    generalize (chanTraced (es₁ := es₁) κ A n x).2 = o at h h2
    cases o with
    | done r => exact result_pure (h2.2.trans h)
    | stuck r =>
      obtain ⟨h3, h4, -⟩ := h2
      exact h3.sim.main_pure ((gives_result (h4.trans h)).imp_right fun ⟨f, hf, h⟩ => ⟨f, List.mem_append_left _ hf, h⟩)
    | failed | outOfFuel => cases h
  obtain ⟨g, hg, ha⟩ := this
  exact hx.replayed c h1 hg ha

end

/-! Where the slots are, in a row whose other rules are given. -/

theorem cons_here {e : Sig} {σ : Type} {s : σ} {rule : σ → (i : Nat) → (o o' : e.Op) → e.Ret o' → Option (σ × e.Ret o)} {R : Rules es}
    {w w' : σ × R.World} {i : Nat} {o : e.Op} {v x} {y : e.Ret o}
    (h : (Rules.cons s rule R).step w i (.inl o) v x = some (w', y)) : ∃ o' x' a, rule w.1 i o o' x' = some (a, y) ∧ w' = (a, w.2) := by
  cases v with
  | inl o' => obtain ⟨⟨a, y'⟩, h1, h2⟩ := Option.map_eq_some_iff.1 h; cases h2; exact ⟨o', x, a, h1, rfl⟩
  | inr v => cases h

theorem cons_there {e : Sig} {σ : Type} {s : σ} {rule : σ → (i : Nat) → (o o' : e.Op) → e.Ret o' → Option (σ × e.Ret o)} {R : Rules es}
    {w w' : σ × R.World} {i : Nat} {u : Union es} {v x} {y : Union.Ret es u}
    (h : (Rules.cons s rule R).step w i (.inr u) v x = some (w', y)) : ∃ v' x' b, R.step w.2 i u v' x' = some (b, y) ∧ w' = (w.1, b) := by
  cases v with
  | inl o => cases h
  | inr v => obtain ⟨⟨b, y'⟩, h1, h2⟩ := Option.map_eq_some_iff.1 h; cases h2; exact ⟨v, x, b, h1, rfl⟩

/-- The slots first, as `Var.run` keeps them outside the scheduler. -/
def Cell.head [BEq (List (Nat × ρ))] (R : Rules es) : Cell ρ (Rules.cons (e := Slots ρ) [] varRule R) where
  at_ w := w.1
  init := rfl
  other {w i u u₂ h v x w' y} hu hs := by
    cases u <;> cases hu
    obtain ⟨_, _, _, -, rfl⟩ := cons_there hs; rfl
  get {w i u h v x w' y} hu hs := by
    cases u <;> cases hu
    obtain ⟨o, _, _, hr, rfl⟩ := cons_here hs
    cases o <;> simp only [varRule] at hr <;> first | cases hr | skip
    split at hr <;> cases hr
    exact ⟨rfl, rfl⟩
  update {w i u f h v x w' y} hu hs := by
    cases u <;> cases hu
    obtain ⟨o, _, _, hr, rfl⟩ := cons_here hs
    cases o <;> simp only [varRule] at hr <;> cases hr
    rfl

/-- Behind another effect. -/
def Cell.tail [rs : Remove (Slots ρ) es es'] {R : Rules es} (c : Cell ρ R) {e : Sig} {σ : Type} (s : σ)
    (rule : σ → (i : Nat) → (o o' : e.Op) → e.Ret o' → Option (σ × e.Ret o)) : Cell ρ (es₁ := e :: es) (Rules.cons s rule R) where
  at_ w := c.at_ w.2
  init := c.init
  other {w i u u₂ h v x w' y} hu hs := by
    cases u with
    | inl o => obtain ⟨_, _, _, -, rfl⟩ := cons_here hs; rfl
    | inr u =>
      obtain ⟨_, _, _, hr, rfl⟩ := cons_there hs
      cases hv : rs.view u with
      | hit o h => simp [Remove.view, hv] at hu
      | miss u₃ h => exact c.other hv hr
  get {w i u h v x w' y} hu hs := by
    cases u with
    | inl o => cases hu
    | inr u =>
      obtain ⟨_, _, _, hr, rfl⟩ := cons_there hs
      cases hv : rs.view u with
      | hit o h => simp only [Remove.view, hv] at hu; cases hu; exact c.get hv hr
      | miss u₃ h => simp [Remove.view, hv] at hu
  update {w i u f h v x w' y} hu hs := by
    cases u with
    | inl o => cases hu
    | inr u =>
      obtain ⟨_, _, _, hr, rfl⟩ := cons_there hs
      cases hv : rs.view u with
      | hit o h => simp only [Remove.view, hv] at hu; cases hu; exact c.update hv hr
      | miss u₃ h => simp [Remove.view, hv] at hu

/-- Behind the channels that `Chan.run` keeps. -/
def Cell.chans {κ : Type} [BEq κ] [rs : Remove (Slots ρ) es es'] {R : Rules es} (c : Cell ρ R) :
    Cell ρ (es₁ := Chan κ :: es) (Rules.chans (es₁ := Chan κ :: es) κ R) :=
  chans_cons (τ := κ) R ▸ c.tail [] chanRule

/-! ## Examples -/

namespace GatherExample

abbrev Row := [Async, Slots (Except String Nat), Abort String]
abbrev Rest := [Slots (Except String Nat), Abort String]

/-- The slots are shared outside the scheduler, and a failure that nobody catches ends the
run. -/
def rules : Rules Rest := .cons [] varRule (.cons () (fun _ _ _ _ _ => none) .nil)
def cell : Cell (Except String Nat) rules := .head _

/-- Task `i` sleeps for `d` milliseconds, and gives `2 * d`, or fails with its position. -/
def task (t : Nat × Bool) (i : Nat) : Pending Row Nat :=
  (Async.sleep t.1).bind fun _ => if t.2 then .pure (t.1 * 2) else Abort.fail (toString i)

def tasks (ts : List (Nat × Bool)) : Pending Row (Except String (List Nat)) :=
  Abort.tryCatch ((Async.collectAll String (ts.mapIdx fun i t => task t i)).bind fun vs => .pure (Except.ok vs)) fun e => .pure (.error e)

/-- What they should give: every result in order, or the first position that failed. -/
def expected (ts : List (Nat × Bool)) : Except String (List Nat) → Prop
  | .ok vs => vs.length = ts.length ∧ ∀ i (h : i < ts.length) (h' : i < vs.length), ts[i].2 = true ∧ vs[i] = ts[i].1 * 2
  | .error e => ∃ i, ∃ h : i < ts.length, e = toString i ∧ ts[i].2 = false ∧ ∀ j (h : j < i), ts[j].2 = true

theorem tasks_right (ts : List (Nat × Bool)) : EndsIn Nat (expected ts) (fun (_ : String) => False) (tasks ts) := by
  refine EndsIn.tryCatch (E := fun e => expected ts (.error e)) (EndsIn.bind (EndsIn.imp (EndsIn.collectAll
    (P := fun i v => ∃ h : i < ts.length, ts[i].2 = true ∧ v = ts[i].1 * 2)
    (E := fun i e => ∃ h : i < ts.length, e = toString i ∧ ts[i].2 = false) fun i h => ?_) (fun vs h => ?_) fun e h => ?_)
    (P := fun vs => expected ts (.ok vs)) fun vs h => EndsIn.pure h) fun e h => EndsIn.pure h
  · have h : i < ts.length := by simpa using h
    rw [List.getElem_mapIdx]
    refine EndsIn.bind (EndsIn.async (o := .sleep _) trivial) fun _ _ => ?_
    cases ht : ts[i].2 with
    | true => exact EndsIn.pure ⟨h, ht, rfl⟩
    | false => exact EndsIn.fail ⟨h, rfl, ht⟩
  · exact ⟨by simpa using h.1, fun i h1 h2 => (h.2 i h2).2⟩
  · obtain ⟨i, -, ⟨h1, h2, h3⟩, h4⟩ := h
    exact ⟨i, h1, h2, h3, fun j hj => (h4 j hj).elim fun _ h => h.2.1⟩

theorem tasks_run (ts : List (Nat × Bool)) (A : Answers rules) (n : Nat) {r : Except String (List Nat)}
    (h : A.run rules.init (Async.run n (tasks ts)) = some (some r)) : expected ts r := (tasks_right ts).run cell A n h

/-- There is somebody who performs the effects so, and the runs do give results. -/
def answers : Answers rules := .var (.abort .nil)

theorem tasks_give : answers.run rules.init (Async.run 100 (tasks [(30, true), (10, true), (20, true)])) = some (some (.ok [60, 20, 40])) := by rfl
theorem tasks_fail : answers.run rules.init (Async.run 100 (tasks [(30, true), (10, false), (5, false)])) = some (some (.error "1")) := by rfl

/-! Calls nest: a tree of depth `d` with `k` children at each node, where each leaf takes a
permit for its work, as λ-RLM's MAP does. On the scheduler with channels, whatever the order,
the count of the leaves is right. -/

abbrev TreeRow := [Async, Chan Unit, Slots (Except String Nat), Abort String]

instance : Unrelated (Chan Unit) TreeRow String Nat where
  apart _ := ⟨⟨_, rfl, _, rfl, rfl, rfl⟩, nofun⟩

def leaves (s : Semaphore) (k : Nat) : Nat → Pending TreeRow Nat
  | 0 => s.withPermit ((Async.sleep 10).bind fun _ => .pure 1)
  | d + 1 => (Async.collectAll String (List.replicate k (leaves s k d))).bind fun vs => .pure vs.sum

theorem sum_same {m : Nat} : ∀ {vs : List Nat}, (∀ n (h : n < vs.length), vs[n] = m) → vs.sum = vs.length * m
  | [], _ => by simp
  | v :: vs, h => by
    have h0 : v = m := h 0 (Nat.zero_lt_succ _)
    rw [List.sum_cons, h0, sum_same fun n hn => h (n + 1) (Nat.succ_lt_succ hn), List.length_cons, Nat.succ_mul, Nat.add_comm]

theorem leaves_right (s : Semaphore) (k : Nat) : ∀ d, EndsIn Nat (· = k ^ d) (fun (_ : String) => False) (leaves s k d)
  | 0 => EndsIn.withPermit (EndsIn.bind (EndsIn.async (o := .sleep 10) trivial) fun _ _ => EndsIn.pure rfl)
  | d + 1 => by
    refine EndsIn.bind (EndsIn.collectAll (P := fun _ v => v = k ^ d) (E := fun _ _ => False) fun n h => ?_) (fun vs h => EndsIn.pure ?_)
      fun _ ⟨_, _, h, _⟩ => h
    · rw [List.getElem_replicate]; exact leaves_right s k d
    · rw [sum_same h.2, h.1, List.length_replicate, Nat.pow_succ, Nat.mul_comm]

def count (permits k d : Nat) : Pending TreeRow Nat := (Semaphore.make permits).bind fun s => leaves s k d

theorem count_right (permits k d : Nat) : EndsIn Nat (· = k ^ d) (fun (_ : String) => False) (count permits k d) := by
  have filled : ∀ (c : ChanId Unit) n, EndsIn Nat (· = k ^ d) (fun (_ : String) => False) (fill c n (leaves ⟨c⟩ k d)) := by
    intro c n
    induction n with
    | zero => exact leaves_right _ k d
    | succ n ih => exact EndsIn.bind (EndsIn.send (e := Chan Unit) (.send c ())) fun _ _ => ih
  rw [count, make_fill]
  exact EndsIn.bind (EndsIn.send (e := Chan Unit) .make) fun c _ => filled c permits

theorem count_run (permits k d : Nat) (A : Answers rules) (n : Nat) {r : Nat}
    (h : A.run rules.init (Chan.run Unit n (count permits k d)) = some (some r)) : r = k ^ d :=
  (count_right permits k d).run_chan (es₁ := Chan Unit :: Rest) cell.chans A n h

#guard answers.run rules.init (Chan.run Unit 1000 (count 2 3 2)) == some (some 9)

end GatherExample

end Ele.Trace
