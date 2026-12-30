import Ele.Clock
import Ele.Log

/-!
# Keep: the loop that keeps programs running on a cluster

Containers die: the program crashes, the machine runs out of memory, someone
deletes one. `keep` looks at what runs, compares it with what should, and does
what is missing, again and again. This is the main idea of Kubernetes, small
enough here to prove things about. The cluster it works on is a real one
(`Ele.Cluster`).

A *pod* is Kubernetes's word for one running copy of a program. What is wanted
is `replicas` copies of one revision, and an update is a change of revision.

## One round

`plan` decides, from one look at the pods:

- what has ended is removed, and so are old pods that have not started yet;
- old pods that serve go only as far as more than `replicas` pods serve;
- new pods are made, up to `replicas`, while there are fewer than
  `replicas + surge` in all.

It remembers nothing between rounds, so it does not matter if the program
that runs it is killed: the next one looks again.

## What is proved

The cluster is modelled as a list of pods and `Event`s, which may come in any
order: a pod starts, crashes or vanishes *between a look and what is done
about it*, an action is lost, the loop itself is killed.

| Theorem | Says |
|---|---|
| `never_below` | if `p` pods served and at least `p` were always wanted, then at every moment `p` serve, less those that were lost: the loop itself never takes one too many, also in the middle of an update |
| `never_above` | nor are there ever more than `replicas + surge` |
| `settles` | once failures stop, it needs only so many rounds as `distance` says, and then what runs is what is wanted |
| `settled_plan` | and then it does nothing |

`keep_safe` and `keep_settles` say the same of the program `keep` itself, which
is the one that runs, against every schedule of such events.

## What the model leaves out

- There is one loop per app. Two at once could each remove a pod.
- An action either happens before the next one or never. Kubernetes could
  carry one out late, after we stopped waiting for the answer.
- A pod that is told to stop counts as gone at once, though it may take a few
  seconds to end.
- That pods do start, if nothing goes wrong, is assumed by `settles`.
-/

namespace Ele.Keep

inductive Phase where
  /-- Made, and not serving yet. -/
  | starting
  | ready
  /-- It ended, well or badly. -/
  | over
  deriving DecidableEq, Repr, Inhabited

/-- One running copy. `ι` is what tells pods apart: never used twice. -/
structure Pod (ι : Type) where
  id    : ι
  rev   : String
  phase : Phase
  deriving DecidableEq, Repr

/-- What should run. -/
structure Want where
  rev      : String
  replicas : Nat
  /-- How many more than `replicas` there may be during an update. An update
  needs one, so 0 counts as 1. -/
  surge    : Nat := 1
  deriving DecidableEq, Repr, Inhabited

/-- How many pods there may be at a time. -/
def Want.room (w : Want) : Nat := w.replicas + max w.surge 1

/-- What to do: the pods to delete, then how many to create. -/
structure Plan (ι : Type) where
  delete : List ι := []
  create : Nat := 0
  deriving DecidableEq, Repr

inductive Kind where
  | over | oldStarting | oldReady | newStarting | newReady
  deriving DecidableEq, Repr

def Kind.all : List Kind := [.over, .oldStarting, .oldReady, .newStarting, .newReady]

def Pod.kind {ι : Type} (rev : String) (p : Pod ι) : Kind :=
  match p.phase with
  | .over => .over
  | .starting => if p.rev = rev then .newStarting else .oldStarting
  | .ready => if p.rev = rev then .newReady else .oldReady

section Plan
variable {ι : Type}

def ofKind (rev : String) (pods : List (Pod ι)) (k : Kind) : List (Pod ι) :=
  pods.filter fun p => p.kind rev = k

def tally (rev : String) (pods : List (Pod ι)) (k : Kind) : Nat := (ofKind rev pods k).length

/-- How many of each kind to delete, given how many there are. -/
def quota (w : Want) (t : Kind → Nat) : Kind → Nat
  | .over => t .over
  | .oldStarting => t .oldStarting
  | .oldReady => t .newReady + t .oldReady - w.replicas
  | .newReady => t .newReady - w.replicas
  | .newStarting => t .newStarting + t .newReady - w.replicas

/-- How many to create. -/
def missing (w : Want) (t : Kind → Nat) : Nat :=
  min (w.replicas - (t .newStarting + t .newReady))
    (w.room - (t .newStarting + t .newReady + t .oldStarting + t .oldReady))

/-- **One round's decision.** -/
def plan (w : Want) (pods : List (Pod ι)) : Plan ι where
  delete := (Kind.all.flatMap fun k => (ofKind w.rev pods k).take (quota w (tally w.rev pods) k)).map (·.id)
  create := missing w (tally w.rev pods)

end Plan

/-! ## The program -/

inductive FleetOp (ι : Type) where
  /-- What should run, and what does. -/
  | look
  | delete (id : ι)
  /-- Start one pod of this revision. -/
  | create (rev : String)

/-- The pods of one app, on some cluster. -/
abbrev Fleet (ι : Type) : Sig := { Op := FleetOp ι, Ret := fun
  | .look => Except String (Want × List (Pod ι))
  | .delete _ => Except String Unit
  | .create _ => Except String Unit }

section Program
variable {ι : Type} {es : List Sig}

/-- What a round did, and what went wrong. -/
structure Report where
  deleted : Nat := 0
  created : Nat := 0
  /-- Pods that had ended. -/
  ended   : Nat := 0
  errors  : List String := []
  deriving Repr, BEq, Inhabited

def Report.quiet (r : Report) : Bool := r == {}

def note (r : Except String Unit) (errors : List String) : List String :=
  match r with | .ok _ => errors | .error e => errors ++ [e]

/-- An action that fails is not tried again here: the next round looks anew. -/
def deleteAll (errors : List String) : List ι → Pending (Fleet ι :: es) (List String)
  | [] => .pure errors
  | i :: is => .suspend (.inl (.delete i)) fun r => deleteAll (note r errors) is

def createAll (rev : String) (errors : List String) : Nat → Pending (Fleet ι :: es) (List String)
  | 0 => .pure errors
  | n + 1 => .suspend (.inl (.create rev)) fun r => createAll rev (note r errors) n

/-- Look once, and do what is missing. If the cluster does not answer, do
nothing. -/
def round : Pending (Fleet ι :: es) Report :=
  .suspend (.inl .look) fun
    | .error e => .pure { errors := [e] }
    | .ok (w, pods) =>
      let p := plan w pods
      (deleteAll [] p.delete).bind fun e1 => (createAll w.rev e1 p.create).bind fun errors =>
        .pure { deleted := p.delete.length, created := p.create, ended := tally w.rev pods .over, errors }

/-- How long to wait before the next round. If pods keep ending, or the
cluster does not answer, the wait doubles, up to ten times `beat`. -/
def nextWait (beat : Nat) (r : Report) (wait : Nat) : Nat :=
  if r.ended > 0 || !r.errors.isEmpty then min (2 * wait) (10 * beat) else beat

/-- A round every `beat` milliseconds, `rounds` times. -/
def keep (beat : Nat) : (rounds : Nat) → (wait : Nat := beat) → Pending [Fleet ι, Clock, Log] Unit
  | 0, _ => .pure ()
  | n + 1, wait => round.bind fun r =>
    (if r.quiet then .pure () else
      Log.info "round" [("deleted", Lean.toJson r.deleted), ("created", Lean.toJson r.created),
        ("ended", Lean.toJson r.ended), ("errors", Lean.toJson r.errors)]).bind fun _ =>
    let wait := nextWait beat r wait
    (Clock.sleep wait).bind fun _ => keep beat n wait

end Program

/-! ## The model of a cluster -/

abbrev Pods := List (Pod Nat)

