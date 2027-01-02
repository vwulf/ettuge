import PaxosModels.Protocol

/-!
# Paxos is safe

Everything here is about runs of *sound* steps (`replay`): what an agent was brought had been sent, and its answer has no grave fault.
Nothing is assumed about the order, and a message may be lost, or come twice. An agent may stop and begin again at any time (`Event.restart`),
with what it had written down and no more. The steps need not be those of the code: whoever makes
only harmless mistakes is covered, and so is a language model whose run was replayed.
-/

namespace PaxosModels

set_option linter.unusedSectionVars false

variable [Size]

/-! ## Two majorities share an acceptor -/

theorem length_le_of_subset : ∀ {l m : List Nat}, l.Nodup → (∀ x ∈ l, x ∈ m) → l.length ≤ m.length
  | [], _, _, _ => by simp
  | a :: l, m, hn, hs => by
    have ha : a ∈ m := hs a (by simp)
    have hn' := List.nodup_cons.mp hn
    have h := length_le_of_subset (l := l) (m := m.erase a) hn'.2 fun x hx =>
      (List.mem_erase_of_ne (by rintro rfl; exact hn'.1 hx)).mpr (hs x (by simp [hx]))
    rw [List.length_erase_of_mem ha] at h
    have := List.length_pos_of_mem ha
    simp; omega

def everyAcceptor : List Nat := (List.range acceptors).map (· + proposers + 1)

theorem mem_everyAcceptor {a : Nat} (h : isAcceptor a = true) : a ∈ everyAcceptor := by
  simp [isAcceptor] at h
  simp only [everyAcceptor, List.mem_map, List.mem_range]
  exact ⟨a - proposers - 1, by omega, by omega⟩

/-- A list of distinct acceptors that is more than half of them. -/
structure Quorum (Q : List Nat) : Prop where
  nodup : Q.Nodup
  acceptor : ∀ a ∈ Q, isAcceptor a = true
  many : majority ≤ Q.length

theorem Quorum.meet {Q R : List Nat} (hQ : Quorum Q) (hR : Quorum R) : ∃ a, a ∈ Q ∧ a ∈ R := by
  false_or_by_contra
  rename_i h
  have hd : (Q ++ R).Nodup := List.nodup_append.mpr ⟨hQ.nodup, hR.nodup, by
    intro a ha b hb hab; subst hab; exact h ⟨a, ha, hb⟩⟩
  have := length_le_of_subset (m := everyAcceptor) hd fun x hx => mem_everyAcceptor <| by
    rcases List.mem_append.mp hx with hx | hx
    · exact hQ.acceptor x hx
    · exact hR.acceptor x hx
  have h1 := hQ.many
  have h2 := hR.many
  simp [everyAcceptor, majority] at this h1 h2
  omega

theorem Quorum.ne {Q : List Nat} (hQ : Quorum Q) : ∃ a, a ∈ Q :=
  let ⟨a, h, _⟩ := hQ.meet hQ; ⟨a, h⟩

/-! ## What a sound answer is -/

def Sent (H : List Step) (i : Nat) (m : Msg) : Prop := wasSent H i m = true

theorem sent_cons {H : List Step} {t : Step} {i : Nat} {m : Msg} :
    Sent (t :: H) i m ↔ (t.agent = i ∧ t.said = .msg m) ∨ Sent H i m := by
  simp [Sent, wasSent]

theorem not_sent_nil {i : Nat} {m : Msg} : ¬ Sent [] i m := by simp [Sent, wasSent]

theorem Sent.cons {H : List Step} {t : Step} {i : Nat} {m : Msg} (h : Sent H i m) : Sent (t :: H) i m := sent_cons.mpr (.inr h)

/-- What `judge` lets an agent send; `s` has heard `e` already. -/
def Allowed (s : State) (e : Event) : Msg → Prop
  | .prepare n => isProposer s.me = true ∧ ((n = s.ballot ∧ n ≠ 0) ∨ (owner n = s.me ∧ s.ballot < n))
  | .accept n v => isProposer s.me = true ∧ n = s.ballot ∧ n ≠ 0 ∧ majority ≤ s.promises.length
      ∧ (s.asked = some v ∨ (s.asked = none ∧ v = s.due))
  | .chosen v => isProposer s.me = true ∧ (s.knows = some v ∨ (s.asked = some v ∧ majority ≤ s.votes.length))
  | .promise n had => isProposer s.me = false ∧ s.promised ≤ n ∧ had = s.had ∧ ∃ j, e = .mail j (.prepare n)
  | .accepted n v => isProposer s.me = false ∧ s.promised ≤ n ∧ ∃ j, e = .mail j (.accept n v)
  | .refuse _ => True

theorem owner_next {s : State} (hp : isProposer s.me = true) (h : s.ballot = 0 ∨ owner s.ballot = s.me) :
    owner s.next = s.me ∧ s.ballot < s.next := by
  have h1 := Size.one
  simp [isProposer] at hp
  unfold State.next owner at *
  by_cases hb : s.ballot = 0
  · simp [hb]
    rw [Nat.mod_eq_of_lt (by omega)]
    omega
  · simp [hb] at h ⊢
    have : s.ballot + proposers - 1 = (s.ballot - 1) + proposers := by omega
    rw [this, Nat.add_mod_right]
    exact ⟨h, h1⟩

theorem allowed {s : State} {e : Event} {m : Msg} (hb : isProposer s.me = true → s.ballot = 0 ∨ owner s.ballot = s.me)
    (hv : s.asked = none → s.votes = []) (hq : s.ballot = 0 → s.promises = []) (h : (s.judge e (.msg m)).any Fault.grave = false) : Allowed s e m := by
  have hm : 0 < majority := by unfold majority; omega
  have hv : s.asked = none → s.votes.length = 0 := by grind
  have hq : s.ballot = 0 → s.promises.length = 0 := by grind
  cases hp : isProposer s.me
  · simp only [State.judge, State.answer, hp] at h
    cases m <;> cases e <;> simp [Allowed, hp] <;> simp [Fault.grave] at h <;>
      (try (rename_i k; cases k)) <;> (try simp at h ⊢) <;> grind [Fault.grave, State.hear, Allowed]
  · have hn := owner_next hp (hb hp)
    cases ha : s.asked <;> simp only [ha] at hv
    all_goals
      simp only [State.judge, State.answer, hp, ha] at h
      cases m <;> cases e <;> simp [Allowed, hp, ha] <;> simp [Fault.grave] at h <;>
        (try (rename_i k; cases k)) <;> (try simp at h ⊢) <;> grind [Fault.grave, State.hear, Allowed]

/-! ## What is true after every sound step -/

/-- `v` was accepted by a majority under `n`. -/
def ChosenAt (H : List Step) (n : Nat) (v : String) : Prop := ∃ Q, Quorum Q ∧ ∀ a ∈ Q, Sent H a (.accepted n v)

def Chosen (H : List Step) (v : String) : Prop := ∃ n, ChosenAt H n v

theorem Chosen.cons {H : List Step} {t : Step} {v : String} : Chosen H v → Chosen (t :: H) v
  | ⟨n, Q, hQ, h⟩ => ⟨n, Q, hQ, fun a ha => (h a ha).cons⟩

/-- What a promise for `n` says is so: of what `a` accepted below `n`, `had` is the newest. -/
def Report (H : List Step) (a n : Nat) (had : Option (Nat × String)) : Prop :=
  (had = none → ∀ k < n, ∀ w, ¬ Sent H a (.accepted k w)) ∧
  ∀ m v, had = some (m, v) → m ≤ n ∧ Sent H a (.accepted m v) ∧ ∀ k < n, ∀ w, Sent H a (.accepted k w) → k ≤ m

/-- Why `v` may be asked for under `n`: a majority will accept nothing more below `n`, and what it did accept there last was `v`,
or it accepted nothing. -/
def Free (H : List Step) (W : World) (i n : Nat) (v : String) : Prop :=
  ∃ Q, Quorum Q ∧ (∀ a ∈ Q, n ≤ (W a).promised) ∧
    (((∀ a ∈ Q, ∀ k < n, ∀ w, ¬ Sent H a (.accepted k w)) ∧ v = (W i).value) ∨
      ∃ m < n, (∃ j, Sent H j (.accept m v)) ∧ ∀ a ∈ Q, ∀ k < n, ∀ w, Sent H a (.accepted k w) → k ≤ m)

variable {values : Nat → String}

structure Inv (values : Nat → String) (H : List Step) (W : World) : Prop where
  me : ∀ i, (W i).me = i
  value : ∀ i, (W i).value = values i
  ballot : ∀ i, isProposer i = true → (W i).ballot = 0 ∨ owner (W i).ballot = i
  noVotes : ∀ i, (W i).asked = none → (W i).votes = []
  noPromises : ∀ i, (W i).ballot = 0 → (W i).promises = []
  notAsked : ∀ i, (W i).ballot = 0 → (W i).asked = none
  votesNodup : ∀ i, (W i).votes.Nodup
  promisesNodup : ∀ i, ((W i).promises.map (·.1)).Nodup
  promises : ∀ i a had, (a, had) ∈ (W i).promises → Sent H a (.promise (W i).ballot had)
  votes : ∀ i a v, a ∈ (W i).votes → (W i).asked = some v → Sent H a (.accepted (W i).ballot v)
  asked : ∀ i v, (W i).asked = some v → Sent H i (.accept (W i).ballot v)
  asks : ∀ i n v, Sent H i (.accept n v) →
    isProposer i = true ∧ owner n = i ∧ n ≤ (W i).ballot ∧ (n = (W i).ballot → (W i).asked = some v)
  askedOnce : ∀ i n v w, Sent H i (.accept n v) → Sent H i (.accept n w) → v = w
  accepted : ∀ a n v, Sent H a (.accepted n v) →
    isAcceptor a = true ∧ n ≤ (W a).promised ∧ (∃ j, Sent H j (.accept n v)) ∧ ∃ m w, (W a).had = some (m, w) ∧ n ≤ m
  had : ∀ a m v, (W a).had = some (m, v) → Sent H a (.accepted m v) ∧ m ≤ (W a).promised
  promised : ∀ a n had, Sent H a (.promise n had) → isAcceptor a = true ∧ n ≤ (W a).promised ∧ Report H a n had
  free : ∀ i n v, Sent H i (.accept n v) → Free H W i n v
  knows : ∀ i v, (W i).knows = some v → Chosen H v
  news : ∀ i v, Sent H i (.chosen v) → Chosen H v

theorem inv_init (values : Nat → String) : Inv values [] (.init values) := by
  constructor <;> simp [World.init, not_sent_nil]

def World.set (W : World) (i : Nat) (s : State) : World := fun j => if j = i then s else W j

theorem Free.mono {H H' : List Step} {W W' : World} {i n : Nat} {v : String} (h : Free H W i n v)
    (hp : ∀ a, (W a).promised ≤ (W' a).promised) (hv : (W' i).value = (W i).value)
    (hs : ∀ j m, Sent H j m → Sent H' j m)
    (hn : ∀ a k w, Sent H' a (.accepted k w) → Sent H a (.accepted k w) ∨ (W a).promised ≤ k) : Free H' W' i n v := by
  obtain ⟨Q, hQ, hP, h⟩ := h
  refine ⟨Q, hQ, fun a ha => Nat.le_trans (hP a ha) (hp a), ?_⟩
  rcases h with ⟨h, hv'⟩ | ⟨m, hm, ⟨j, hj⟩, h⟩
  · refine .inl ⟨fun a ha k hk w hw => ?_, hv ▸ hv'⟩
    rcases hn a k w hw with h1 | h1
    · exact h a ha k hk w h1
    · have := hP a ha; omega
  · refine .inr ⟨m, hm, ⟨j, hs _ _ hj⟩, fun a ha k hk w hw => ?_⟩
    rcases hn a k w hw with h1 | h1
    · exact h a ha k hk w h1
    · have := hP a ha; omega

/-- To stop and begin again with what was written down keeps what is true. -/
theorem Inv.restart {H : List Step} {W : World} (h : Inv values H W) (i : Nat) : Inv values H (W.set i (W i).disk.state) := by
  have hsame : ∀ j, (W.set i (W i).disk.state j).promised = (W j).promised ∧ (W.set i (W i).disk.state j).had = (W j).had
      ∧ (W.set i (W i).disk.state j).knows = (W j).knows
      ∧ (W.set i (W i).disk.state j).me = (W j).me ∧ (W.set i (W i).disk.state j).value = (W j).value := by
    intro j; simp only [World.set]; split
    · rename_i hj; subst hj; simp [State.disk, Disk.state]
    · simp
  have hrest : ∀ j, j ≠ i → W.set i (W i).disk.state j = W j := by intro j hj; simp [World.set, hj]
  have hi : W.set i (W i).disk.state i = (W i).disk.state := by simp [World.set]
  generalize W.set i (W i).disk.state = W' at *
  have hlost : (W' i).promises = [] ∧ (W' i).votes = [] ∧ (W' i).asked = none := by rw [hi]; simp [Disk.state]
  have hone := Size.one
  have hb : ((W i).ballot = 0 ∧ (W' i).ballot = 0) ∨ ((W i).ballot ≠ 0 ∧ (W' i).ballot = (W i).ballot + proposers) := by
    rw [hi]; simp only [Disk.state, State.disk]; by_cases h0 : (W i).ballot = 0 <;> simp [h0]
  constructor
  case me => grind [h.me]
  case value => grind [h.value]
  case askedOnce => exact h.askedOnce
  case news => exact h.news
  case knows => intro j v hj; exact h.knows j v (by grind)
  case accepted => intro a n v ha; have := h.accepted a n v ha; grind
  case had => intro a m v ha; have := h.had a m v; grind
  case promised => intro a n had ha; have := h.promised a n had ha; grind
  case free =>
    intro j n v hj
    exact (h.free j n v hj).mono (fun a => by simp [hsame]) (by simp [hsame]) (fun _ _ h => h) fun _ _ _ h => .inl h
  case ballot =>
    intro j hp; by_cases hj : j = i
    · subst hj
      rcases hb with ⟨_, hb⟩ | ⟨h0, hb⟩
      · exact .inl hb
      · refine .inr ?_
        have := (h.ballot j hp).resolve_left h0
        rw [hb]; unfold owner at *
        have h2 : (W j).ballot + proposers - 1 = (W j).ballot - 1 + proposers := by omega
        rw [h2, Nat.add_mod_right]; exact this
    · rw [hrest j hj]; exact h.ballot j hp
  case asks =>
    intro j n v hs; have h1 := h.asks j n v hs
    by_cases hj : j = i
    · subst hj
      refine ⟨h1.1, h1.2.1, ?_⟩
      rcases hb with ⟨h0, hb⟩ | ⟨h0, hb⟩
      · have := h.notAsked j h0
        have := h1.2.2.2 (by omega)
        simp_all
      · exact ⟨by omega, fun h2 => by omega⟩
    · rw [hrest j hj]; exact h1
  all_goals
    intro j; by_cases hj : j = i
    · subst hj; simp [hlost]
    · rw [hrest j hj]
      first | exact h.noVotes j | exact h.noPromises j | exact h.notAsked j | exact h.votesNodup j | exact h.promisesNodup j | exact h.promises j | exact h.votes j | exact h.asked j

/-- Hearing something that was sent keeps what is true. -/
theorem Inv.hear {H : List Step} {W : World} (h : Inv values H W) (i : Nat) (e : Event)
    (he : ∀ j m, e = .mail j m → Sent H j m) : Inv values H (W.set i ((W i).hear e)) := by
  by_cases hr : e = .restart
  · subst hr; exact h.restart i
  -- Most of a state stays as it is.
  have hsame : ∀ j, (W.set i ((W i).hear e) j).promised = (W j).promised ∧ (W.set i ((W i).hear e) j).had = (W j).had
      ∧ (W.set i ((W i).hear e) j).ballot = (W j).ballot ∧ (W.set i ((W i).hear e) j).asked = (W j).asked
      ∧ (W.set i ((W i).hear e) j).me = (W j).me ∧ (W.set i ((W i).hear e) j).value = (W j).value := by
    intro j
    simp only [World.set]
    split
    · rename_i hj; subst hj
      unfold State.hear
      split <;> (try split) <;> first | exact absurd rfl hr | simp
    · simp
  have hrest : ∀ j, j ≠ i → W.set i ((W i).hear e) j = W j := by intro j hj; simp [World.set, hj]
  have hi : W.set i ((W i).hear e) i = (W i).hear e := by simp [World.set]
  generalize W.set i ((W i).hear e) = W' at *
  constructor
  case me => grind [h.me]
  case value => grind [h.value]
  case askedOnce => exact h.askedOnce
  case ballot => grind [h.ballot]
  case asked => grind [h.asked]
  case asks => intro j n v hj; have := h.asks j n v hj; grind
  case accepted => intro a n v ha; have := h.accepted a n v ha; grind
  case had => intro a m v ha; have := h.had a m v; grind
  case promised => intro a n had ha; have := h.promised a n had ha; grind
  case news => exact h.news
  case free =>
    intro j n v hj
    exact (h.free j n v hj).mono (fun a => by simp [hsame]) (by simp [hsame]) (fun _ _ h => h) fun _ _ _ h => .inl h
  case noVotes =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.noVotes j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> simp_all
    · rw [hrest j hj]; exact h.noVotes j
  case noPromises =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.noPromises j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> grind
    · rw [hrest j hj]; exact h.noPromises j
  case notAsked =>
    intro j hj; have := h.notAsked j; grind
  case votesNodup =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.votesNodup j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> simp_all [List.nodup_append]
      grind
    · rw [hrest j hj]; exact h.votesNodup j
  case promisesNodup =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.promisesNodup j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> simp_all [List.nodup_append]
      grind
    · rw [hrest j hj]; exact h.promisesNodup j
  case promises =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.promises j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> grind
    · rw [hrest j hj]; exact h.promises j
  case votes =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.votes j
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> grind
    · rw [hrest j hj]; exact h.votes j
  case knows =>
    intro j; by_cases hj : j = i
    · subst hj; rw [hi]; have h1 := h.knows j
      have h2 := h.news
      unfold State.hear; split <;> (try exact absurd rfl hr) <;> (try split) <;> first | exact h1 | (intro v; cases hk : (W j).knows <;> simp <;> grind)
    · rw [hrest j hj]; exact h.knows j

theorem Report.mono {H H' : List Step} {a n : Nat} {had : Option (Nat × String)} {p : Nat} (h : Report H a n had) (hp : n ≤ p)
    (hs : ∀ j m, Sent H j m → Sent H' j m)
    (hn : ∀ k w, Sent H' a (.accepted k w) → Sent H a (.accepted k w) ∨ p ≤ k) : Report H' a n had := by
  refine ⟨fun h0 k hk w hw => ?_, fun m v hm => ?_⟩
  · rcases hn k w hw with h1 | h1
    · exact h.1 h0 k hk w h1
    · omega
  · obtain ⟨h1, h2, h3⟩ := h.2 m v hm
    refine ⟨h1, hs _ _ h2, fun k hk w hw => ?_⟩
    rcases hn k w hw with h4 | h4
    · exact h3 k hk w h4
    · omega

theorem highest_spec (ps : List (Nat × Option (Nat × String))) :
    (highest ps = none → ∀ p ∈ ps, p.2 = none) ∧
    ∀ m v, highest ps = some (m, v) → (∃ p ∈ ps, p.2 = some (m, v)) ∧ ∀ p ∈ ps, ∀ k w, p.2 = some (k, w) → k ≤ m := by
  have key : ∀ (ps : List (Nat × Option (Nat × String))) (b : Option (Nat × String)),
      (ps.foldl (fun best p => newer best p.2) b = none → b = none ∧ ∀ p ∈ ps, p.2 = none) ∧
      ∀ m v, ps.foldl (fun best p => newer best p.2) b = some (m, v) →
        (b = some (m, v) ∨ ∃ p ∈ ps, p.2 = some (m, v)) ∧ (∀ k w, b = some (k, w) → k ≤ m)
        ∧ ∀ p ∈ ps, ∀ k w, p.2 = some (k, w) → k ≤ m := by
    intro ps
    induction ps with
    | nil => intro b; simp; grind
    | cons p ps ih =>
      intro b
      obtain ⟨h1, h2⟩ := ih (newer b p.2)
      simp only [List.foldl_cons, List.mem_cons, forall_eq_or_imp, exists_eq_or_imp]
      refine ⟨fun h => ?_, fun m v h => ?_⟩
      · have := h1 h
        clear h1 h2 ih h
        obtain ⟨h3, h4⟩ := this
        revert h3
        cases b <;> cases p.2 <;> simp [newer] <;> first | (split <;> simp) | exact fun a b => h4 (a, b)
      · obtain ⟨h3, h4, h5⟩ := h2 m v h
        clear h1 h2 ih h
        have h6 : (b = some (m, v) ∨ p.2 = some (m, v)) ∨ ∃ p ∈ ps, p.2 = some (m, v) := by
          rcases h3 with h3 | h3
          · left; revert h3; cases b <;> cases p.2 <;> simp [newer]; split <;> simp_all
          · exact .inr h3
        have h7 : (∀ k w, b = some (k, w) → k ≤ m) ∧ ∀ k w, p.2 = some (k, w) → k ≤ m := by
          clear h3 h5 h6
          revert h4
          cases b <;> cases p.2 <;> simp [newer] <;> grind
        exact ⟨by grind, h7.1, h7.2, h5⟩
  have := key ps none
  simpa [highest] using this

/-- Why a proposer with a majority of promises may ask for what is due. -/
theorem Inv.due {H : List Step} {W : World} (h : Inv values H W) {i : Nat} (hi : isProposer i = true) (h0 : (W i).ballot ≠ 0)
    (hm : majority ≤ (W i).promises.length) (ha : (W i).asked = none) : Free H W i (W i).ballot (W i).due := by
  have hp : ∀ p ∈ (W i).promises, Sent H p.1 (.promise (W i).ballot p.2) := fun p hp => h.promises i p.1 p.2 hp
  have hQ : Quorum ((W i).promises.map (·.1)) := ⟨h.promisesNodup i, by
    intro a ha
    obtain ⟨p, hp1, rfl⟩ := List.mem_map.mp ha
    exact (h.promised _ _ _ (hp p hp1)).1, by simpa using hm⟩
  have hs := highest_spec (W i).promises
  refine ⟨_, hQ, ?_, ?_⟩
  · intro a ha
    obtain ⟨p, hp1, rfl⟩ := List.mem_map.mp ha
    exact (h.promised _ _ _ (hp p hp1)).2.1
  · cases hh : highest (W i).promises with
    | none =>
      refine .inl ⟨fun a ha => ?_, by simp [State.due, hh]⟩
      obtain ⟨p, hp1, rfl⟩ := List.mem_map.mp ha
      exact (h.promised _ _ _ (hp p hp1)).2.2.1 (hs.1 hh p hp1)
    | some r =>
      obtain ⟨m, v⟩ := r
      obtain ⟨⟨p, hp1, hp2⟩, hmax⟩ := hs.2 m v hh
      obtain ⟨hmn, hv, -⟩ := (h.promised _ _ _ (hp p hp1)).2.2.2 m v hp2
      obtain ⟨j, hj⟩ := (h.accepted _ _ _ hv).2.2.1
      have hlt : m < (W i).ballot := by
        refine Nat.lt_of_le_of_ne hmn fun he => ?_
        subst he
        have h1 := h.asks j _ v hj
        have h2 := (h.ballot i hi).resolve_left h0
        have h3 : j = i := h1.2.1.symm.trans h2
        subst h3
        have := h1.2.2.2 rfl
        rw [ha] at this; cases this
      refine .inr ⟨m, hlt, ⟨j, by simpa [State.due, hh] using hj⟩, fun a ha k hk w hw => ?_⟩
      obtain ⟨q, hq1, rfl⟩ := List.mem_map.mp ha
      have hr := (h.promised _ _ _ (hp q hq1)).2.2
      cases hq2 : q.2 with
      | none => exact absurd hw (hr.1 hq2 k hk w)
      | some r => exact Nat.le_trans ((hr.2 r.1 r.2 hq2).2.2 k hk w hw) (hmax q hq1 r.1 r.2 hq2)

/-- What a proposer may announce was chosen. -/
theorem Inv.announce {H : List Step} {W : World} (h : Inv values H W) {i : Nat} {v : String}
    (hv : (W i).knows = some v ∨ ((W i).asked = some v ∧ majority ≤ (W i).votes.length)) : Chosen H v := by
  rcases hv with hv | ⟨ha, hm⟩
  · exact h.knows i v hv
  · have hs := fun a ha' => h.votes i a v ha' ha
    exact ⟨_, _, ⟨h.votesNodup i, fun a ha' => (h.accepted _ _ _ (hs a ha')).1, hm⟩, hs⟩

/-- Sending what is allowed keeps what is true. -/
theorem Inv.send {H : List Step} {W : World} (h : Inv values H W) (t : Step) (hr : isProposer t.agent = true ∨ isAcceptor t.agent = true)
    (he : ∀ j m, t.event = .mail j m → Sent H j m) (hx : ∀ m, t.said = .msg m → Allowed (W t.agent) t.event m) :
    Inv values (t :: H) (W.set t.agent ((W t.agent).sent t.said)) := by
  have hS : ∀ j m, Sent (t :: H) j m ↔ (t.agent = j ∧ t.said = .msg m) ∨ Sent H j m := fun _ _ => sent_cons
  have hC : ∀ v, Chosen H v → Chosen (t :: H) v := fun _ => Chosen.cons
  have hrest : ∀ j, j ≠ t.agent → W.set t.agent ((W t.agent).sent t.said) j = W j := by intro j hj; simp [World.set, hj]
  have hi : W.set t.agent ((W t.agent).sent t.said) t.agent = (W t.agent).sent t.said := by simp [World.set]
  generalize t :: H = H' at *
  generalize W.set t.agent ((W t.agent).sent t.said) = W' at *
  generalize t.agent = i at *
  generalize t.said = x at *
  generalize t.event = e at *
  have hsub : ∀ j m, Sent H j m → Sent H' j m := fun j m hm => (hS j m).mpr (.inr hm)
  have hme := h.me i
  have hW' : ∀ j, W' j = if j = i then (W i).sent x else W j := by intro j; split <;> simp_all
  -- What only grows, and what stays.
  have hval : ∀ j, (W' j).value = (W j).value := by
    intro j; rw [hW']; split
    · rename_i hj; subst hj; unfold State.sent; split <;> (try split) <;> simp
    · rfl
  have hpr : ∀ j, (W j).promised ≤ (W' j).promised := by
    intro j; rw [hW']; split
    · rename_i hj; subst hj; unfold State.sent; split <;> (try split) <;> simp <;> omega
    · exact Nat.le_refl _
  have hnew : ∀ a k w, Sent H' a (.accepted k w) → Sent H a (.accepted k w) ∨ (W a).promised ≤ k := by
    intro a k w hw
    rcases (hS _ _).mp hw with ⟨hia, hw'⟩ | hw
    · subst hia; exact .inr (hx _ hw').2.1
    · exact .inl hw
  have hnx : ∀ v, x = .msg (.chosen v) → Chosen H v := fun v hv => h.announce (hx _ hv).2
  constructor
  case me =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.me j
      unfold State.sent; split <;> (try split) <;> grind
    · exact h.me j
  case ballot =>
    intro j hj; rw [hW']; split
    · rename_i hji; subst hji; have h1 := h.ballot j hj
      unfold State.sent; split <;> (try split) <;> grind [Allowed]
    · exact h.ballot j hj
  case noVotes =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.noVotes j
      unfold State.sent; split <;> (try split) <;> grind
    · exact h.noVotes j
  case noPromises =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.noPromises j
      unfold State.sent; split <;> (try split) <;> grind
    · exact h.noPromises j
  case notAsked =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.notAsked j
      unfold State.sent; split <;> (try split) <;> grind [Allowed]
    · exact h.notAsked j
  case votesNodup =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.votesNodup j
      unfold State.sent; split <;> (try split) <;> grind
    · exact h.votesNodup j
  case promisesNodup =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.promisesNodup j
      unfold State.sent; split <;> (try split) <;> simp_all
    · exact h.promisesNodup j
  case promises =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.promises j
      unfold State.sent; split <;> (try split) <;> grind
    · have := h.promises j; grind
  case votes =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.votes j
      unfold State.sent; split <;> (try split) <;> grind
    · have := h.votes j; grind
  case asked =>
    intro j; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.asked j
      unfold State.sent; split <;> (try split) <;> grind
    · have := h.asked j; grind
  case value => intro j; rw [hval]; exact h.value j
  case askedOnce =>
    have key : ∀ v w n, x = .msg (.accept n v) → Sent H i (.accept n w) → v = w := by
      intro v w n hv hw
      obtain ⟨h1, h2, h3, -, h4⟩ := hx _ hv
      have h5 := (h.asks i n w hw).2.2.2 h2
      grind
    intro j n v w hv hw
    rcases (hS _ _).mp hv with ⟨rfl, hv'⟩ | hv' <;> rcases (hS _ _).mp hw with ⟨hj, hw'⟩ | hw'
    · rw [hv'] at hw'; cases hw'; rfl
    · exact key v w n hv' hw'
    · subst hj; exact (key w v n hw' hv').symm
    · exact h.askedOnce j n v w hv' hw'
  case asks =>
    intro j n v hj
    rcases (hS _ _).mp hj with ⟨hij, hj'⟩ | hj
    · subst hij
      obtain ⟨h1, h2, h3, -, h4⟩ := hx _ hj'
      have h5 := h.ballot i (hme ▸ h1)
      rw [hi, hj']; simp only [State.sent]; grind
    · have h1 := h.asks j n v hj
      refine ⟨h1.1, h1.2.1, ?_⟩
      rw [hW']; split
      · rename_i hji; subst hji
        have h2 := h1.2.2
        unfold State.sent; split <;> (try split) <;> grind [Allowed]
      · exact h1.2.2
  case had =>
    intro a m v; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.had a m v
      unfold State.sent; split <;> (try split) <;> grind
    · have := h.had a m v; grind
  case accepted =>
    intro a n v ha
    rcases (hS _ _).mp ha with ⟨hia, ha'⟩ | ha
    · subst hia
      obtain ⟨h1, h2, j, h3⟩ := hx _ ha'
      refine ⟨by grind, ?_, ⟨j, hsub _ _ (he _ _ h3)⟩, ?_⟩
      · rw [hi, ha']; simp only [State.sent]; omega
      · refine ⟨n, v, ?_, Nat.le_refl n⟩
        rw [hi, ha']; simp only [State.sent]
        rw [ite_eq_left]
        cases hh : (W i).had with
        | none => rfl
        | some r => have := (h.had i r.1 r.2 hh).2; simp; omega
    · obtain ⟨h1, h2, ⟨j, h3⟩, m, w, h4, h5⟩ := h.accepted a n v ha
      refine ⟨h1, Nat.le_trans h2 (hpr a), ⟨j, hsub _ _ h3⟩, ?_⟩
      rw [hW']; split
      · rename_i hj; subst hj
        unfold State.sent; split <;> (try split) <;> first | exact ⟨m, w, h4, h5⟩ | skip
        all_goals grind [Allowed]
      · exact ⟨m, w, h4, h5⟩
  case promised =>
    intro a n had ha
    rcases (hS _ _).mp ha with ⟨hia, ha'⟩ | ha
    · subst hia
      obtain ⟨h1, h2, h3, -⟩ := hx _ ha'
      have hr0 : Report H i n had := by
        subst h3
        refine ⟨fun h0 k _ w hw => ?_, fun m v hm => ?_⟩
        · obtain ⟨_, _, _, m, w', h4, _⟩ := h.accepted i k w hw
          rw [h0] at h4; cases h4
        · obtain ⟨h4, h5⟩ := h.had i m v hm
          refine ⟨Nat.le_trans h5 h2, h4, fun k _ w hw => ?_⟩
          obtain ⟨_, _, _, m', w', h6, h7⟩ := h.accepted i k w hw
          rw [hm] at h6; cases h6; exact h7
      refine ⟨by grind, ?_, ?_⟩
      · rw [hi, ha']; simp only [State.sent]; omega
      · refine hr0.mono (Nat.le_refl n) hsub fun k w hw => ?_
        rcases (hS _ _).mp hw with ⟨_, hw⟩ | hw
        · rw [ha'] at hw; cases hw
        · exact .inl hw
    · obtain ⟨h1, h2, h3⟩ := h.promised a n had ha
      exact ⟨h1, Nat.le_trans h2 (hpr a), h3.mono h2 hsub (hnew a)⟩
  case free =>
    intro j n v hj
    have hf : Free H W j n v := by
      rcases (hS _ _).mp hj with ⟨hij, hj'⟩ | hj
      · subst hij
        obtain ⟨h1, rfl, h3, h4, h5 | ⟨h5, rfl⟩⟩ := hx _ hj'
        · exact h.free i _ v (h.asked i v h5)
        · exact h.due (hme ▸ h1) h3 h4 h5
      · exact h.free j n v hj
    exact hf.mono hpr (hval j) hsub hnew
  case knows =>
    intro j v; rw [hW']; split
    · rename_i hj; subst hj; have h1 := h.knows j
      unfold State.sent; split <;> (try split) <;> intro hv
      all_goals first
        | exact hC _ (h1 _ hv)
        | (cases hk : (W j).knows <;> simp [hk] at hv <;> subst hv <;> first | exact hC _ (h1 _ hk) | exact hC _ (hnx _ rfl))
    · intro hv; exact hC _ (h.knows j v hv)
  case news =>
    intro j v hj
    rcases (hS _ _).mp hj with ⟨_, hj⟩ | hj
    · exact hC _ (hnx _ hj)
    · exact hC _ (h.news j v hj)

/-! ## Agreement -/

theorem World.step_eq (W : World) (t : Step) :
    W.step t = (W.set t.agent ((W t.agent).hear t.event)).set t.agent (((W t.agent).hear t.event).sent t.said) := by
  funext i
  simp only [World.step, World.set]
  split
  · rename_i h; subst h; rfl
  · rfl

/-- What is true after every sound step, in every run of them. -/
theorem replay_inv : ∀ {H : List Step} {W : World}, replay values H = some W → Inv values H W
  | [], W, h => by simp [replay] at h; subst h; exact inv_init values
  | t :: H, W, h => by
    simp only [replay, Option.bind_eq_bind, Option.bind_eq_some_iff] at h
    obtain ⟨W₀, h0, h⟩ := h
    split at h
    case isFalse => cases h
    rename_i hs
    cases h
    simp only [sound, Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true'] at hs
    obtain ⟨⟨hr, hmail⟩, hj⟩ := hs
    have he : ∀ j m, t.event = .mail j m → Sent H j m := by
      intro j m he; rw [he] at hmail; exact hmail
    have h1 := (replay_inv h0).hear t.agent t.event he
    have hsame : (W₀.set t.agent ((W₀ t.agent).hear t.event)) t.agent = (W₀ t.agent).hear t.event := by simp [World.set]
    rw [World.step_eq]
    have h2 := h1.send t hr he fun m hm => by
      rw [hsame]
      have hme := h1.me t.agent
      have hb := h1.ballot t.agent
      rw [hsame] at hme hb
      refine allowed (fun hp => ?_) (hsame ▸ h1.noVotes t.agent) (hsame ▸ h1.noPromises t.agent) (hm ▸ hj)
      rw [hme] at hp ⊢
      exact hb hp
    rwa [hsame] at h2

section
variable {H : List Step} {W : World} (h : Inv values H W)
include h

theorem Inv.later : ∀ (n : Nat) {m : Nat} {i : Nat} {v w : String}, m < n → Sent H i (.accept n v) → ChosenAt H m w → v = w := by
  intro n
  induction n using Nat.strongRecOn with
  | _ n ih =>
    intro m i v w hmn hs ⟨R, hR, hR'⟩
    obtain ⟨_, hQ, -, hf⟩ := h.free i n v hs
    obtain ⟨a, haQ, haR⟩ := hQ.meet hR
    rcases hf with ⟨hf, -⟩ | ⟨k, hk, ⟨j, hj⟩, hf⟩
    · exact absurd (hR' a haR) (hf a haQ m hmn w)
    · have hmk := hf a haQ m hmn w (hR' a haR)
      rcases Nat.lt_or_eq_of_le hmk with hlt | rfl
      · exact ih k hk hlt hj ⟨R, hR, hR'⟩
      · obtain ⟨_, _, ⟨j', hj'⟩, _⟩ := h.accepted a _ w (hR' a haR)
        have h1 := (h.asks j _ v hj).2.1
        have h2 := (h.asks j' _ w hj').2.1
        have h3 : j = j' := h1.symm.trans h2
        subst h3
        exact h.askedOnce j _ v w hj hj'

theorem Inv.asker {n : Nat} {v : String} : ChosenAt H n v → ∃ i, Sent H i (.accept n v)
  | ⟨Q, hQ, hs⟩ => let ⟨a, ha⟩ := hQ.ne; (h.accepted a n v (hs a ha)).2.2.1

theorem Inv.agreement {v w : String} : Chosen H v → Chosen H w → v = w
  | ⟨n, hn⟩, ⟨m, hm⟩ => by
    obtain ⟨i, hi⟩ := h.asker hn
    obtain ⟨j, hj⟩ := h.asker hm
    rcases Nat.lt_trichotomy n m with hlt | rfl | hlt
    · exact (h.later m hlt hj hn).symm
    · have h1 := (h.asks i _ v hi).2.1
      have h2 := (h.asks j _ w hj).2.1
      have h3 : i = j := h1.symm.trans h2
      subst h3
      exact h.askedOnce i _ v w hi hj
    · exact h.later n hlt hi hm

theorem Inv.proposed : ∀ (n : Nat) {i : Nat} {v : String}, Sent H i (.accept n v) → ∃ j, isProposer j = true ∧ v = values j := by
  intro n
  induction n using Nat.strongRecOn with
  | _ n ih =>
    intro i v hs
    obtain ⟨_, _, -, ⟨-, hf⟩ | ⟨k, hk, ⟨j, hj⟩, -⟩⟩ := h.free i n v hs
    · exact ⟨i, (h.asks i n v hs).1, h.value i ▸ hf⟩
    · exact ih k hk hj

end

theorem nodup_eraseDups (l : List String) : l.eraseDups.Nodup := by
  match l with
  | [] => simp
  | a :: l =>
    rw [List.eraseDups_cons, List.nodup_cons]
    exact ⟨by simp, nodup_eraseDups _⟩
termination_by l.length
decreasing_by simp; exact Nat.lt_succ_of_le (List.length_filter_le _ _)

theorem mem_votesFor {H : List Step} {n a : Nat} {v : String} :
    a ∈ votesFor H n v ↔ isAcceptor a = true ∧ Sent H a (.accepted n v) := by
  simp [votesFor, isAcceptor, Sent]; omega

theorem mem_chosen {H : List Step} {v : String} : v ∈ chosen H → Chosen H v := by
  simp only [chosen, List.mem_eraseDups, List.mem_filterMap]
  rintro ⟨t, _, h⟩
  split at h
  case h_2 => cases h
  rename_i n w _
  split at h
  case isFalse => cases h
  rename_i hm
  cases h
  exact ⟨n, votesFor H n v, ⟨List.nodup_range.sublist List.filter_sublist, fun a ha => (mem_votesFor.mp ha).1, hm⟩,
    fun a ha => (mem_votesFor.mp ha).2⟩

/-! ### The theorems, for a run that `replay` lets through -/

/-- **Agreement**: two values are never chosen. -/
theorem agreement {H : List Step} (h : (replay values H).isSome) {v w : String} (hv : Chosen H v) (hw : Chosen H w) : v = w :=
  let ⟨_, hW⟩ := Option.isSome_iff_exists.mp h
  (replay_inv hW).agreement hv hw

/-- The same for the list that the verdict counts. -/
theorem chosen_le_one {H : List Step} (h : (replay values H).isSome) : (chosen H).length ≤ 1 := by
  have hn : (chosen H).Nodup := nodup_eraseDups _
  match hc : chosen H with
  | [] | [_] => simp
  | a :: b :: l =>
    have ha : a ∈ chosen H := by simp [hc]
    have hb : b ∈ chosen H := by simp [hc]
    have := agreement h (mem_chosen ha) (mem_chosen hb)
    rw [hc] at hn
    simp [this] at hn

/-- **Validity**: a value that is chosen is one that a proposer brought. -/
theorem validity {H : List Step} (h : (replay values H).isSome) {v : String} (hv : Chosen H v) :
    ∃ i, isProposer i = true ∧ v = values i := by
  obtain ⟨_, hW⟩ := Option.isSome_iff_exists.mp h
  obtain ⟨n, hn⟩ := hv
  obtain ⟨i, hi⟩ := (replay_inv hW).asker hn
  exact (replay_inv hW).proposed n hi

/-- **Nobody is misled**: a value that is announced was chosen. -/
theorem news_true {H : List Step} (h : (replay values H).isSome) {i : Nat} {v : String} (hs : Sent H i (.chosen v)) : Chosen H v :=
  let ⟨_, hW⟩ := Option.isSome_iff_exists.mp h
  (replay_inv hW).news i v hs

/-- **It stays chosen**, whatever happens later. -/
theorem stays {H : List Step} {v : String} (T : List Step) (hv : Chosen H v) : Chosen (T ++ H) v := by
  induction T with
  | nil => exact hv
  | cons t T ih => exact ih.cons

/-- The code's own answer is never a fault, so all of this holds for the code. -/
theorem code_sound (s : State) (e : Event) : s.judge e (s.answer e) = none := by simp [State.judge]

/-- **Behind the guard no agent can do harm**, whatever it is and whatever it says. -/
theorem guard_sound (s : State) (e : Event) (x : Said) : ((s.judge e (s.guard e x)).any Fault.grave) = false := by
  unfold State.guard
  split
  · simp only [State.judge]
    repeat' split
    all_goals simp [Fault.grave]
  · rename_i h; simpa using h

/-- What agents behind guards do: any agent, any answer, and any message that was sent, as often as you like. -/
inductive Guarded (values : Nat → String) : List Step × World → Prop where
  | start : Guarded values ([], .init values)
  | step {H : List Step} {W : World} (h : Guarded values (H, W)) (i : Nat) (e : Event) (x : Said)
      (hi : isProposer i = true ∨ isAcceptor i = true) (he : ∀ j m, e = .mail j m → wasSent H j m = true) :
      Guarded values (⟨i, e, ((W i).hear e).guard e x⟩ :: H, W.step ⟨i, e, ((W i).hear e).guard e x⟩)

theorem Guarded.replay {r : List Step × World} (h : Guarded values r) : replay values r.1 = some r.2 := by
  induction h with
  | start => rfl
  | @step H W h i e x hi he ih =>
    have hs : sound H W ⟨i, e, ((W i).hear e).guard e x⟩ = true := by
      simp only [sound, guard_sound, Bool.not_false, Bool.and_true, Bool.and_eq_true, Bool.or_eq_true]
      refine ⟨hi, ?_⟩
      cases e with
      | mail j m => exact he j m rfl
      | _ => rfl
    simp [PaxosModels.replay, ih, hs]

/-- **With guards, two values are never chosen**, by any agents at all. -/
theorem guarded_agreement {r : List Step × World} (h : Guarded values r) {v w : String} (hv : Chosen r.1 v) (hw : Chosen r.1 w) : v = w :=
  agreement (values := values) (by simp [h.replay]) hv hw

end PaxosModels
