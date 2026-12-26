import Ele.ChanSched
import Ele.Timeout

/-!
# A semaphore over whole runs

`Semaphore.withPermit` takes a permit, runs a computation, and gives the permit back in a
finalizer. This file proves for whole runs, on **every** schedule that the trace model
allows, that a semaphore of `k` permits never has more than `k` fibers inside, and that no
permit is lost, whoever is interrupted and when, nor made up.

- `Keeps c x`: the program `x` uses the channel `c` of a semaphore only through
  `withPermit`. The rules `Keeps.bind`, `Keeps.withPermit`, `Keeps.fork` … build it up along a
  program.
- `Holds c g d`: the fiber `g` holds `d` permits. It holds one from the moment it takes it
  until its finalizer gives it back, and nested uses add up.
- `permits_kept`: at every moment of every run, the permits that are free and those that
  the fibers hold add up to `k`.
- `permits_bound`: so at most `k` fibers hold one, and `permits_back`: when every fiber
  has ended, all `k` are free.

The proof gives each piece of a program a `Duty`: nothing; to register the finalizer that
gives a permit back, which comes next and which an interruption cannot skip; or to give it
back, as the finalizer itself does, which cannot be interrupted. A step moves a duty from the
channel to a fiber, from a fiber to its finalizer, and back to the channel.
-/

namespace Ele.Trace
open Async (descendants)

variable {es es₁ es₂ : List Sig} {α β : Type}

/-! ## What a program owes -/

/-- What a piece of a program has to do about a permit. -/
inductive Duty where
  | nothing
  /-- It took one, and registers the finalizer next. -/
  | held
  /-- It has to give one back next. -/
  | due

def Duty.count : Duty → Nat
  | .nothing => 0
  | .held | .due => 1

/-- An operation on another channel than `c`. -/
def away (c : Nat) : ChanOp Unit → Prop
  | .make | .makeBounded _ => True
  | .send c' _ | .recv c' => c'.id ≠ c

/-- A channel that is made is another one than `c`. -/
def elsewhere (c : Nat) : (o : ChanOp Unit) → (Chan Unit).Ret o → Prop
  | .make, y | .makeBounded _, y => y.id ≠ c
  | .send _ _, _ | .recv _, _ => True

/-- `Owes c a x`: the program `x` has the duty `a` for channel `c`, and then uses `c` only
to take a permit, register its return, and return it. -/
inductive Owes [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] (c : Nat) : Duty → Pending es α → Prop where
  | pure (a : α) : Owes c .nothing (.pure a)
  | async {u k o h} : ra.view u = .hit o h → o ≠ .guard → (∀ y, Owes c .nothing (k y)) → Owes c .nothing (.suspend u k)
  | guard {u k h} : ra.view u = .hit .guard h → Owes c .nothing (k (cast h.symm false)) → Owes c .nothing (k (cast h.symm true)) →
      Owes c .nothing (.suspend u k)
  | other {u k u₁ h₁ u₂ h₂} : ra.view u = .miss u₁ h₁ → rc.view u₁ = .miss u₂ h₂ → (∀ y, Owes c .nothing (k y)) →
      Owes c .nothing (.suspend u k)
  | chan {u k u₁ h₁ o h₂} : ra.view u = .miss u₁ h₁ → rc.view u₁ = .hit o h₂ → away c o →
      (∀ y, elsewhere c o (cast h₂ (cast h₁ y)) → Owes c .nothing (k y)) → Owes c .nothing (.suspend u k)
  | take {u k u₁ h₁ c' h₂} : ra.view u = .miss u₁ h₁ → rc.view u₁ = .hit (.recv c') h₂ → c'.id = c →
      (∀ y, Owes c .held (k y)) → Owes c .nothing (.suspend u k)
  | hold {u k h} : ra.view u = .hit .guard h → Owes c .nothing (k (cast h.symm false)) → Owes c .due (k (cast h.symm true)) →
      Owes c .held (.suspend u k)
  | give {u k u₁ h₁ c' v h₂} : ra.view u = .miss u₁ h₁ → rc.view u₁ = .hit (.send c' v) h₂ → c'.id = c →
      (∀ y, Owes c .nothing (k y)) → Owes c .due (.suspend u k)

/-- `x` uses channel `c` only as a semaphore, through `withPermit`. -/
def Keeps [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] (c : Nat) (x : Pending es α) : Prop :=
  Owes (es₁ := es₁) (es₂ := es₂) c .nothing x

/-- The same for what the finalizers in a list owe together. -/
inductive Owed [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] (c : Nat) : List (Pending es α) → Nat → Prop where
  | nil : Owed c [] 0
  | cons {a x xs d} : a ≠ .held → Owes (es₁ := es₁) (es₂ := es₂) c a x → Owed c xs d → Owed c (x :: xs) (a.count + d)

/-- **The fiber `g` holds `d` permits** of the semaphore on channel `c`. -/
structure Holds [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] (c : Nat) (g : Fiber es α) (d : Nat) : Prop where
  owes  : ∃ a b, Owes (es₁ := es₁) (es₂ := es₂) c a g.comp ∧ Owed (es₁ := es₁) (es₂ := es₂) c g.fins b ∧ d = a.count + b ∧
    (a = .due → g.final = true) ∧ (g.closing = true → a = .nothing)
  final : g.final = true → g.stop = .no
  ended : g.ended = true → g.closing = true ∧ g.fins = []

/-! ## One event -/

theorem Owes.over [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] {c : Nat} {a : Duty} {x : Pending es α} {b : Bool}
    (h : Owes (es₁ := es₁) (es₂ := es₂) c a x) (hb : a = .due → b = false) (ho : Async.over x b = true) : a = .nothing := by
  cases h <;> first | rfl | skip
  · next hv _ _ => simp [Async.over, hv] at ho
  · next hv _ _ _ => simp [Async.over, hv, hb rfl] at ho

/-- The channel `c` of a semaphore with `n` permits free. -/
def Free {W : Type} (c : Nat) (w : List (List Unit × Option Nat) × W) (n : Nat) : Prop := ∃ buf, w.1[c]? = some (buf, none) ∧ buf.length = n

theorem chan_away {cs cs' : List (List Unit × Option Nat)} {c i : Nat} {o o' : ChanOp Unit} {x : (Chan Unit).Ret o'} {y : (Chan Unit).Ret o}
    (ha : away c o) (h : chanRule cs i o o' x = some (cs', y)) (hc : c < cs.length) : cs'[c]? = cs[c]? ∧ elsewhere c o y := by
  cases o with
  | make =>
    cases o' <;> simp only [chanRule] at h <;> first | cases h | skip
    split at h <;> cases h
    next hy => exact ⟨by rw [List.getElem?_append_left hc], fun he => by have he : _ = c := he; omega⟩
  | makeBounded a =>
    cases o' <;> simp only [chanRule] at h <;> first | cases h | skip
    split at h <;> cases h
    next hy => exact ⟨by rw [List.getElem?_append_left hc], fun he => by have he : _ = c := he; omega⟩
  | send c' v =>
    refine ⟨?_, trivial⟩
    cases o' <;> simp only [chanRule] at h <;> first | cases h | skip
    split at h
    · split at h <;> cases h
      exact List.getElem?_set_ne ha
    · cases h
  | recv c' =>
    refine ⟨?_, trivial⟩
    cases o' <;> simp only [chanRule] at h <;> first | cases h | skip
    split at h
    · split at h <;> cases h
      exact List.getElem?_set_ne ha
    · cases h