/-- How many serve. -/
def serving (pods : Pods) : Nat := pods.countP fun p => p.phase = .ready
/-- How many have not ended. -/
def alive (pods : Pods) : Nat := pods.countP fun p => p.phase ≠ .over

/-- The cluster, and what the loop has still to do of its last plan. -/
structure State where
  pods   : Pods := []
  /-- The next pod's id. -/
  next   : Nat := 0
  todo   : Plan Nat := {}
  /-- The revision that `todo` creates. -/
  rev    : String := ""

/-- What the world may do. -/
inductive Happening where
  /-- The pod with this id begins to serve. -/
  | starts (id : Nat)
  /-- It ends. -/
  | crashes (id : Nat)
  /-- It is gone altogether: deleted by someone else, or its machine died. -/
  | vanishes (id : Nat)
  /-- It stops serving, without ending. -/
  | falters (id : Nat)
  deriving Repr, DecidableEq

inductive Event where
  | world (h : Happening)
  /-- The loop looks, and plans. -/
  | look (w : Want)
  /-- The next action of the plan happens. -/
  | act
  /-- The next action of the plan is lost. -/
  | lost
  /-- The loop is killed, and starts again. -/
  | killed

def Pod.become (i : Nat) (from_ : Phase) (to : Phase) (p : Pod Nat) : Pod Nat :=
  if p.id = i ∧ p.phase = from_ then { p with phase := to } else p

def Pod.ends (i : Nat) (p : Pod Nat) : Pod Nat := if p.id = i then { p with phase := .over } else p

def Happening.apply (pods : Pods) : Happening → Pods
  | .starts i => pods.map (Pod.become i .starting .ready)
  | .crashes i => pods.map (Pod.ends i)
  | .vanishes i => pods.filter (·.id ≠ i)
  | .falters i => pods.map (Pod.become i .ready .starting)

/-- How many serving pods it may cost. -/
def Happening.cost : Happening → Nat
  | .starts _ => 0
  | _ => 1

/-- Do the next thing, or lose it. -/
def State.advance (s : State) (lost : Bool) : State :=
  match s.todo.delete, s.todo.create with
  | d :: ds, n => { s with pods := if lost then s.pods else s.pods.filter (·.id ≠ d), todo := ⟨ds, n⟩ }
  | [], n + 1 =>
    if lost then { s with todo := ⟨[], n⟩ }
    else { s with pods := s.pods ++ [⟨s.next, s.rev, .starting⟩], next := s.next + 1, todo := ⟨[], n⟩ }
  | [], 0 => s

def State.step (s : State) : Event → State
  | .world h => { s with pods := h.apply s.pods }
  | .look w => { s with todo := plan w s.pods, rev := w.rev }
  | .act => s.advance false
  | .lost => s.advance true
  | .killed => { s with todo := {} }

def Event.cost : Event → Nat
  | .world h => h.cost
  | _ => 0

def State.run (s : State) (es : List Event) : State := es.foldl State.step s
def cost (es : List Event) : Nat := (es.map Event.cost).sum

/-- Ids are used once. -/
structure State.Ok (s : State) : Prop where
  nodup : (s.pods.map (·.id)).Nodup
  below : ∀ p ∈ s.pods, p.id < s.next

/-! ## Lemmas on counting -/

theorem nodup_filter {pods : Pods} (q : Pod Nat → Bool) (h : (pods.map (·.id)).Nodup) :
    ((pods.filter q).map (·.id)).Nodup := h.sublist (List.filter_sublist.map _)

theorem map_ids {pods : Pods} {f : Pod Nat → Pod Nat} (hf : ∀ p, (f p).id = p.id) :
    (pods.map f).map (·.id) = pods.map (·.id) := by
  simp [List.map_map, Function.comp_def, hf]

theorem become_id (i : Nat) (a b : Phase) (p : Pod Nat) : (p.become i a b).id = p.id := by
  unfold Pod.become; split <;> rfl
theorem ends_id (i : Nat) (p : Pod Nat) : (p.ends i).id = p.id := by
  unfold Pod.ends; split <;> rfl