/-- What one event does to the permits of the fiber that did it, of the one it started,
and of the channel. -/
theorem move_holds [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] {R : Rules es₂} {c : Nat} {w : (Rules.chans (es₁ := es₁) Unit R).World}
    {seen : Nat} {f : Fiber es α} {e : Event es₁} {m : Move es α (Rules.chans (es₁ := es₁) Unit R).World} {d n : Nat}
    (hm : f.move (Rules.chans Unit R) w seen e = some m) (hf : Holds (es₁ := es₁) (es₂ := es₂) c f d) (hw : Free c w n) :
    ∃ d' d'' n', Holds (es₁ := es₁) (es₂ := es₂) c m.me d' ∧
      (∀ j g, m.child = some (j, g) → Holds (es₁ := es₁) (es₂ := es₂) c g d'') ∧ (m.child = none → d'' = 0) ∧
      Free c m.world n' ∧ n + d = n' + d' + d'' := by
  obtain ⟨⟨a, b, ha, hb, rfl, hdue, hcl⟩, hfin, hend⟩ := hf
  have tick : f.final = true → f.tick.stop = .no := fun h => by simp [tick_stop, hfin h]
  -- The fiber goes on with `x`, and nothing else changes.
  unfold Fiber.move at hm
  split at hm
  · next i o x =>
    split at hm
    · cases hm
    · next u k hc =>
      rw [hc] at ha
      split at hm
      · cases hm
      · next o' h hv =>
        split at hm
        · next hmay =>
          obtain ⟨rfl, hmay⟩ := hmay
          have hlive : f.closing = false ∧ f.ended = false := by
            simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true'] at hmay; exact hmay.1
          have go : ∀ {g : Fiber es α} {a b}, Owes (es₁ := es₁) (es₂ := es₂) c a g.comp → Owed (es₁ := es₁) (es₂ := es₂) c g.fins b →
              (a = .due → g.final = true) → (g.final = true → g.stop = .no) → g.closing = false → g.ended = false →
              Holds (es₁ := es₁) (es₂ := es₂) c g (a.count + b) := fun h1 h2 h3 h4 h5 h6 =>
            ⟨⟨_, _, h1, h2, rfl, h3, fun h => by rw [h5] at h; cases h⟩, h4, fun h => by rw [h6] at h; cases h⟩
          cases ha with
          | other hv' | chan hv' | take hv' | give hv' => rw [hv] at hv'; cases hv'
          | guard hv' h1 h2 =>
            rw [hv] at hv'; cases hv'
            cases hm
            exact ⟨_, 0, n, go (a := .nothing) h1 (.cons (a := .nothing) nofun h2 hb) nofun hfin hlive.1 hlive.2, nofun, fun _ => rfl, hw, by simp [Duty.count]⟩
          | hold hv' h1 h2 =>
            rw [hv] at hv'; cases hv'
            cases hm
            exact ⟨_, 0, n, go (a := .nothing) h1 (.cons (a := .due) nofun h2 hb) nofun hfin hlive.1 hlive.2, nofun, fun _ => rfl, hw, by simp [Duty.count]⟩
          | async hv' hg hk =>
            rw [hv] at hv'; cases hv'
            cases o with
            | guard => exact absurd rfl hg
            | done => cases hm
            | fork | spawn =>
              cases hm
              refine ⟨_, 0, n, go (a := .nothing) (hk _) hb nofun tick hlive.1 hlive.2, ?_, nofun, hw, by simp [Duty.count]⟩
              intro j g hg; cases hg
              exact go (a := .nothing) (b := 0) (hk _) .nil nofun nofun rfl rfl
            | yield | awaitAll | sleep | join | interrupt =>
              cases hm
              exact ⟨_, 0, n, go (a := .nothing) (hk _) hb nofun tick hlive.1 hlive.2, nofun, fun _ => rfl, hw, by simp [Duty.count]⟩
            | now =>
              simp only [Fiber.act] at hm
              split at hm <;> cases hm
              exact ⟨_, 0, n, go (a := .nothing) (hk _) hb nofun tick hlive.1 hlive.2, nofun, fun _ => rfl, hw, by simp [Duty.count]⟩
            | release =>
              simp only [Fiber.act] at hm
              cases hfs : f.fins with
              | nil => simp only [hfs] at hm; cases hm
              | cons z zs =>
                simp only [hfs] at hm; cases hm
                rw [hfs] at hb
                cases hb with
                | @cons a' _ _ b' h1 h2 h3 =>
                  refine ⟨_, a'.count + 0, n, go (a := .nothing) (hk _) h3 nofun tick hlive.1 hlive.2, ?_, nofun, hw, by simp [Duty.count]; omega⟩
                  intro j g hg; cases hg
                  exact go h2 .nil (fun _ => rfl) (fun _ => rfl) rfl rfl
        · cases hm
  · next i v x =>
    split at hm
    · cases hm
    · next u k hc =>
      rw [hc] at ha
      split at hm
      · cases hm
      · next u₁ h₁ hv =>
        split at hm
        · next hmay =>
          have hlive : f.closing = false ∧ f.ended = false := by
            simp only [Fiber.may, Bool.and_eq_true, Bool.not_eq_true'] at hmay; exact hmay.1
          simp only [Option.map_eq_some_iff] at hm
          obtain ⟨⟨w', y⟩, hR, rfl⟩ := hm
          obtain ⟨cs, w₀⟩ := w
          obtain ⟨buf, hbuf, rfl⟩ := hw
          simp only at hbuf
          have hlt := (List.getElem?_eq_some_iff.1 hbuf).1
          have go : ∀ {a}, Owes (es₁ := es₁) (es₂ := es₂) c a (k (cast h₁.symm y)) → a ≠ .due →
              Holds (es₁ := es₁) (es₂ := es₂) c { f.tick with comp := k (cast h₁.symm y) } (a.count + b) := fun h1 h2 =>
            ⟨⟨_, _, h1, hb, rfl, fun h => absurd h h2, fun h => by rw [show f.tick.closing = f.closing from rfl, hlive.1] at h; cases h⟩,
              tick, fun h => by rw [show f.tick.ended = f.ended from rfl, hlive.2] at h; cases h⟩
          simp only [Rules.chans] at hR
          cases ha with
          | async hv' | guard hv' | hold hv' => rw [hv] at hv'; cases hv'
          | other hv' hu hk =>
            rw [hv] at hv'; cases hv'
            rw [hu] at hR
            cases hv2 : rc.view v with
            | hit o' h' => simp [hv2] at hR
            | miss v' h' =>
              simp only [hv2, Option.map_eq_some_iff] at hR
              obtain ⟨⟨w₁, y₁⟩, -, hR⟩ := hR
              cases hR
              exact ⟨_, 0, buf.length, go (hk _) nofun, nofun, fun _ => rfl, ⟨buf, hbuf, rfl⟩, by simp [Duty.count]⟩
          | chan hv' hu haw hk =>
            rw [hv] at hv'; cases hv'
            rw [hu] at hR
            cases hv2 : rc.view v with
            | miss v' h' => simp [hv2] at hR
            | hit o' h' =>
              simp only [hv2, Option.map_eq_some_iff] at hR
              obtain ⟨⟨cs₁, y₁⟩, hR, hR'⟩ := hR
              cases hR'
              obtain ⟨h3, h4⟩ := chan_away haw hR hlt
              exact ⟨_, 0, buf.length, go (hk _ (by simpa using h4)) nofun, nofun, fun _ => rfl, ⟨buf, by rw [← hbuf]; exact h3, rfl⟩, by simp [Duty.count]⟩
          | take hv' hu he hk =>
            rw [hv] at hv'; cases hv'
            rw [hu] at hR
            subst he
            cases hv2 : rc.view v with
            | miss v' h' => simp [hv2] at hR
            | hit o' h' =>
              simp only [hv2, Option.map_eq_some_iff] at hR
              obtain ⟨⟨cs₁, y₁⟩, hR, hR'⟩ := hR
              cases hR'
              cases o' <;> simp only [chanRule] at hR <;> first | cases hR | skip
              cases buf with
              | nil => simp [hbuf] at hR
              | cons z zs =>
                simp only [hbuf] at hR
                split at hR <;> cases hR
                exact ⟨_, 0, zs.length, go (hk _) nofun, nofun, fun _ => rfl, ⟨zs, by simp [hlt], rfl⟩, by simp [Duty.count]; omega⟩
          | give hv' hu he hk =>
            rw [hv] at hv'; cases hv'
            rw [hu] at hR
            subst he
            cases hv2 : rc.view v with
            | miss v' h' => simp [hv2] at hR
            | hit o' h' =>
              simp only [hv2, Option.map_eq_some_iff] at hR
              obtain ⟨⟨cs₁, y₁⟩, hR, hR'⟩ := hR
              cases hR'
              cases o' <;> simp only [chanRule] at hR <;> first | cases hR | skip
              simp only [hbuf] at hR
              split at hR <;> cases hR
              exact ⟨_, 0, buf.length + 1, go (hk _) nofun, nofun, fun _ => rfl, ⟨buf ++ [()], by simp [hlt], by simp⟩, by simp [Duty.count]; omega⟩
        · cases hm
  · next i j =>
    split at hm
    · next hlo =>
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hlo
      have hn : a = .nothing := ha.over (fun h => by simp [hfin (hdue h)]) hlo.2
      subst hn
      cases hfs : f.fins with
      | nil => simp only [hfs] at hm; cases hm
      | cons z zs =>
        simp only [hfs] at hm; cases hm
        rw [hfs] at hb
        cases hb with
        | @cons a' _ _ b' h1 h2 h3 =>
          refine ⟨_, a'.count + 0, n, ⟨⟨.nothing, _, ha, h3, rfl, nofun, fun _ => rfl⟩, hfin, fun h => by rw [show f.ended = true from h] at hlo; cases hlo.1⟩,
            ?_, nofun, hw, by simp [Duty.count]; omega⟩
          intro j g hg; cases hg
          exact ⟨⟨_, _, h2, .nil, rfl, fun _ => rfl, nofun⟩, fun _ => rfl, nofun⟩
    · cases hm
  · next i =>
    split at hm
    · next hlo =>
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hlo
      have hn : a = .nothing := ha.over (fun h => by simp [hfin (hdue h)]) hlo.1.2
      subst hn
      cases hm
      exact ⟨_, 0, n, ⟨⟨.nothing, _, ha, hb, rfl, nofun, fun _ => rfl⟩, hfin, fun _ => ⟨rfl, List.isEmpty_iff.1 hlo.2⟩⟩, nofun, fun _ => rfl, hw, by simp [Duty.count]⟩
    · cases hm

/-! ## A whole run -/

/-- The permits that the fibers `ids` hold together. -/
def total (held : Nat → Nat) (ids : List Nat) : Nat := (ids.map held).sum

theorem total_set {held : Nat → Nat} {i d : Nat} : ∀ {ids : List Nat}, ids.Nodup → i ∈ ids →
    total (fun n => if n = i then d else held n) ids + held i = total held ids + d
  | [], _, h => nomatch h
  | j :: ids, hn, h => by
    obtain ⟨h1, h2⟩ := List.nodup_cons.1 hn
    simp only [total, List.map_cons, List.sum_cons]
    by_cases hj : j = i
    · subst hj
      have : ids.map (fun n => if n = j then d else held n) = ids.map held :=
        List.map_congr_left fun n hm => by rw [ite_eq_right]; rintro rfl; exact h1 hm
      rw [this]; simp only [ite_true]; omega
    · have := total_set (held := held) (d := d) h2 ((List.mem_cons.1 h).resolve_left (Ne.symm hj))
      simp only [total] at this
      simp only [hj, ite_false]; omega

theorem total_new {held : Nat → Nat} {i d : Nat} {ids : List Nat} (h : i ∉ ids) :
    total (fun n => if n = i then d else held n) (i :: ids) = d + total held ids := by
  have : ids.map (fun n => if n = i then d else held n) = ids.map held :=
    List.map_congr_left fun n hm => by rw [ite_eq_right]; rintro rfl; exact h hm
  simp [total, this]

/-- **The books of a semaphore** with `k` permits: `held n` are those of fiber `n`, and
with the free ones they add up to `k`. -/
structure Books [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {W : Type} (c k : Nat)
    (t : State es α (List (List Unit × Option Nat) × W)) (held : Nat → Nat) : Prop where
  fibers : ∀ n g, t.fibers n = some g → Holds (es₁ := es₁) (es₂ := es₂) c g (held n)
  known  : ∀ n, n ∈ t.tree.map (·.1) ↔ ∃ g, t.fibers n = some g
  once   : (t.tree.map (·.1)).Nodup
  free   : ∃ n, Free c t.world n ∧ n + total held (t.tree.map (·.1)) = k

theorem Holds.mark [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {c d : Nat} {g : Fiber es α}
    (h : Holds (es₁ := es₁) (es₂ := es₂) c g d) (x : Stop) : Holds (es₁ := es₁) (es₂ := es₂) c (g.mark x) d := by
  rcases mark_eq g x with hk | ⟨hf, -, -, hk⟩
  · rw [hk]; exact h
  · rw [hk]; exact ⟨h.owes, (fun hc => by rw [show g.final = true from hc] at hf; cases hf), h.ended⟩

theorem step_books [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] {R : Rules es₂} {c k : Nat}
    {t t' : State es α (List (List Unit × Option Nat) × R.World)} {e : Event es₁} {held : Nat → Nat}
    (h : step (Rules.chans Unit R) t e = some t') (hb : Books (es₁ := es₁) (es₂ := es₂) c k t held) :
    ∃ held', Books (es₁ := es₁) (es₂ := es₂) c k t' held' := by
  obtain ⟨f, m, t₁, hf, -, hm, he, rfl⟩ := step_cases h
  obtain ⟨n, hfree, hsum⟩ := hb.free
  obtain ⟨d', d'', n', h1, h2, h3, h4, h5⟩ := move_holds hm (hb.fibers _ _ hf) hfree
  have hmem := (hb.known e.who).2 ⟨f, hf⟩
  have hset := total_set (held := held) (d := d') hb.once hmem
  -- Without the marks of an interruption.
  obtain ⟨held', hb'⟩ : ∃ held', Books (es₁ := es₁) (es₂ := es₂) c k t₁ held' := by
    unfold State.enter at he
    split at he
    · next hc =>
      cases he
      have := h3 hc
      refine ⟨fun n => if n = e.who then d' else held n, fun n g hg => ?_, fun n => ?_, hb.once, n', h4, ?_⟩
      · simp only at hg ⊢
        split at hg
        · next hn => cases hg; simpa [hn] using h1
        · next hn => simpa [hn] using hb.fibers n g hg
      · refine (hb.known n).trans ⟨fun ⟨g, hg⟩ => ?_, fun ⟨g, hg⟩ => ?_⟩
        · by_cases hn : n = e.who <;> simp [hn, hg]
        · by_cases hn : n = e.who
          · exact ⟨f, hn ▸ hf⟩
          · simp only [hn, ite_false] at hg; exact ⟨g, hg⟩
      · show n' + total _ (t.tree.map (·.1)) = k
        omega
    · next j g₁ hc =>
      split at he
      · cases he
      · next hj =>
        cases he
        have hje : j ≠ e.who := fun hje => by simp [hje] at hj
        simp only [hje, ite_false] at hj
        have hnew : j ∉ t.tree.map (·.1) := fun hm => by
          obtain ⟨g, hg⟩ := (hb.known j).1 hm
          rw [hj] at hg; cases hg
        refine ⟨fun n => if n = j then d'' else if n = e.who then d' else held n, fun n g hg => ?_, fun n => ?_, ?_, n', h4, ?_⟩
        · simp only at hg ⊢
          split at hg
          · next hn => cases hg; simpa [hn] using h2 _ _ hc
          · next hnj =>
            simp only [hnj, ite_false]
            split at hg
            · next hn => cases hg; simpa [hn] using h1
            · next hn => simpa [hn] using hb.fibers n g hg
        · simp only [List.map_cons, List.mem_cons]
          rw [hb.known n]
          by_cases hn : n = j
          · simp [hn]
          · by_cases hn' : n = e.who <;> simp [hn, hn', hf, hje.symm]
        · simp only [List.map_cons, List.nodup_cons]; exact ⟨hnew, hb.once⟩
        · have := total_new (held := fun n => if n = e.who then d' else held n) (d := d'') hnew
          show n' + total _ (j :: t.tree.map (·.1)) = k
          rw [this]; omega
  refine ⟨held', fun n g hg => ?_, fun n => ?_, ?_, ?_⟩
  · rcases stopping_fibers t₁ e n with hs | ⟨i, ids, x, -, -, hs⟩
    · rw [hs] at hg; exact hb'.fibers n g hg
    · rw [hs, Option.map_eq_some_iff] at hg
      obtain ⟨g, hg, rfl⟩ := hg
      exact (hb'.fibers n g hg).mark _
  · have ht : (t₁.stopping e).tree = t₁.tree := by unfold State.stopping; split <;> rfl
    rw [ht, hb'.known n]
    rcases stopping_fibers t₁ e n with hs | ⟨i, ids, x, -, -, hs⟩ <;> rw [hs]
    simp only [Option.map_eq_some_iff]
    exact ⟨fun ⟨g, hg⟩ => ⟨_, g, hg, rfl⟩, fun ⟨_, g, hg, _⟩ => ⟨g, hg⟩⟩
  · have ht : (t₁.stopping e).tree = t₁.tree := by unfold State.stopping; split <;> rfl
    rw [ht]; exact hb'.once
  · have ht : (t₁.stopping e).tree = t₁.tree ∧ (t₁.stopping e).world = t₁.world := by unfold State.stopping; split <;> exact ⟨rfl, rfl⟩
    rw [ht.1, ht.2]; exact hb'.free

theorem run_books [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {R : Rules es₂} {c k : Nat} (tr : List (Event es₁)) :
    ∀ {t t' : State es α (List (List Unit × Option Nat) × R.World)} {held : Nat → Nat}, run (Rules.chans Unit R) t tr = some t' →
      Books (es₁ := es₁) (es₂ := es₂) c k t held → ∃ held', Books (es₁ := es₁) (es₂ := es₂) c k t' held' := by
  induction tr with
  | nil => intro t t' held h hb; cases h; exact ⟨held, hb⟩
  | cons e tr ih =>
    intro t t' held h hb
    obtain ⟨t₁, h1, h2⟩ := run_cons h
    obtain ⟨_, hb₁⟩ := step_books h1 hb
    exact ih h2 hb₁

/-! ## Making the semaphore -/

/-- A row in which the operations on channels are the ones that `Chan.run` handles. -/
class Channels (es : List Sig) {es₁ es₂ : List Sig} [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂]
    [mc : Member (Chan Unit) es] : Prop where
  sees : ∀ o, ∃ u₁ h₁ h₂, ra.view (mc.inj o) = .miss u₁ h₁ ∧ rc.view u₁ = .hit o h₂

instance {es₁ es₂ : List Sig} [rc : Remove (Chan Unit) es₁ es₂] : Channels (Async :: es₁) where
  sees o := ⟨rc.inj o, rfl, rc.inj_ret o, rfl, rc.view_inj o⟩

/-- Put `n` permits on the channel, and go on with `x`. -/
def fill [Member (Chan Unit) es] (c : ChanId Unit) : Nat → Pending es α → Pending es α
  | 0, x => x
  | n + 1, x => (Chan.send c ()).bind fun _ => fill c n x

theorem make_fill [Member (Chan Unit) es] (k : Nat) (p : Semaphore → Pending es α) :
    (Semaphore.make k).bind p = (Chan.make (τ := Unit)).bind fun c => fill c k (p ⟨c⟩) := by
  have loop : ∀ (c : ChanId Unit) (n i : Nat) (q : Pending es α),
      (forIn (m := Pending es) (List.range' i n) PUnit.unit fun _ _ => (Chan.send c ()).bind fun _ => .pure (.yield PUnit.unit)).bind (fun _ => q) =
        fill c n q := by
    intro c n
    induction n with
    | zero => intro i q; rfl
    | succ n ih =>
      intro i q
      rw [List.range'_succ, List.forIn_cons]
      show (Pending.bind (Pending.bind _ _) _).bind _ = _
      simp only [Pending.bind_assoc, Pending.pure_bind, fill]
      congr 1; funext _
      exact ih _ q
  unfold Semaphore.make
  show Pending.bind (Pending.bind _ _) _ = _
  rw [Pending.bind_assoc]
  congr 1; funext c
  show Pending.bind (Pending.bind _ _) _ = _
  rw [Pending.bind_assoc, Std.Legacy.Range.forIn_eq_forIn_range']
  rw [show ([0:k] : Std.Legacy.Range).size = k by simp [Std.Legacy.Range.size]]
  exact loop c k 0 (p ⟨c⟩)

/-- A state in which only the main fiber was started, and has `x` left. -/
def solo {W : Type} (x : Pending es α) (w : W) : State es α W :=
  { fibers := fun n => if n = 0 then some { parent := 0, under := 0, comp := x } else none, tree := [(0, 0)], world := w }

/-- There, only the main fiber can do anything. -/
theorem step_solo [ra : Remove Async es es₁] {R : Rules es₁} {u : Union es} {k : Union.Ret es u → Pending es α} {u₁ : Union es₁}
    {h₁ : Union.Ret es u = Union.Ret es₁ u₁} (hv : ra.view u = .miss u₁ h₁) {w : R.World} {e : Event es₁} {t : State es α R.World}
    (h : step R (solo (.suspend u k) w) e = some t) :
    ∃ v x w' y, R.step w 0 u₁ v x = some (w', y) ∧ t = solo (k (cast h₁.symm y)) w' := by
  obtain ⟨f, m, t₁, hf, -, hm, he, rfl⟩ := step_cases h
  simp only [solo] at hf
  split at hf
  · next hw =>
    cases hf
    cases e with
    | op i o x => simp [Fiber.move, hv] at hm
    | finalize i j => simp [Fiber.move, Fiber.over, Async.over, hv] at hm
    | ended i => simp [Fiber.move, Fiber.over, Async.over, hv] at hm
    | other i v x =>
      have hw : i = 0 := hw
      subst hw
      simp only [Fiber.move, hv, Fiber.may, Bool.not_false, Bool.and_self] at hm
      simp only [solo, Bool.true_and, Bool.or_eq_true, bne_iff_ne, ne_eq, reduceCtorEq, not_false_eq_true, or_true, ite_true,
        Option.map_eq_some_iff] at hm
      obtain ⟨⟨w', y⟩, hR, rfl⟩ := hm
      refine ⟨v, x, w', y, hR, ?_⟩
      cases he
      simp only [State.stopping, solo, State.mk.injEq, and_true]
      funext n
      by_cases hn : n = 0 <;> simp [hn, Event.who, Fiber.tick]
  · cases hf

/-- `x` is a program that begins by making a semaphore of `k` permits. At a moment of its
run either it is still being made, by the main fiber alone, or its books are right. -/
theorem permits_kept [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] [mc : Member (Chan Unit) es] [hs : Channels es]
    {R : Rules es₂} {k : Nat} {p : Semaphore → Pending es α} (hp : Keeps (es₁ := es₁) (es₂ := es₂) 0 (p ⟨⟨0⟩⟩)) {tr : List (Event es₁)}
    {t : State es α (List (List Unit × Option Nat) × R.World)} (h : replay (Rules.chans Unit R) ((Semaphore.make k).bind p) tr = some t) :
    (∃ (u : Union es) (k' : Union.Ret es u → Pending es α) (o : ChanOp Unit) (w : _), u = mc.inj o ∧ t = solo (.suspend u k') w) ∨
      ∃ held, Books (es₁ := es₁) (es₂ := es₂) 0 k t held := by
  rw [make_fill] at h
  -- From the first permit on.
  have filling : ∀ (n : Nat) (buf : List Unit) (w : R.World) (tr : List (Event es₁)), buf.length + n = k →
      run (Rules.chans Unit R) (solo (fill ⟨0⟩ n (p ⟨⟨0⟩⟩)) ([(buf, none)], w)) tr = some t →
      (∃ (u : Union es) (k' : Union.Ret es u → Pending es α) (o : ChanOp Unit) (w : _), u = mc.inj o ∧ t = solo (.suspend u k') w) ∨
        ∃ held, Books (es₁ := es₁) (es₂ := es₂) 0 k t held := by
    intro n
    induction n with
    | zero =>
      intro buf w tr hk h
      right
      refine run_books (held := fun _ => 0) tr h ⟨fun n g hg => ?_, fun n => ?_, by simp [solo], buf.length, ⟨buf, rfl, rfl⟩, by simp [solo, total]; omega⟩
      · simp only [solo] at hg
        split at hg
        · cases hg; exact ⟨⟨.nothing, 0, hp, .nil, rfl, nofun, nofun⟩, nofun, nofun⟩
        · cases hg
      · by_cases hn : n = 0 <;> simp [solo, hn]
    | succ n ih =>
      intro buf w tr hk h
      cases tr with
      | nil => cases h; exact .inl ⟨_, _, .send ⟨0⟩ (), _, rfl, rfl⟩
      | cons e tr =>
        obtain ⟨t₁, h1, h2⟩ := run_cons h
        obtain ⟨u₁, h₁, h₂, hv, hv'⟩ := hs.sees (.send ⟨0⟩ ())
        obtain ⟨v, x, w', y, hR, rfl⟩ := step_solo hv h1
        simp only [Rules.chans, hv'] at hR
        cases hv2 : rc.view v with
        | miss v' h' => simp [hv2] at hR
        | hit o' h' =>
          simp only [hv2, Option.map_eq_some_iff] at hR
          obtain ⟨⟨cs₁, y₁⟩, hR, hR'⟩ := hR
          cases hR'
          cases o' <;> simp only [chanRule] at hR <;> first | cases hR | skip
          simp only [List.getElem?_cons_zero] at hR
          split at hR <;> cases hR
          exact ih (buf ++ [()]) w tr (by simp; omega) h2
  cases tr with
  | nil => cases h; exact .inl ⟨_, _, .make, _, rfl, rfl⟩
  | cons e tr =>
    obtain ⟨t₁, h1, h2⟩ := run_cons h
    obtain ⟨u₁, h₁, h₂, hv, hv'⟩ := hs.sees .make
    have h3 : step (Rules.chans Unit R) (solo (.suspend (mc.inj .make) fun x => fill (cast (mc.ret .make) x) k (p ⟨cast (mc.ret .make) x⟩))
      ([], R.init)) e = some t₁ := h1
    clear h1
    obtain ⟨v, x, w', y, hR, rfl⟩ := step_solo hv h3
    simp only [Rules.chans, hv'] at hR
    cases hv2 : rc.view v with
    | miss v' h' => simp [hv2] at hR
    | hit o' h' =>
      simp only [hv2, Option.map_eq_some_iff] at hR
      obtain ⟨⟨cs₁, y₁⟩, hR, hR'⟩ := hR
      cases hR'
      cases o' <;> simp only [chanRule] at hR <;> first | cases hR | skip
      split at hR <;> cases hR
      next hy =>
      refine filling k [] R.init tr (by simp) ?_
      have : (cast h' x : ChanId Unit) = ⟨0⟩ := by
        generalize (cast h' x : ChanId Unit) = z at hy ⊢
        cases z; simpa using hy
      simp only [cast_cast, cast_eq, this] at h2
      exact h2

/-! ## What follows -/

theorem Owes.unique [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] {c : Nat} {a b : Duty} {x : Pending es α}
    (h : Owes (es₁ := es₁) (es₂ := es₂) c a x) (h' : Owes (es₁ := es₁) (es₂ := es₂) c b x) : a = b := by
  induction h generalizing b with
  | pure a => cases h'; rfl
  | guard hv _ _ _ ih =>
    cases h' with
    | hold hv' _ h3 => rw [hv] at hv'; cases hv'; cases ih h3
    | _ => first | rfl | simp_all
  | hold hv _ _ _ ih =>
    cases h' with
    | guard hv' _ h3 => rw [hv] at hv'; cases hv'; cases ih h3
    | _ => first | rfl | simp_all
  | give hv hu he =>
    cases h' with
    | other hv' hu' | take hv' hu' => rw [hv] at hv'; cases hv'; rw [hu] at hu'; cases hu'
    | chan hv' hu' ha' => rw [hv] at hv'; cases hv'; rw [hu] at hu'; cases hu'; exact absurd he ha'
    | _ => first | rfl | simp_all
  | async => cases h' <;> first | rfl | simp_all
  | other hv hu | take hv hu =>
    cases h' with
    | give hv' hu' => rw [hv] at hv'; cases hv'; rw [hu] at hu'; cases hu'
    | _ => first | rfl | simp_all
  | chan hv hu ha =>
    cases h' with
    | give hv' hu' he' => rw [hv] at hv'; cases hv'; rw [hu] at hu'; cases hu'; exact absurd he' ha
    | _ => first | rfl | simp_all

theorem Owed.unique [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {c d d' : Nat} {xs : List (Pending es α)}
    (h : Owed (es₁ := es₁) (es₂ := es₂) c xs d) (h' : Owed (es₁ := es₁) (es₂ := es₂) c xs d') : d = d' := by
  induction h generalizing d' with
  | nil => cases h'; rfl
  | cons _ h1 _ ih => cases h' with | cons _ h2 h3 => rw [h1.unique h2, ih h3]

theorem Holds.unique [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {c d d' : Nat} {g : Fiber es α}
    (h : Holds (es₁ := es₁) (es₂ := es₂) c g d) (h' : Holds (es₁ := es₁) (es₂ := es₂) c g d') : d = d' := by
  obtain ⟨a, b, h1, h2, rfl, -⟩ := h.owes
  obtain ⟨a', b', h3, h4, rfl, -⟩ := h'.owes
  rw [h1.unique h3, h2.unique h4]

/-- A fiber that has registered the return of a permit, as `withPermit` does before its
computation starts, holds one. -/
theorem Holds.pos [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {c d : Nat} {g : Fiber es α}
    (h : Holds (es₁ := es₁) (es₂ := es₂) c g d) {z : Pending es α} (hz : z ∈ g.fins) (hd : Owes (es₁ := es₁) (es₂ := es₂) c .due z) : 0 < d := by
  obtain ⟨a, b, -, h1, rfl, -⟩ := h.owes
  clear h
  suffices 0 < b by omega
  generalize g.fins = zs at hz h1
  induction h1 with
  | nil => cases hz
  | cons _ h2 _ ih =>
    rcases List.mem_cons.1 hz with rfl | hz
    · rw [h2.unique hd]; simp only [Duty.count]; omega
    · have := ih hz; omega

/-- Fiber `n` is inside `withPermit`: it holds a permit. -/
def Inside [Remove Async es es₁] [Remove (Chan Unit) es₁ es₂] {W : Type} (c : Nat) (t : State es α W) (n : Nat) : Prop :=
  ∃ g d, t.fibers n = some g ∧ Holds (es₁ := es₁) (es₂ := es₂) c g d ∧ 0 < d

theorem length_le_total {held : Nat → Nat} {ids : List Nat} : ∀ {ns : List Nat}, ns.Nodup → (∀ n ∈ ns, n ∈ ids ∧ 0 < held n) →
    ns.length ≤ total held ids := by
  induction ids with
  | nil => intro ns _ h; cases ns with | nil => simp | cons n _ => exact absurd (h n List.mem_cons_self).1 (by simp)
  | cons i ids ih =>
    intro ns hn h
    have h1 := ih (hn.erase i) fun n hm => by
      have hne := (List.Nodup.mem_erase_iff hn).1 hm
      have := h n hne.2
      exact ⟨(List.mem_cons.1 this.1).resolve_left hne.1, this.2⟩
    simp only [total, List.map_cons, List.sum_cons] at h1 ⊢
    by_cases hi : i ∈ ns
    · have := (h i hi).2
      rw [List.length_erase_of_mem hi] at h1
      omega
    · rw [List.erase_of_not_mem hi] at h1; omega

/-- **A semaphore of `k` permits never has more than `k` fibers inside**, on any schedule
and whatever is interrupted. -/
theorem permits_bound [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] [mc : Member (Chan Unit) es] [hs : Channels es]
    {R : Rules es₂} {k : Nat} {p : Semaphore → Pending es α} (hp : Keeps (es₁ := es₁) (es₂ := es₂) 0 (p ⟨⟨0⟩⟩)) {tr : List (Event es₁)}
    {t : State es α (List (List Unit × Option Nat) × R.World)} (h : replay (Rules.chans Unit R) ((Semaphore.make k).bind p) tr = some t)
    {ns : List Nat} (hn : ns.Nodup) (hi : ∀ n ∈ ns, Inside (es₁ := es₁) (es₂ := es₂) 0 t n) : ns.length ≤ k := by
  rcases permits_kept hp h with ⟨u, k', o, w, rfl, rfl⟩ | ⟨held, hb⟩
  · -- The main fiber is making it: it holds none.
    cases ns with
    | nil => exact Nat.zero_le _
    | cons n ns =>
      exfalso
      obtain ⟨g, d, hg, ⟨⟨a, b, h1, h2, rfl, h3, -⟩, -, -⟩, hd⟩ := hi n List.mem_cons_self
      simp only [solo] at hg
      split at hg
      · cases hg
        cases h2
        cases a with
        | nothing => simp [Duty.count] at hd
        | due => cases h3 rfl
        | held =>
          obtain ⟨u₁, h₁, h₂, hv, -⟩ := hs.sees o
          cases h1 with
          | hold hv' => rw [hv] at hv'; cases hv'
      · cases hg
  · obtain ⟨m, -, hm⟩ := hb.free
    have := length_le_total (held := held) hn (ids := t.tree.map (·.1)) fun n hm => by
      obtain ⟨g, d, hg, hd, hpos⟩ := hi n hm
      exact ⟨(hb.known n).2 ⟨g, hg⟩, by rw [(hb.fibers n g hg).unique hd]; exact hpos⟩
    omega

/-- **No permit is lost**, nor made up: when every fiber has ended, all `k` are free. -/
theorem permits_back [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] [mc : Member (Chan Unit) es] [hs : Channels es]
    {R : Rules es₂} {k : Nat} {p : Semaphore → Pending es α} (hp : Keeps (es₁ := es₁) (es₂ := es₂) 0 (p ⟨⟨0⟩⟩)) {tr : List (Event es₁)}
    {t : State es α (List (List Unit × Option Nat) × R.World)} (h : replay (Rules.chans Unit R) ((Semaphore.make k).bind p) tr = some t)
    (hc : t.complete = true) : Free 0 t.world k := by
  rcases permits_kept hp h with ⟨u, k', o, w, rfl, rfl⟩ | ⟨held, hb⟩
  · simp [State.complete, solo, State.gone] at hc
  · obtain ⟨n, h1, h2⟩ := hb.free
    have : total held (t.tree.map (·.1)) = 0 := by
      unfold total
      rw [List.sum_eq_zero_iff_forall_eq_nat]
      intro d hd
      obtain ⟨i, hi, rfl⟩ := List.mem_map.1 hd
      obtain ⟨g, hg⟩ := (hb.known i).1 hi
      have hgone : g.ended = true := by
        obtain ⟨⟨_, q⟩, hq, rfl⟩ := List.mem_map.1 hi
        have := List.all_eq_true.1 hc _ hq
        simpa [State.gone, hg] using this
      obtain ⟨⟨a, b, -, h4, h5, -, h6⟩, -, h7⟩ := hb.fibers i g hg
      obtain ⟨h8, h9⟩ := h7 hgone
      rw [h9] at h4
      cases h4
      rw [h5, h6 h8]; rfl
    rw [this] at h2
    exact (Nat.add_zero n ▸ h2) ▸ h1

/-! ## Which programs keep to the rule -/

section Rules
variable [ra : Remove Async es es₁] [rc : Remove (Chan Unit) es₁ es₂] {c : Nat}

/-- Effect `e` is neither `Async` nor the semaphores' channels. -/
class Apart (e : Sig) (es : List Sig) {es₁ es₂ : List Sig} [m : Member e es] [ra : Remove Async es es₁]
    [rc : Remove (Chan Unit) es₁ es₂] : Prop where
  apart : ∀ o, ∃ u₁ h₁ u₂ h₂, ra.view (m.inj o) = .miss u₁ h₁ ∧ rc.view u₁ = .miss u₂ h₂

theorem Owes.bind {a : Duty} {x : Pending es α} {f : α → Pending es β} (hx : Owes (es₁ := es₁) (es₂ := es₂) c a x)
    (hf : ∀ b, Keeps (es₁ := es₁) (es₂ := es₂) c (f b)) : Owes (es₁ := es₁) (es₂ := es₂) c a (x.bind f) := by
  induction hx with
  | pure a => exact hf a
  | async h1 h2 _ ih => exact .async h1 h2 ih
  | guard h1 _ _ ih1 ih2 => exact .guard h1 ih1 ih2
  | other h1 h2 _ ih => exact .other h1 h2 ih
  | chan h1 h2 h3 _ ih => exact .chan h1 h2 h3 ih
  | take h1 h2 h3 _ ih => exact .take h1 h2 h3 ih
  | hold h1 _ _ ih1 ih2 => exact .hold h1 ih1 ih2
  | give h1 h2 h3 _ ih => exact .give h1 h2 h3 ih

theorem Keeps.pure (a : α) : Keeps (es₁ := es₁) (es₂ := es₂) c (.pure a : Pending es α) := Owes.pure a

theorem Keeps.bind {x : Pending es α} {f : α → Pending es β} (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x)
    (hf : ∀ b, Keeps (es₁ := es₁) (es₂ := es₂) c (f b)) : Keeps (es₁ := es₁) (es₂ := es₂) c (x.bind f) := Owes.bind hx hf

/-- Any operation of `Async` but `guard`, which `ensuring` performs. -/
theorem Keeps.async {o : AsyncOp} (h : o ≠ .guard) : Keeps (es₁ := es₁) (es₂ := es₂) c (send Async o : Pending es _) :=
  Owes.async (ra.view_inj o) h fun _ => Owes.pure _

theorem Keeps.done : Keeps (es₁ := es₁) (es₂ := es₂) c (Async.done : Pending es α) := (Keeps.async (o := .done) nofun).bind fun x => nomatch x

/-- Any operation of another effect. -/
theorem Keeps.send {e : Sig} [Member e es] [h : Apart e es (es₁ := es₁) (es₂ := es₂)] (o : e.Op) :
    Keeps (es₁ := es₁) (es₂ := es₂) c (send e o : Pending es _) := by
  obtain ⟨_, _, _, _, h1, h2⟩ := h.apart o
  exact Owes.other h1 h2 fun _ => Owes.pure _

/-- An operation on another channel. -/
theorem Keeps.channel [mc : Member (Chan Unit) es] [h : Channels es (es₁ := es₁) (es₂ := es₂)] {o : ChanOp Unit} (ha : away c o) :
    Keeps (es₁ := es₁) (es₂ := es₂) c (Ele.send (Chan Unit) o : Pending es _) := by
  obtain ⟨_, _, _, h1, h2⟩ := h.sees o
  exact Owes.chan h1 h2 ha fun _ _ => Owes.pure _

theorem Keeps.fork {x : Pending es Unit} (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) : Keeps (es₁ := es₁) (es₂ := es₂) c (Async.fork x) :=
  (Keeps.async (o := .fork) nofun).bind fun
    | false => Keeps.pure _
    | true => hx.bind fun _ => Keeps.done

theorem Keeps.forkWith {x : Nat → Pending es Unit} (hx : ∀ i, Keeps (es₁ := es₁) (es₂ := es₂) c (x i)) :
    Keeps (es₁ := es₁) (es₂ := es₂) c (Async.forkWith x) :=
  (Keeps.async (o := .spawn) nofun).bind fun
    | (false, _) => Keeps.pure _
    | (true, i) => (hx i).bind fun _ => Keeps.done

theorem Keeps.ensuring {fin : Pending es Unit} {x : Pending es α} (hfin : Keeps (es₁ := es₁) (es₂ := es₂) c fin)
    (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) : Keeps (es₁ := es₁) (es₂ := es₂) c (Async.ensuring fin x) := by
  refine Owes.guard (ra.view_inj .guard) ?_ ?_
  · simp only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false]
    exact hx.bind fun _ => (Keeps.async (o := .release) nofun).bind fun id => (Keeps.async (o := .join [id]) nofun).bind fun _ => Keeps.pure _
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    exact hfin.bind fun _ => Keeps.done

/-- **The semaphore's own use of its channel.** -/
theorem Keeps.withPermit [mc : Member (Chan Unit) es] [h : Channels es (es₁ := es₁) (es₂ := es₂)] {s : Semaphore} (hs : s.chan.id = c)
    {x : Pending es α} (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) : Keeps (es₁ := es₁) (es₂ := es₂) c (s.withPermit x) := by
  obtain ⟨_, _, _, h1, h2⟩ := h.sees (.recv s.chan)
  refine Owes.take h1 h2 hs fun _ => Owes.hold (ra.view_inj .guard) ?_ ?_
  · simp only [cast_cast, cast_eq, Pending.pure_bind, Bool.false_eq_true, ite_false]
    exact hx.bind fun _ => (Keeps.async (o := .release) nofun).bind fun id => (Keeps.async (o := .join [id]) nofun).bind fun _ => Keeps.pure _
  · simp only [cast_cast, cast_eq, Pending.pure_bind, ite_true]
    obtain ⟨_, _, _, h3, h4⟩ := h.sees (.send s.chan ())
    exact Owes.give h3 h4 hs fun _ => Keeps.done

/-- With a semaphore on another channel. -/
theorem Keeps.other_permit [mc : Member (Chan Unit) es] [h : Channels es (es₁ := es₁) (es₂ := es₂)] {s : Semaphore} (hs : s.chan.id ≠ c)
    {x : Pending es α} (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) : Keeps (es₁ := es₁) (es₂ := es₂) c (s.withPermit x) :=
  (Keeps.channel (o := .recv s.chan) hs).bind fun _ => Keeps.ensuring (Keeps.channel (o := .send s.chan ()) hs) hx

/-- Putting an operation back into the row undoes taking the effect out. -/
class Embeds (e : Sig) (es : List Sig) {es' : List Sig} [r : Remove e es es'] : Prop where
  embed_view : ∀ u u' h, r.view u = .miss u' h → r.embed u' = u

instance {e : Sig} {es : List Sig} : Embeds e (e :: es) where
  embed_view u u' h hv := by cases u <;> cases hv; rfl

instance {e e' : Sig} {es es' : List Sig} [r : Remove e es es'] [he : Embeds e es] : Embeds e (e' :: es) where
  embed_view u u' h hv := by
    cases u with
    | inl o => cases hv; rfl
    | inr u =>
      simp only [Remove.view] at hv
      cases hu : r.view u with
      | hit o h => simp [hu] at hv
      | miss v h => simp only [hu] at hv; cases hv; exact congrArg Sum.inr (he.embed_view _ _ _ hu)

/-- Catching the failures of a program changes no operation, and leaves nothing to do
after a failure. -/
theorem catch_suspend {ε : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [he : Embeds (Abort ε) es] (u : Union es)
    (k : Union.Ret es u → Pending es α) :
    (Union.Ret es u = Empty ∧ ∃ y, Pending.weaken (r := r) (Abort.run ε (.suspend u k)) = .pure y) ∨
      Pending.weaken (r := r) (Abort.run ε (.suspend u k)) = .suspend u fun y => Pending.weaken (r := r) (Abort.run ε (k y)) := by
  cases hv : r.view u with
  | hit o h =>
    left
    refine ⟨h, ?_⟩
    simp only [Abort.run, Pending.handle, hv]
    exact ⟨_, rfl⟩
  | miss u' h =>
    right
    simp only [Abort.run, Pending.handle, hv, Pending.weaken]
    have e := he.embed_view u u' h hv
    subst e
    simp only [cast_cast, cast_eq]

theorem Owes.catch {ε : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [he : Embeds (Abort ε) es] {a : Duty} {x : Pending es α}
    (hx : Owes (es₁ := es₁) (es₂ := es₂) c a x) :
    Owes (es₁ := es₁) (es₂ := es₂) c a (Pending.weaken (r := r) (Abort.run ε x)) := by
  induction hx with
  | pure a => exact .pure _
  | @async u k _ _ h1 h2 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .async h1 h2 ih
  | @guard u k _ h1 _ _ ih1 ih2 =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .guard h1 ih1 ih2
  | @other u k _ _ _ _ h1 h2 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .other h1 h2 ih
  | @chan u k _ _ _ _ h1 h2 h3 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .chan h1 h2 h3 ih
  | @take u k _ _ _ _ h1 h2 h3 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨-, _, h⟩ | h <;> rw [h]
    · exact .pure _
    · exact .take h1 h2 h3 ih
  | @hold u k h0 h1 _ _ ih1 ih2 =>
    rcases catch_suspend (ε := ε) u k with ⟨h, -⟩ | h
    · exact (cast (h0.symm.trans h) true).elim
    · rw [h]; exact .hold h1 ih1 ih2
  | @give u k _ h4 _ _ h5 h1 h2 h3 _ ih =>
    rcases catch_suspend (ε := ε) u k with ⟨h, -⟩ | h
    · exact (cast ((h4.trans h5).symm.trans h) ()).elim
    · rw [h]; exact .give h1 h2 h3 ih

theorem Keeps.tryCatch {ε : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [he : Embeds (Abort ε) es] {x : Pending es α}
    {f : ε → Pending es α} (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) (hf : ∀ e, Keeps (es₁ := es₁) (es₂ := es₂) c (f e)) :
    Keeps (es₁ := es₁) (es₂ := es₂) c (Abort.tryCatch x f) :=
  Owes.bind (Owes.catch hx) fun
    | .ok _ => Keeps.pure _
    | .error e => hf e

/-- A timeout inside a permit, or a permit inside a timeout. -/
theorem Keeps.timeout {ε τ : Type} {es' : List Sig} [r : Remove (Abort ε) es es'] [he : Embeds (Abort ε) es]
    [ms : Member (Slots (Except ε τ)) es] [Apart (Slots (Except ε τ)) es (es₁ := es₁) (es₂ := es₂)]
    [Apart (Abort ε) es (es₁ := es₁) (es₂ := es₂)] {ms : Nat} {x : Pending es τ}
    (hx : Keeps (es₁ := es₁) (es₂ := es₂) c x) : Keeps (es₁ := es₁) (es₂ := es₂) c (Async.timeout ε ms x) := by
  refine Keeps.bind (Keeps.forkWith fun me => ?_) fun body => Keeps.bind (Keeps.forkWith fun _ => ?_) fun timer => ?_
  · exact Keeps.bind (Keeps.tryCatch (hx.bind fun _ => Keeps.pure _) fun _ => Keeps.pure _) fun _ => Keeps.send _
  · exact Keeps.bind (Keeps.async nofun) fun _ => Keeps.bind (Keeps.async nofun) fun _ => Keeps.async nofun
  · refine Keeps.bind (Keeps.async nofun) fun _ => Keeps.bind (Keeps.async nofun) fun _ => Keeps.bind (Keeps.send _) fun slots =>
      Keeps.bind (Keeps.send _) fun _ => ?_
    split
    · next r _ =>
      cases r with
      | ok v => exact Keeps.pure _
      | error e => exact Keeps.bind (Keeps.bind (Keeps.send _) fun x => nomatch x) fun _ => Keeps.pure _
    · exact Keeps.pure _

end Rules

/-! ## An example

`n` workers share `k` permits; each does something of its own while it holds one, under a
timeout. Whatever the schedule, at most `k` are at it at once, and at the end `k` are
free. -/

namespace PermitExample

abbrev Row := [Async, Chan Unit, Slots (Except String Unit), Abort String]
abbrev Rest := [Chan Unit, Slots (Except String Unit), Abort String]
abbrev Rest' := [Slots (Except String Unit), Abort String]

instance : Apart (Slots (Except String Unit)) Row (es₁ := Rest) (es₂ := Rest') where
  apart _ := ⟨_, rfl, _, rfl, rfl, rfl⟩
instance : Apart (Abort String) Row (es₁ := Rest) (es₂ := Rest') where
  apart _ := ⟨_, rfl, _, rfl, rfl, rfl⟩

def workers (work : Nat → Pending Row Unit) (s : Semaphore) : Nat → Pending Row Unit
  | 0 => Async.awaitAll
  | n + 1 => (Async.fork ((s.withPermit (Async.timeout String 50 (work n))).bind fun _ => .pure ())).bind fun _ => workers work s n

theorem workers_keep {work : Nat → Pending Row Unit} (hw : ∀ i, Keeps (es₁ := Rest) (es₂ := Rest') 0 (work i)) :
    ∀ n, Keeps (es₁ := Rest) (es₂ := Rest') 0 (workers work ⟨⟨0⟩⟩ n)
  | 0 => Keeps.async nofun
  | n + 1 => (Keeps.fork ((Keeps.withPermit (s := ⟨⟨0⟩⟩) rfl (Keeps.timeout (hw n))).bind fun _ => Keeps.pure _)).bind fun _ => workers_keep hw n

theorem at_most_k {R : Rules Rest'} {work : Nat → Pending Row Unit} (hw : ∀ i, Keeps (es₁ := Rest) (es₂ := Rest') 0 (work i)) (k n : Nat)
    {tr : List (Event Rest)} {t : State Row Unit (List (List Unit × Option Nat) × R.World)}
    (h : replay (Rules.chans Unit R) ((Semaphore.make k).bind fun s => workers work s n) tr = some t) :
    (∀ ns : List Nat, ns.Nodup → (∀ i ∈ ns, Inside (es₁ := Rest) (es₂ := Rest') 0 t i) → ns.length ≤ k) ∧
      (t.complete = true → Free 0 t.world k) :=
  ⟨fun _ => permits_bound (workers_keep hw n) h, permits_back (workers_keep hw n) h⟩

end PermitExample

end Ele.Trace