/-- Taking the first `n` out by their ids leaves the rest. -/
theorem filter_take (l : Pods) (n : Nat) (h : (l.map (·.id)).Nodup) :
    l.filter (fun p => p.id ∉ (l.take n).map (·.id)) = l.drop n := by
  have hs : l.take n ++ l.drop n = l := List.take_append_drop n l
  have hd : ∀ p ∈ l.drop n, p.id ∉ (l.take n).map (·.id) := by
    intro p hp hq
    rw [← hs, List.map_append, List.nodup_append] at h
    exact h.2.2 _ hq _ (List.mem_map_of_mem hp) rfl
  have key : (l.take n ++ l.drop n).filter (fun p => p.id ∉ (l.take n).map (·.id)) = l.drop n := by
    rw [List.filter_append, List.filter_eq_nil_iff.2, List.filter_eq_self.2]
    · simp
    · intro p hp; simpa using hd p hp
    · intro p hp
      simp only [decide_not, Bool.not_eq_true', decide_eq_false_iff_not, Decidable.not_not]
      exact List.mem_map_of_mem hp
  rwa [hs] at key

theorem eq_of_id {pods : Pods} (h : (pods.map (·.id)).Nodup) {p q : Pod Nat} (hp : p ∈ pods) (hq : q ∈ pods)
    (e : p.id = q.id) : p = q := by
  induction pods with
  | nil => cases hp
  | cons a l ih =>
    simp only [List.map_cons, List.nodup_cons] at h
    rcases List.mem_cons.1 hp with hp' | hp' <;> rcases List.mem_cons.1 hq with hq' | hq'
    · rw [hp', hq']
    · exact absurd (by rw [← hp', e]; exact List.mem_map_of_mem hq') h.1
    · exact absurd (by rw [← hq', ← e]; exact List.mem_map_of_mem hp') h.1
    · exact ih h.2 hp' hq'

/-- **What a plan leaves of each kind**: all but its quota. -/
theorem left_of_kind (w : Want) (pods : Pods) (h : (pods.map (·.id)).Nodup) (k : Kind) :
    pods.countP (fun p => p.kind w.rev = k ∧ p.id ∉ (plan w pods).delete) =
      tally w.rev pods k - quota w (tally w.rev pods) k := by
  have h' := nodup_filter (fun p => p.kind w.rev = k) h
  have e := congrArg List.length (filter_take (ofKind w.rev pods k) (quota w (tally w.rev pods) k) h')
  rw [List.length_drop] at e
  rw [tally, ← e, List.countP_eq_length_filter, ofKind, List.filter_filter]
  congr 1
  apply List.filter_congr
  intro p hp
  rw [Bool.eq_iff_iff]
  simp only [decide_eq_true_eq, Bool.and_eq_true]
  rw [and_comm]
  refine and_congr_left fun hk => not_congr ?_
  simp only [plan, List.mem_map, List.mem_flatMap]
  constructor
  · rintro ⟨q, ⟨k', _, hq⟩, e⟩
    have hq' := List.mem_filter.1 (List.mem_of_mem_take hq)
    have := eq_of_id h hq'.1 hp e
    subst this
    have : k' = k := by rw [← hk]; exact (of_decide_eq_true hq'.2).symm
    subst this
    exact ⟨q, hq, rfl⟩
  · rintro ⟨q, hq, e⟩
    exact ⟨q, ⟨k, by cases k <;> decide, hq⟩, e⟩

theorem countP_split {α : Type} (l : List α) (a b c : α → Bool)
    (h : ∀ x ∈ l, (a x = true ↔ b x = true ∨ c x = true) ∧ ¬ (b x = true ∧ c x = true)) :
    l.countP a = l.countP b + l.countP c := by
  induction l with
  | nil => rfl
  | cons x l ih =>
    have hx := h x List.mem_cons_self
    rw [List.countP_cons, List.countP_cons, List.countP_cons, ih fun y hy => h y (List.mem_cons_of_mem _ hy)]
    revert hx
    cases a x <;> cases b x <;> cases c x <;> simp <;> omega

/-- Changing one pod changes a count by one at most. -/
theorem countP_change {pods : Pods} (h : (pods.map (·.id)).Nodup) (i : Nat) (q : Pod Nat → Bool)
    (f : Pod Nat → Pod Nat) (hf : ∀ p, p.id ≠ i → f p = p) :
    pods.countP q ≤ (pods.map f).countP q + 1 := by
  induction pods with
  | nil => simp
  | cons a l ih =>
    simp only [List.map_cons, List.nodup_cons] at h
    by_cases ha : a.id = i
    · have : l.map f = l := by
        conv => rhs; rw [← List.map_id l]
        apply List.map_congr_left
        intro p hp
        exact hf p fun e => h.1 (by rw [ha, ← e]; exact List.mem_map_of_mem hp)
      rw [List.map_cons, this, List.countP_cons, List.countP_cons]
      split <;> omega
    · have := ih h.2
      rw [List.map_cons, hf a ha, List.countP_cons, List.countP_cons]
      omega

theorem countP_remove {pods : Pods} (h : (pods.map (·.id)).Nodup) (i : Nat) (q : Pod Nat → Bool) :
    pods.countP q ≤ (pods.filter (·.id ≠ i)).countP q + 1 := by
  induction pods with
  | nil => simp
  | cons a l ih =>
    simp only [List.map_cons, List.nodup_cons] at h
    by_cases ha : a.id = i
    · have : l.filter (·.id ≠ i) = l := List.filter_eq_self.2 fun p hp => by
        simpa using fun e => h.1 (by rw [ha, ← e]; exact List.mem_map_of_mem hp)
      rw [List.filter_cons_of_neg (by simp [ha]), this, List.countP_cons]
      split <;> omega
    · have := ih h.2
      rw [List.filter_cons_of_pos (by simp [ha]), List.countP_cons, List.countP_cons]
      omega

/-! ## Never below, never above -/

/-- What serves and is not about to be removed. -/
def State.kept (s : State) : Nat := s.pods.countP fun p => p.phase = .ready ∧ p.id ∉ s.todo.delete

/-- What has not ended, with what is about to be made. -/
def State.most (s : State) : Nat := alive s.pods + s.todo.create

theorem kept_le (s : State) : s.kept ≤ serving s.pods :=
  List.countP_mono_left fun p _ h => by simp at h ⊢; exact h.1

theorem kind_ready (rev : String) (p : Pod Nat) :
    p.phase = .ready ↔ p.kind rev = .oldReady ∨ p.kind rev = .newReady := by
  unfold Pod.kind
  cases p.phase <;> by_cases h : p.rev = rev <;> simp [h]

theorem serving_eq (rev : String) (pods : Pods) :
    serving pods = tally rev pods .oldReady + tally rev pods .newReady := by
  simp only [tally, ofKind, ← List.countP_eq_length_filter]
  exact countP_split _ _ _ _ fun p _ => by simp [kind_ready rev]; intro h; simp [h]

theorem alive_eq (rev : String) (pods : Pods) :
    alive pods = tally rev pods .oldStarting + tally rev pods .oldReady + tally rev pods .newStarting +
      tally rev pods .newReady := by
  induction pods with
  | nil => rfl
  | cons a l ih =>
    simp only [tally, ofKind, alive, ← List.countP_eq_length_filter] at ih ⊢
    simp only [List.countP_cons, ih]
    have : (if decide (a.phase ≠ .over) = true then 1 else 0) =
        (if decide (a.kind rev = .oldStarting) = true then 1 else 0) +
        (if decide (a.kind rev = .oldReady) = true then 1 else 0) +
        (if decide (a.kind rev = .newStarting) = true then 1 else 0) +
        (if decide (a.kind rev = .newReady) = true then 1 else 0) := by
      unfold Pod.kind
      cases a.phase <;> by_cases h : a.rev = rev <;> simp [h]
    omega

theorem State.Ok.step {s : State} (h : s.Ok) (e : Event) : (s.step e).Ok := by
  have adv : ∀ b, (s.advance b).Ok := by
    intro b
    unfold State.advance
    split
    · cases b
      · exact ⟨nodup_filter _ h.nodup, fun p hp => h.below p (List.mem_filter.1 hp).1⟩
      · exact ⟨h.nodup, h.below⟩
    · cases b
      · refine ⟨?_, ?_⟩
        · simp only [Bool.false_eq_true, ite_false, List.map_append, List.map_cons, List.map_nil]
          rw [List.nodup_append]
          refine ⟨h.nodup, by simp, ?_⟩
          intro a ha b hb e
          obtain ⟨p, hp, rfl⟩ := List.mem_map.1 ha
          have := h.below p hp
          simp at hb; omega
        · intro p hp
          simp only [Bool.false_eq_true, ite_false, List.mem_append, List.mem_singleton] at hp ⊢
          rcases hp with hp | rfl
          · have := h.below p hp; omega
          · simp
      · exact ⟨h.nodup, h.below⟩
    · exact h
  cases e with
  | look w => exact ⟨h.nodup, h.below⟩
  | act => exact adv false
  | lost => exact adv true
  | killed => exact ⟨h.nodup, h.below⟩
  | world a =>
    have mapped : ∀ f : Pod Nat → Pod Nat, (∀ p, (f p).id = p.id) →
        State.Ok { s with pods := s.pods.map f } := fun f hf =>
      ⟨by rw [map_ids hf]; exact h.nodup, fun p hp => by
        obtain ⟨q, hq, rfl⟩ := List.mem_map.1 hp
        rw [hf]; exact h.below q hq⟩
    cases a with
    | starts i => exact mapped _ (become_id i _ _)
    | falters i => exact mapped _ (become_id i _ _)
    | crashes i => exact mapped _ (ends_id i)
    | vanishes i => exact ⟨nodup_filter _ h.nodup, fun p hp => h.below p (List.mem_filter.1 hp).1⟩

theorem State.Ok.run {s : State} (h : s.Ok) (es : List Event) : (s.run es).Ok := by
  induction es generalizing s with
  | nil => exact h
  | cons e es ih => exact ih (h.step e)

/-- A look at `s` keeps `replicas` serving, if so many were. -/
theorem kept_look (s : State) (h : s.Ok) (w : Want) :
    min w.replicas (serving s.pods) ≤ (s.step (.look w)).kept := by
  have e : (s.step (.look w)).kept =
      s.pods.countP (fun p => p.kind w.rev = .oldReady ∧ p.id ∉ (plan w s.pods).delete) +
      s.pods.countP (fun p => p.kind w.rev = .newReady ∧ p.id ∉ (plan w s.pods).delete) := by
    refine countP_split _ _ _ _ fun p _ => ?_
    simp only [State.step, decide_eq_true_eq, kind_ready w.rev p]
    constructor
    · constructor
      · rintro ⟨h | h, h'⟩
        · exact .inl ⟨h, h'⟩
        · exact .inr ⟨h, h'⟩
      · rintro (⟨h, h'⟩ | ⟨h, h'⟩)
        · exact ⟨.inl h, h'⟩
        · exact ⟨.inr h, h'⟩
    · rintro ⟨⟨h, _⟩, ⟨h', _⟩⟩
      rw [h] at h'; cases h'
  rw [e, left_of_kind w _ h.nodup, left_of_kind w _ h.nodup, serving_eq w.rev]
  simp only [quota]
  omega

theorem most_look (s : State) (w : Want) : (s.step (.look w)).most ≤ max (alive s.pods) w.room := by
  simp only [State.most, State.step, plan, missing]
  rw [alive_eq w.rev]
  omega

theorem kept_advance (s : State) (lost : Bool) : s.kept ≤ (s.advance lost).kept := by
  unfold State.advance
  split
  · next d ds hd =>
    cases lost
    · simp only [State.kept, hd, Bool.false_eq_true, ite_false, List.countP_filter]
      refine List.countP_mono_left fun p _ hp => ?_
      simp only [List.mem_cons, not_or, decide_eq_true_eq, Bool.and_eq_true] at hp ⊢
      exact ⟨⟨hp.1, hp.2.2⟩, hp.2.1⟩
    · simp only [State.kept, hd, ite_true]
      refine List.countP_mono_left fun p _ hp => ?_
      simp only [List.mem_cons, not_or, decide_eq_true_eq] at hp ⊢
      exact ⟨hp.1, hp.2.2⟩
  · next n hd hc => cases lost <;> simp [State.kept, hd, List.countP_append]
  · exact Nat.le_refl _

theorem most_advance (s : State) (lost : Bool) : (s.advance lost).most ≤ s.most := by
  unfold State.advance
  split
  · cases lost
    · simp only [State.most, alive, Bool.false_eq_true, ite_false]
      exact Nat.add_le_add_right (List.filter_sublist.countP_le) _
    · simp [State.most]
  · next n hd hc => cases lost <;> simp [State.most, alive, hc, List.countP_append] <;> omega
  · exact Nat.le_refl _

theorem kept_world (s : State) (h : s.Ok) (a : Happening) : s.kept ≤ (s.step (.world a)).kept + a.cost := by
  cases a with
  | starts i =>
    simp only [State.kept, State.step, Happening.apply, Happening.cost, List.countP_map, Nat.add_zero]
    refine List.countP_mono_left fun p _ hp => ?_
    simp only [Function.comp, decide_eq_true_eq, become_id] at hp ⊢
    refine ⟨?_, hp.2⟩
    unfold Pod.become; split
    · rfl
    · exact hp.1
  | falters i => exact countP_change h.nodup i _ _ fun p hp => by simp [Pod.become, hp]
  | crashes i => exact countP_change h.nodup i _ _ fun p hp => by simp [Pod.ends, hp]
  | vanishes i => exact countP_remove h.nodup i _

theorem alive_world (pods : Pods) (a : Happening) : alive (a.apply pods) ≤ alive pods := by
  have become : ∀ i b c, b ≠ .over → alive (pods.map (Pod.become i b c)) ≤ alive pods := by
    intro i b c hb
    simp only [alive, List.countP_map]
    refine List.countP_mono_left fun p _ hp => ?_
    simp only [Function.comp, decide_eq_true_eq] at hp ⊢
    intro e; apply hp
    unfold Pod.become; split
    · next h => rw [e] at h; exact absurd h.2.symm hb
    · exact e
  cases a with
  | starts i => exact become i _ _ (by decide)
  | falters i => exact become i _ _ (by decide)
  | crashes i =>
    simp only [Happening.apply, alive, List.countP_map]
    refine List.countP_mono_left fun p _ hp => ?_
    simp only [Function.comp, decide_eq_true_eq] at hp ⊢
    intro e; apply hp
    unfold Pod.ends; split <;> simp [e]
  | vanishes i => exact List.filter_sublist.countP_le

/-- One step, `c` being what was lost so far. -/
theorem kept_step {s : State} (h : s.Ok) {p c : Nat} (e : Event) (he : ∀ w, e = .look w → p ≤ w.replicas)
    (hp : p ≤ s.kept + c) : p ≤ (s.step e).kept + (c + e.cost) := by
  cases e with
  | look w =>
    have h1 := kept_look s h w
    have h3 := kept_le s
    have := he w rfl
    simp only [Event.cost]
    omega
  | act => exact Nat.le_trans hp (Nat.add_le_add_right (kept_advance s false) _)
  | lost => exact Nat.le_trans hp (Nat.add_le_add_right (kept_advance s true) _)
  | killed =>
    refine Nat.le_trans hp (Nat.add_le_add_right ?_ _)
    exact List.countP_mono_left fun p _ h => by simp [State.step] at h ⊢; exact h.1
  | world a =>
    have h1 := kept_world s h a
    simp only [Event.cost] at h1 ⊢
    omega

theorem most_step {s : State} {b : Nat} (e : Event) (he : ∀ w, e = .look w → w.room ≤ b) (hb : s.most ≤ b) :
    (s.step e).most ≤ b := by
  cases e with
  | look w =>
    have h2 := most_look s w
    have := he w rfl
    simp only [State.most] at hb
    omega
  | act => exact Nat.le_trans (most_advance s false) hb
  | lost => exact Nat.le_trans (most_advance s true) hb
  | killed => simp only [State.most, State.step] at hb ⊢; omega
  | world a =>
    have h2 := alive_world s.pods a
    simp only [State.most, State.step] at hb ⊢
    omega

/-- **The loop never takes one too many.** Start with `p` pods serving, and
nothing half done. Whatever happens after that, in whatever order, with every
change of revision or number that still wants `p`: at the end of any such run,
and so at every moment, `p` pods serve, less those that the world took. -/
theorem never_below {s : State} (h : s.Ok) (h0 : s.todo = {}) {p : Nat} (hp : p ≤ serving s.pods)
    (es : List Event) (he : ∀ w, .look w ∈ es → p ≤ w.replicas) : p ≤ serving (s.run es).pods + cost es := by
  have go : ∀ (es : List Event) (s : State) (c : Nat), s.Ok → (∀ w, .look w ∈ es → p ≤ w.replicas) →
      p ≤ s.kept + c → p ≤ (s.run es).kept + (c + cost es) := by
    intro es
    induction es with
    | nil => intro s c _ _ hp; exact hp
    | cons e es ih =>
      intro s c h he hp
      have := ih _ _ (h.step e) (fun w hw => he w (List.mem_cons_of_mem _ hw))
        (kept_step h e (fun w hw => he w (by rw [hw]; exact List.mem_cons_self)) hp)
      simp only [State.run, List.foldl_cons, cost, List.map_cons, List.sum_cons] at this ⊢
      omega
  have := go es s 0 h he (by simpa [State.kept, serving, h0] using hp)
  have := kept_le (s.run es)
  omega

/-- **Nor are there ever too many**: no more than an update has room for,
unless there were before. -/
theorem never_above {s : State} (h0 : s.todo = {}) {b : Nat} (hb : alive s.pods ≤ b)
    (es : List Event) (he : ∀ w, .look w ∈ es → w.room ≤ b) : alive (s.run es).pods ≤ b := by
  have go : ∀ (es : List Event) (s : State), (∀ w, .look w ∈ es → w.room ≤ b) → s.most ≤ b → (s.run es).most ≤ b := by
    intro es
    induction es with
    | nil => intro s _ hb; exact hb
    | cons e es ih =>
      intro s he hb
      exact ih _ (fun w hw => he w (List.mem_cons_of_mem _ hw))
        (most_step e (fun w hw => he w (by rw [hw]; exact List.mem_cons_self)) hb)
  have := go es s he (by simpa [State.most, h0] using hb)
  simp only [State.most] at this
  omega

/-! ## It settles -/

/-- Not ended, and of the wanted revision. -/
def Pod.isNew (rev : String) (p : Pod Nat) : Bool := p.phase ≠ .over ∧ p.rev = rev

/-- What is there or about to be, if all of the plan happens. -/
def State.newOnes (s : State) (rev : String) : Nat :=
  s.pods.countP (fun p => p.isNew rev ∧ p.id ∉ s.todo.delete) + s.todo.create
def State.others (s : State) (rev : String) : Nat :=
  s.pods.countP fun p => ¬ p.isNew rev ∧ p.id ∉ s.todo.delete

/-- **How many actions are missing**: every pod too many or too few is one. -/
def State.distance (s : State) (w : Want) : Nat :=
  s.others w.rev + ((w.replicas - s.newOnes w.rev) + (s.newOnes w.rev - w.replicas))

/-- No pod is still starting. -/
def started (pods : Pods) : Bool := pods.all fun p => p.phase ≠ .starting

/-- The arithmetic of one round: `ov`, `os`, `ol`, `ns`, `nr` are how many there
are of each kind, and `z` is 1 if none is starting. -/
theorem round_arith {ov os ol ns nr n m c z : Nat} (hm : 1 ≤ m)
    (hc : c = min (n - (ns + nr)) (n + m - (ns + nr + os + ol))) (hz : z = 0 ∨ z = 1 ∧ ns = 0 ∧ os = 0) {new old : Nat}
    (hn : new = ns - (ns + nr - n) + (nr - (nr - n)) + c) (ho : old = ov - ov + (os - os + (ol - (nr + ol - n)))) :
    old + ((n - new) + (new - n)) + z ≤ ov + (os + ol) + ((n - (ns + nr)) + ((ns + nr) - n)) ∨
      old + ((n - new) + (new - n)) = 0 := by
  rcases Nat.le_total (ns + nr) n with h1 | h1
  · rw [Nat.sub_eq_zero_of_le h1, Nat.sub_eq_zero_of_le (show nr ≤ n by omega)] at hn
    have hnew : new ≤ n := by omega
    rcases Nat.le_total (nr + ol) n with h2 | h2
    · rcases hz with rfl | ⟨rfl, rfl, rfl⟩ <;> omega
    · rcases hz with rfl | ⟨rfl, rfl, rfl⟩ <;> omega
  · have : c = 0 := by omega
    subst this
    have hnew : new = n := by omega
    subst hnew
    rcases hz with rfl | ⟨rfl, rfl, rfl⟩ <;> omega

/-- A look leaves a distance no greater, and if every pod had started, a smaller one. -/
theorem distance_look (s : State) (h : s.Ok) (h0 : s.todo = {}) (w : Want) :
    (s.step (.look w)).distance w + (if started s.pods then 1 else 0) ≤ s.distance w ∨
      (s.step (.look w)).distance w = 0 := by
  have q := left_of_kind w _ h.nodup
  have isNew : ∀ p : Pod Nat, p.isNew w.rev = true ↔ p.kind w.rev = .newStarting ∨ p.kind w.rev = .newReady := by
    intro p; unfold Pod.isNew Pod.kind
    cases p.phase <;> by_cases h : p.rev = w.rev <;> simp [h]
  have notNew : ∀ p : Pod Nat, ¬ p.isNew w.rev = true ↔
      p.kind w.rev = .over ∨ (p.kind w.rev = .oldStarting ∨ p.kind w.rev = .oldReady) := by
    intro p; unfold Pod.isNew Pod.kind
    cases p.phase <;> by_cases h : p.rev = w.rev <;> simp [h]
  -- Counting by kind, for the pods that satisfy any `r`.
  have cNew : ∀ r : Pod Nat → Prop, [DecidablePred r] → s.pods.countP (fun p => p.isNew w.rev ∧ r p) =
      s.pods.countP (fun p => p.kind w.rev = .newStarting ∧ r p) + s.pods.countP (fun p => p.kind w.rev = .newReady ∧ r p) := by
    intro r _
    refine countP_split _ _ _ _ fun p _ => ?_
    simp only [decide_eq_true_eq, isNew]
    constructor
    · rw [or_and_right]
    · rintro ⟨⟨a, _⟩, b, _⟩; rw [a] at b; cases b
  have cOld : ∀ r : Pod Nat → Prop, [DecidablePred r] → s.pods.countP (fun p => ¬ p.isNew w.rev ∧ r p) =
      s.pods.countP (fun p => p.kind w.rev = .over ∧ r p) + (s.pods.countP (fun p => p.kind w.rev = .oldStarting ∧ r p) +
        s.pods.countP (fun p => p.kind w.rev = .oldReady ∧ r p)) := by
    intro r _
    rw [← countP_split s.pods (fun p => (p.kind w.rev = .oldStarting ∨ p.kind w.rev = .oldReady) ∧ r p)]
    · refine countP_split _ _ _ _ fun p _ => ?_
      simp only [decide_eq_true_eq, notNew]
      constructor
      · rw [or_and_right]
      · rintro ⟨⟨a, _⟩, b | b, _⟩ <;> · rw [a] at b; cases b
    · intro p _
      simp only [decide_eq_true_eq]
      constructor
      · rw [or_and_right]
      · rintro ⟨⟨a, _⟩, b, _⟩; rw [a] at b; cases b
  have t : ∀ k, s.pods.countP (fun p => p.kind w.rev = k ∧ p.id ∉ s.todo.delete) = tally w.rev s.pods k := by
    intro k; simp [tally, ofKind, List.countP_eq_length_filter, h0]
  have still : started s.pods = true → tally w.rev s.pods .newStarting = 0 ∧ tally w.rev s.pods .oldStarting = 0 := by
    intro hs
    simp only [started, List.all_eq_true, decide_eq_true_eq] at hs
    constructor <;>
    · simp only [tally, ofKind, List.length_eq_zero_iff, List.filter_eq_nil_iff, decide_eq_true_eq]
      intro p hp hk
      apply hs p hp
      unfold Pod.kind at hk
      revert hk
      cases p.phase <;> by_cases h : p.rev = w.rev <;> simp [h]
  have a1 := cNew fun p => p.id ∉ (plan w s.pods).delete
  have a2 := cOld fun p => p.id ∉ (plan w s.pods).delete
  have a3 := cNew fun p => p.id ∉ s.todo.delete
  have a4 := cOld fun p => p.id ∉ s.todo.delete
  rw [q, q] at a1
  rw [q, q, q] at a2
  rw [t, t] at a3
  rw [t, t, t] at a4
  have b1 : (s.step (.look w)).newOnes w.rev = _ + (plan w s.pods).create := congrArg (· + (plan w s.pods).create) a1
  have b2 : (s.step (.look w)).others w.rev = _ := a2
  have b3 : s.newOnes w.rev = _ + s.todo.create := congrArg (· + s.todo.create) a3
  have b4 : s.others w.rev = _ := a4
  have b5 : s.todo.create = 0 := by rw [h0]
  simp only [State.distance, b1, b2, b3, b4, b5]
  rw [Nat.add_zero]
  refine round_arith (m := max w.surge 1) (Nat.le_max_right _ _) rfl ?_ rfl rfl
  split
  · next hs => exact .inr ⟨rfl, still hs⟩
  · exact .inl rfl

/-- A run in which nothing fails: pods start, the loop acts, and it looks only
when it has carried out its plan, always wanting `w`. -/
def Calm (w : Want) : State → List Event → Prop
  | _, [] => True
  | s, e :: es => (match e with
      | .world (.starts _) | .act => True
      | .look w' => w' = w ∧ s.todo = {}
      | _ => False) ∧ Calm w (s.step e) es

/-- 1 for a look that finds every pod started. -/
def Event.sees (s : State) : Event → Nat
  | .look _ => if started s.pods then 1 else 0
  | _ => 0

/-- How many looks found every pod started. -/
def looks : State → List Event → Nat
  | _, [] => 0
  | s, e :: es => e.sees s + looks (s.step e) es

theorem distance_starts (s : State) (i : Nat) (w : Want) :
    (s.step (.world (.starts i))).distance w = s.distance w := by
  have e : ∀ p : Pod Nat, (p.become i .starting .ready).isNew w.rev = p.isNew w.rev := by
    intro p; unfold Pod.become Pod.isNew; split
    · next h => simp [h.2]
    · rfl
  simp only [State.distance, State.newOnes, State.others, State.step, Happening.apply, List.countP_map,
    Function.comp_def, become_id, e]

theorem distance_act (s : State) (w : Want) (hr : s.todo.create = 0 ∨ s.rev = w.rev) :
    (s.step .act).distance w = s.distance w := by
  simp only [State.step, State.advance]
  split
  · next d ds hd =>
    have e : ∀ q : Pod Nat → Prop, [DecidablePred q] →
        (s.pods.filter (·.id ≠ d)).countP (fun p => q p ∧ p.id ∉ ds) =
          s.pods.countP (fun p => q p ∧ p.id ∉ s.todo.delete) := by
      intro q _
      rw [List.countP_filter, hd]
      apply List.countP_congr
      intro p _
      simp only [List.mem_cons, not_or, decide_eq_true_eq, Bool.and_eq_true]
      constructor
      · rintro ⟨⟨a, b⟩, c⟩; exact ⟨a, c, b⟩
      · rintro ⟨a, c, b⟩; exact ⟨⟨a, b⟩, c⟩
    simp only [State.distance, State.newOnes, State.others, Bool.false_eq_true, ite_false, e]
  · next n hd hc =>
    have hr : s.rev = w.rev := hr.resolve_left (by omega)
    simp only [State.distance, State.newOnes, State.others, Bool.false_eq_true, ite_false, hd, hc,
      List.countP_append, List.countP_cons, List.countP_nil, Pod.isNew, hr]
    simp
    omega
  · rfl

/-- **It settles once failures stop.** In a run without failures, every look
that finds all pods started brings the distance down, until it is 0. So after
`distance` such looks it is 0. -/
theorem settles {s : State} (h : s.Ok) (h0 : s.todo = {}) (w : Want) (es : List Event) (hc : Calm w s es) :
    (s.run es).distance w + looks s es ≤ s.distance w ∨ (s.run es).distance w = 0 := by
  have go : ∀ (es : List Event) (s : State), s.Ok → (s.todo.create = 0 ∨ s.rev = w.rev) → Calm w s es →
      (s.run es).distance w + looks s es ≤ s.distance w ∨ (s.run es).distance w = 0 := by
    intro es
    induction es with
    | nil => intro s _ _ _; exact .inl (Nat.le_refl _)
    | cons e es ih =>
      intro s h hr hc
      obtain ⟨he, hc⟩ := hc
      have step : (s.step e).distance w + e.sees s ≤ s.distance w ∨
          (s.step e).distance w = 0 := by
        cases e with
        | world a => cases a with
          | starts i => exact .inl (Nat.le_of_eq (distance_starts s i w))
          | _ => exact he.elim
        | act => exact .inl (Nat.le_of_eq (distance_act s w hr))
        | look w' => obtain ⟨rfl, h1⟩ := he; exact distance_look s h h1 _
        | _ => exact he.elim
      have hr' : (s.step e).todo.create = 0 ∨ (s.step e).rev = w.rev := by
        cases e with
        | world a => exact hr
        | act =>
          simp only [State.step, State.advance]
          split
          · exact hr
          · next hc => exact .inr (hr.resolve_left (by omega))
          · exact hr
        | look w' => exact .inr (by rw [← he.1]; rfl)
        | _ => exact he.elim
      have := ih _ (h.step e) hr' hc
      simp only [State.run, List.foldl_cons, looks] at this ⊢
      omega
  exact go es s h (.inl (by rw [h0])) hc

/-- **At distance 0, what runs is what is wanted**: when the plan is carried
out and every pod has started, there are `replicas` pods, all of the wanted
revision, all serving. -/
theorem settled {s : State} (h0 : s.todo = {}) (w : Want) (hd : s.distance w = 0) (hs : started s.pods = true) :
    s.pods.length = w.replicas ∧ ∀ p ∈ s.pods, p.phase = .ready ∧ p.rev = w.rev := by
  simp only [State.distance, State.newOnes, State.others, h0, List.not_mem_nil, not_false_eq_true, and_true,
    Nat.add_zero] at hd
  have ho : s.pods.countP (fun p => ¬ p.isNew w.rev) = 0 := by omega
  have hall : ∀ p ∈ s.pods, p.isNew w.rev = true := by
    intro p hp
    have := List.countP_eq_zero.1 ho p hp
    simpa using this
  have hl : s.pods.countP (fun p => decide (p.isNew w.rev = true)) = s.pods.length :=
    List.countP_eq_length.2 fun p hp => by simp [hall p hp]
  refine ⟨by omega, fun p hp => ?_⟩
  have h1 := hall p hp
  simp only [started, List.all_eq_true, decide_eq_true_eq] at hs
  have h2 := hs p hp
  simp only [Pod.isNew, decide_eq_true_eq] at h1
  refine ⟨?_, h1.2⟩
  revert h1 h2
  cases p.phase <;> simp

/-- **And then the loop does nothing.** -/
theorem settled_plan (w : Want) (pods : Pods) (hl : pods.length = w.replicas)
    (h : ∀ p ∈ pods, p.phase = .ready ∧ p.rev = w.rev) : plan w pods = {} := by
  have hk : ∀ p ∈ pods, p.kind w.rev = .newReady := fun p hp => by simp [Pod.kind, h p hp]
  have t : ∀ k, k ≠ .newReady → ofKind w.rev pods k = [] := fun k hne =>
    List.filter_eq_nil_iff.2 fun p hp => by simp [hk p hp, Ne.symm hne]
  have t' : ofKind w.rev pods .newReady = pods := List.filter_eq_self.2 fun p hp => by simp [hk p hp]
  simp [plan, Kind.all, quota, missing, tally, t, t', hl]

/-! ## The same, of the program

`keep` is run against a cluster that does as `schedule` says: before each of
its operations anything may happen, any action may be lost, and the answer
may say that an action failed whether it did or not. -/

/-- What comes with one operation of the program. -/
structure Slot where
  before : List Happening := []
  want   : Want
  /-- An action does not happen. -/
  lost   : Bool := false
  /-- The program is told of an error. -/
  answer : Option String := none

/-- The pods at some moment, and what the world had taken by then. -/
structure Moment where
  pods : Pods
  cost : Nat

structure Sim where
  pods  : Pods := []
  next  : Nat := 0
  time  : Nat := 0
  cost  : Nat := 0
  /-- How many looks found every pod started. -/
  looks : Nat := 0
  /-- Every state of the cluster so far. -/
  seen  : List Moment := []

def Sim.happen (s : Sim) (h : Happening) : Sim :=
  { s with pods := h.apply s.pods, cost := s.cost + h.cost, seen := ⟨h.apply s.pods, s.cost + h.cost⟩ :: s.seen }

def Sim.wait (s : Sim) (slot : Slot) : Sim := slot.before.foldl Sim.happen { s with time := s.time + 1 }

def Sim.now (s : Sim) (pods : Pods) (next : Nat) : Sim := { s with pods, next, seen := ⟨pods, s.cost⟩ :: s.seen }

def Slot.said (slot : Slot) : Except String Unit := match slot.answer with | some e => .error e | none => .ok ()

def Sim.perform (schedule : Nat → Slot) (s : Sim) : (o : FleetOp Nat) → Sim × (Fleet Nat).Ret o
  | .look =>
    let slot := schedule s.time
    let s := s.wait slot
    match slot.answer with
    | some e => (s, .error e)
    | none => ({ s with looks := s.looks + if started s.pods then 1 else 0 }, .ok (slot.want, s.pods))
  | .delete i =>
    let slot := schedule s.time
    let s := s.wait slot
    (s.now (if slot.lost then s.pods else s.pods.filter (·.id ≠ i)) s.next, slot.said)
  | .create rev =>
    let slot := schedule s.time
    let s := s.wait slot
    (if slot.lost then s else s.now (s.pods ++ [⟨s.next, rev, .starting⟩]) (s.next + 1), slot.said)

/-- Run a program that looks after pods against such a cluster. Its other
effects may be answered in any way. -/
def simulate {es : List Sig} {α : Type} (schedule : Nat → Slot) : Sim → Pending (Fleet Nat :: es) α → Pending es Sim :=
  Pending.handleS (e := Fleet Nat) (fun s _ => .pure s) fun s o k =>
    let r := s.perform schedule o
    k r.1 r.2

def Sim.state (s : Sim) (todo : Plan Nat) (rev : String) : State := ⟨s.pods, s.next, todo, rev⟩

theorem _root_.Ele.Pending.All.mono {es : List Sig} {α : Type} {P Q : α → Prop} {x : Pending es α} (h : Pending.All P x)
    (hpq : ∀ a, P a → Q a) : Pending.All Q x := by
  induction h with
  | pure h => exact .pure (hpq _ h)
  | suspend _ ih => exact .suspend ih

section Simulation
variable {schedule : Nat → Slot} {J : State → Nat → Nat → Prop} {M : Moment → Prop} {es : List Sig} {α : Type}

/-- `J`, a fact about a state, what was lost and the looks so far, survives
all that the schedule holds; and `M` follows from it. -/
structure Holds (schedule : Nat → Slot) (J : State → Nat → Nat → Prop) (M : Moment → Prop) : Prop where
  world : ∀ t, ∀ h ∈ (schedule t).before, ∀ s c l, J s c l → J (s.step (.world h)) (c + h.cost) l
  look : ∀ t s c l, s.todo = {} → J s c l →
    J (s.step (.look (schedule t).want)) c (l + (Event.look (schedule t).want).sees s)
  act : ∀ t s c l, J s c l → J (s.advance (schedule t).lost) c l
  seen : ∀ s c l, J s c l → M ⟨s.pods, c⟩

def Sim.Good (J : State → Nat → Nat → Prop) (M : Moment → Prop) (s : Sim) (todo : Plan Nat) (rev : String) : Prop :=
  J (s.state todo rev) s.cost s.looks ∧ ∀ m ∈ s.seen, M m

theorem Sim.Good.now {s s' : Sim} {todo todo' : Plan Nat} {rev : String} (H : Holds schedule J M) (h : s.Good J M todo rev)
    (hj : J (s'.state todo' rev) s'.cost s'.looks) (hs : s'.seen = ⟨s'.pods, s'.cost⟩ :: s.seen) : s'.Good J M todo' rev := by
  refine ⟨hj, fun m hm => ?_⟩
  rw [hs] at hm
  rcases List.mem_cons.1 hm with rfl | hm
  · exact H.seen _ _ _ hj
  · exact h.2 m hm

theorem Sim.Good.wait {s : Sim} {todo : Plan Nat} {rev : String} (H : Holds schedule J M) (h : s.Good J M todo rev) (t : Nat) :
    (s.wait (schedule t)).Good J M todo rev := by
  have go : ∀ (hs : List Happening) (s : Sim), (∀ a ∈ hs, a ∈ (schedule t).before) → s.Good J M todo rev →
      (hs.foldl Sim.happen s).Good J M todo rev := by
    intro hs
    induction hs with
    | nil => intro s _ h; exact h
    | cons a hs ih =>
      intro s ha h
      refine ih _ (fun b hb => ha b (List.mem_cons_of_mem _ hb)) ?_
      exact h.now H (s' := s.happen a) (H.world t a (ha a List.mem_cons_self) _ _ _ h.1) rfl
  exact go _ _ (fun _ h => h) h

theorem Sim.Good.delete {s : Sim} {i : Nat} {is : List Nat} {n : Nat} {rev : String} (H : Holds schedule J M)
    (h : s.Good J M ⟨i :: is, n⟩ rev) : (s.perform schedule (.delete i)).1.Good J M ⟨is, n⟩ rev :=
  (h.wait H s.time).now H (H.act s.time _ _ _ (h.wait H s.time).1) rfl

theorem Sim.Good.create {s : Sim} {n : Nat} {rev : String} (H : Holds schedule J M)
    (h : s.Good J M ⟨[], n + 1⟩ rev) : (s.perform schedule (.create rev)).1.Good J M ⟨[], n⟩ rev := by
  have hw := h.wait H s.time
  have hj := H.act s.time _ _ _ hw.1
  simp only [Sim.perform]
  cases hl : (schedule s.time).lost
  · rw [hl] at hj; exact hw.now H hj rfl
  · rw [hl] at hj; exact ⟨hj, hw.2⟩

theorem all_deleteAll (H : Holds schedule J M) {P : Sim → Prop} {n : Nat} {rev : String}
    {k : List String → Pending (Fleet Nat :: es) α}
    (hk : ∀ s e, s.Good J M ⟨[], n⟩ rev → Pending.All P (simulate schedule s (k e))) (is : List Nat) :
    ∀ s e, s.Good J M ⟨is, n⟩ rev → Pending.All P (simulate schedule s ((deleteAll e is).bind k)) := by
  induction is with
  | nil => exact hk
  | cons i is ih => intro s e h; exact ih _ _ (h.delete H)

theorem all_createAll (H : Holds schedule J M) {P : Sim → Prop} {rev : String} {k : List String → Pending (Fleet Nat :: es) α}
    (hk : ∀ s e, s.Good J M {} rev → Pending.All P (simulate schedule s (k e))) (n : Nat) :
    ∀ s e, s.Good J M ⟨[], n⟩ rev → Pending.All P (simulate schedule s ((createAll rev e n).bind k)) := by
  induction n with
  | zero => exact hk
  | succ n ih => intro s e h; exact ih _ _ (h.create H)

theorem all_round (H : Holds schedule J M) {P : Sim → Prop} {k : Report → Pending (Fleet Nat :: es) α}
    (hk : ∀ s r rev, s.Good J M {} rev → Pending.All P (simulate schedule s (k r))) (s : Sim) (rev : String)
    (h : s.Good J M {} rev) : Pending.All P (simulate schedule s (round.bind k)) := by
  have hw := h.wait H s.time
  show Pending.All P (simulate schedule (s.perform schedule .look).1 (Pending.bind _ k))
  simp only [Sim.perform]
  cases ha : (schedule s.time).answer with
  | some e => exact hk _ _ rev hw
  | none =>
    generalize hs1 : s.wait (schedule s.time) = s1 at hw ⊢
    generalize hw1 : (schedule s.time).want = w
    have hl := H.look s.time (s1.state {} rev) _ _ rfl hw.1
    rw [hw1] at hl
    show Pending.All P (simulate schedule { s1 with looks := s1.looks + if started s1.pods then 1 else 0 }
      (((deleteAll [] (plan w s1.pods).delete).bind fun e1 => (createAll w.rev e1 (plan w s1.pods).create).bind fun errors =>
        .pure _).bind k))
    rw [Pending.bind_assoc]
    refine all_deleteAll H (n := (plan w s1.pods).create) (rev := w.rev) (fun s' e h' => ?_) _ _ _ ⟨hl, hw.2⟩
    rw [Pending.bind_assoc]
    exact all_createAll H (fun s'' e' h'' => hk _ _ _ h'') _ _ _ h'

/-- **What survives every event is true of the program**, however long it runs. -/
theorem all_keep (H : Holds schedule J M) (beat : Nat) (rounds : Nat) : ∀ (wait : Nat) (s : Sim) (rev : String),
    s.Good J M {} rev → Pending.All (fun s => ∃ rev, s.Good J M {} rev) (simulate schedule s (keep beat rounds wait)) := by
  induction rounds with
  | zero => intro _ s rev h; exact .pure ⟨rev, h⟩
  | succ n ih =>
    intro wait s rev h
    refine all_round H (fun s r rev h => ?_) s rev h
    dsimp only
    split
    · exact .suspend fun _ => ih _ s rev h
    · exact .suspend fun _ => .suspend fun _ => ih _ s rev h

end Simulation

/-- **The program never takes one too many, nor makes too many.** `p` pods
serve, and `keep` starts. Whatever the schedule holds, if it always wants `p`
or more and leaves room for no more than `b`: at every moment `p` pods serve,
less those that the world took, and no more than `b` are there. -/
theorem keep_safe (schedule : Nat → Slot) {p b : Nat}
    (hw : ∀ t, p ≤ (schedule t).want.replicas ∧ (schedule t).want.room ≤ b)
    (s : Sim) (hn : (s.pods.map (·.id)).Nodup) (hi : ∀ q ∈ s.pods, q.id < s.next) (h0 : s.cost = 0) (hs : s.seen = [])
    (hp : p ≤ serving s.pods) (hb : alive s.pods ≤ b) (beat rounds wait : Nat) :
    Pending.All (fun s => ∀ m ∈ s.seen, p ≤ serving m.pods + m.cost ∧ alive m.pods ≤ b)
      (simulate schedule s (keep beat rounds wait)) := by
  have H : Holds schedule (fun s c _ => s.Ok ∧ p ≤ s.kept + c ∧ s.most ≤ b)
      (fun m => p ≤ serving m.pods + m.cost ∧ alive m.pods ≤ b) := {
    world := fun t h _ s c l ⟨a, b, c⟩ => ⟨a.step _, kept_step a (.world h) nofun b, most_step (.world h) nofun c⟩
    look := fun t s c l _ ⟨a, b, c⟩ => ⟨a.step _,
      kept_step a (.look _) (fun w h => by cases h; exact (hw t).1) b, most_step (.look _) (fun w h => by cases h; exact (hw t).2) c⟩
    act := fun t s c l ⟨a, b, c⟩ => by
      cases (schedule t).lost
      · exact ⟨a.step .act, kept_step a .act nofun b, most_step .act nofun c⟩
      · exact ⟨a.step .lost, kept_step a .lost nofun b, most_step .lost nofun c⟩
    seen := fun s c l ⟨_, b, c⟩ => by
      have := kept_le s
      simp only [State.most] at c
      constructor <;> simp only <;> omega }
  have := all_keep H beat rounds wait s "" ⟨⟨⟨hn, hi⟩, by simpa [Sim.state, State.kept, serving, h0] using hp,
    by simpa [Sim.state, State.most] using hb⟩, by simp [hs]⟩
  exact this.mono fun s ⟨_, h⟩ => h.2

/-- **The program settles.** From any pods at all, if from here on nothing
fails and `w` is wanted: once `distance` looks have found every pod started,
and every pod has started again, what runs is what is wanted. -/
theorem keep_settles (schedule : Nat → Slot) (w : Want)
    (calm : ∀ t, (schedule t).want = w ∧ (schedule t).lost = false ∧ ∀ h ∈ (schedule t).before, ∃ i, h = .starts i)
    (s : Sim) (hn : (s.pods.map (·.id)).Nodup) (hi : ∀ q ∈ s.pods, q.id < s.next) (h0 : s.looks = 0) (beat rounds wait : Nat) :
    Pending.All (fun s' => (s.state {} "").distance w ≤ s'.looks → started s'.pods = true →
        s'.pods.length = w.replicas ∧ ∀ q ∈ s'.pods, q.phase = .ready ∧ q.rev = w.rev)
      (simulate schedule s (keep beat rounds wait)) := by
  have H : Holds schedule (fun s' _ l => s'.Ok ∧ (s'.todo.create = 0 ∨ s'.rev = w.rev) ∧
      (s'.distance w + l ≤ (s.state {} "").distance w ∨ s'.distance w = 0)) (fun _ => True) := {
    world := fun t h hh s c l ⟨a, b, d⟩ => by
      obtain ⟨i, rfl⟩ := (calm t).2.2 h hh
      exact ⟨a.step _, b, by rw [distance_starts]; exact d⟩
    look := fun t s c l h0 ⟨a, b, d⟩ => by
      rw [(calm t).1]
      have := distance_look s a h0 w
      refine ⟨a.step _, .inr rfl, ?_⟩
      simp only [Event.sees]
      omega
    act := fun t s c l ⟨a, b, d⟩ => by
      rw [(calm t).2.1]
      refine ⟨a.step .act, ?_, by rw [show s.advance false = s.step .act from rfl, distance_act s w b]; exact d⟩
      simp only [State.advance]
      split
      · exact b
      · next hc => exact .inr (b.resolve_left (by omega))
      · exact b
    seen := fun _ _ _ _ => trivial }
  have := all_keep H beat rounds wait s "" ⟨⟨⟨hn, hi⟩, .inl rfl, .inl (by simp only [h0]; exact Nat.le_refl _)⟩, fun _ _ => trivial⟩
  refine this.mono fun s' ⟨rev, ⟨_, _, hd⟩, _⟩ hl hs => settled (s := s'.state {} rev) rfl w ?_ hs
  omega

/-! ## Examples -/

section Examples

/-- The cluster after some rounds in which every pod starts at once. -/
def calmly (w : Want) : Nat → State → State
  | 0, s => s
  | n + 1, s =>
    let s := s.step (.look w)
    let s := s.run (List.replicate (s.todo.delete.length + s.todo.create) .act)
    calmly w n { s with pods := s.pods.map fun p => if p.phase = .starting then { p with phase := .ready } else p }

def old : State := { pods := (List.range 3).map (⟨·, "a", .ready⟩), next := 3 }
def shape (s : State) : List (Nat × String) := s.pods.map fun p => (p.id, p.rev)

-- An update of three pods, with room for one more: it takes `distance` rounds.
#guard old.distance { rev := "b", replicas := 3 } = 6
#guard shape (calmly { rev := "b", replicas := 3 } 1 old) = [(0, "a"), (1, "a"), (2, "a"), (3, "b")]
#guard shape (calmly { rev := "b", replicas := 3 } 2 old) = [(1, "a"), (2, "a"), (3, "b")]
#guard shape (calmly { rev := "b", replicas := 3 } 6 old) = [(3, "b"), (4, "b"), (5, "b")]
-- With more room it is quicker.
#guard shape (calmly { rev := "b", replicas := 3, surge := 3 } 2 old) = [(3, "b"), (4, "b"), (5, "b")]
-- A pod that crashed is replaced, and one too many removed.
#guard shape (calmly { rev := "a", replicas := 3 } 1 (old.step (.world (.crashes 1)))) = [(0, "a"), (2, "a"), (3, "a")]
#guard shape (calmly { rev := "a", replicas := 2 } 1 old) = [(1, "a"), (2, "a")]
-- An update to a revision that never starts leaves the old one serving.
#guard serving ((((List.replicate 20 [Event.look { rev := "bad", replicas := 3 }, .act]).flatten).foldl State.step old).pods) = 3

end Examples
end Ele.Keep
