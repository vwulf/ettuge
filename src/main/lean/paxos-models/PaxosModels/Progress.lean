import PaxosModels.Proof

/-!
# When Paxos chooses

No protocol can promise that a value is chosen: two proposers can interrupt each other for ever. What can be proved has two parts.

* `exchange_chooses`: if one proposer, with a number above all others, and a majority of acceptors get each other's messages before
  anybody else interferes, a value is chosen. That is so after any sound run, whatever went wrong in it.
* Rival proposers wait for a random time before they try (`Play`). In a round in which one of them is first by itself, its messages are
  through before the next one begins. So a run of `n` rounds can only fail if no round had a single first one, and of all ways to pick, that is
  the share `(unlucky / all) ^ n` (`runs_unlucky`, `runs_all`), which goes below any bound (`surely`).

What is assumed is in `Play.round`: a step of the waiting time is longer than one exchange takes, a majority is up in a lucky round,
every round uses its own numbers, and the picks are uniform and independent of everything else. In unlucky rounds anything sound may happen.
-/

set_option linter.unusedSectionVars false

namespace PaxosModels

variable [Size] {values : Nat → String}

/-- Bring these events to these agents, in this order. Each answers as the protocol says. -/
def bring : List (Nat × Event) → List Step × World → List Step × World
  | [], r => r
  | (i, e) :: es, (H, W) =>
    let t : Step := ⟨i, e, ((W i).hear e).answer e⟩
    bring es (t :: H, W.step t)

/-- Proposer `i` prepares `n`, and its messages to `Q` and the answers arrive. -/
def exchange (i n : Nat) (Q : List Nat) (r : List Step × World) : List Step × World :=
  let t : Step := ⟨i, .timer, .msg (.prepare n)⟩
  let r₁ := bring (Q.map (·, .mail i (.prepare n))) (t :: r.1, r.2.step t)
  let r₂ := bring (Q.map fun a => (i, .mail a (.promise n (r.2 a).had))) r₁
  bring (Q.map (·, .mail i (.accept n ((r₂.2 i).asked.getD "")))) r₂

/-- `r` is a sound run with the states that it leads to. -/
def Good (values : Nat → String) (r : List Step × World) : Prop := replay values r.1 = some r.2

theorem Good.step {H : List Step} {W : World} (h : Good values (H, W)) {t : Step} (hs : sound H W t = true) :
    Good values (t :: H, W.step t) := by
  simp only [Good] at h
  simp [Good, replay, h, hs]

theorem sound_code {H : List Step} {W : World} {i j : Nat} {m : Msg} (hi : isProposer i = true ∨ isAcceptor i = true)
    (hm : Sent H j m) : sound H W ⟨i, .mail j m, ((W i).hear (.mail j m)).answer (.mail j m)⟩ = true := by
  simp only [sound, code_sound, Bool.and_eq_true, Bool.or_eq_true]
  exact ⟨⟨hi, hm⟩, rfl⟩

theorem not_proposer {a : Nat} (h : isAcceptor a = true) : isProposer a = false := by
  simp [isAcceptor] at h; simp [isProposer]; omega

theorem promises_come {i n : Nat} : ∀ (Q : List Nat) {H : List Step} {W : World}, Good values (H, W) → Q.Nodup →
    (∀ a ∈ Q, isAcceptor a = true ∧ (W a).promised < n) → Sent H i (.prepare n) →
    let r := bring (Q.map (·, .mail i (.prepare n))) (H, W)
    Good values r ∧ (∀ j m, Sent H j m → Sent r.1 j m) ∧ (∀ j, j ∉ Q → r.2 j = W j) ∧
      ∀ a ∈ Q, (r.2 a).promised = n ∧ Sent r.1 a (.promise n (W a).had)
  | [], H, W, h, _, _, _ => by simp [bring, h]
  | a :: Q, H, W, h, hn, hQ, hs => by
    have hme : (W a).me = a := (replay_inv h).me a
    obtain ⟨ha, hp⟩ := hQ a (by simp)
    have hn' := List.nodup_cons.mp hn
    have hans : ((W a).hear (.mail i (.prepare n))).answer (.mail i (.prepare n)) = .msg (.promise n (W a).had) := by
      simp [State.hear, State.answer, hme, not_proposer ha, hp]
    simp only [List.map_cons, bring, hans]
    have hg := h.step (sound_code (W := W) (.inr ha) hs)
    rw [hans] at hg
    have hother : ∀ j, j ≠ a → W.step ⟨a, .mail i (.prepare n), .msg (.promise n (W a).had)⟩ j = W j := by
      intro j hj; simp [World.step, hj]
    have hself : W.step ⟨a, .mail i (.prepare n), .msg (.promise n (W a).had)⟩ a = { W a with promised := n } := by
      simp [World.step, State.hear, State.sent]; omega
    have ih := promises_come Q hg hn'.2 (fun b hb => by
      rw [hother b (by rintro rfl; exact hn'.1 hb)]; exact hQ b (by simp [hb])) hs.cons
    obtain ⟨h1, h2, h3, h4⟩ := ih
    refine ⟨h1, fun j m hm => h2 j m hm.cons, fun j hj => ?_, fun b hb => ?_⟩
    · simp at hj; rw [h3 j hj.2, hother j hj.1]
    · rcases List.mem_cons.mp hb with rfl | hb
      · rw [h3 b hn'.1, hself]
        exact ⟨rfl, h2 _ _ (sent_cons.mpr (.inl ⟨rfl, rfl⟩))⟩
      · have := h4 b hb
        rwa [hother b (fun he => hn'.1 (he ▸ hb))] at this

theorem proposer_asks {i n : Nat} (hi : isProposer i = true) (h0 : n ≠ 0) (had : Nat → Option (Nat × String)) :
    ∀ (Q : List Nat) {H : List Step} {W : World}, Good values (H, W) → Q.Nodup →
    (∀ a ∈ Q, Sent H a (.promise n (had a)) ∧ a ∉ (W i).promises.map (·.1)) → (W i).ballot = n →
    (majority ≤ (W i).promises.length → (W i).asked.isSome) →
    let r := bring (Q.map fun a => (i, .mail a (.promise n (had a)))) (H, W)
    Good values r ∧ (∀ j m, Sent H j m → Sent r.1 j m) ∧ (∀ j, j ≠ i → r.2 j = W j) ∧ (r.2 i).ballot = n ∧
      (r.2 i).promises.length = (W i).promises.length + Q.length ∧ (majority ≤ (r.2 i).promises.length → (r.2 i).asked.isSome)
  | [], H, W, h, _, _, hb, hm => by simp [bring, h, hb]; simpa using hm
  | a :: Q, H, W, h, hn, hQ, hb, hm => by
    have hme : (W i).me = i := (replay_inv h).me i
    have hn' := List.nodup_cons.mp hn
    obtain ⟨hs, hnot⟩ := hQ a (by simp)
    simp only [List.map_cons, bring]
    have hg := h.step (sound_code (W := W) (.inl hi) hs)
    have hheard : (W i).hear (.mail a (.promise n (had a))) = { W i with promises := (W i).promises ++ [(a, had a)] } := by
      simp only [State.hear, hb, hme, hi]
      rw [ite_eq_left]
      simp [h0, hme, hi]
      intro b x hb' he
      exact hnot (List.mem_map.mpr ⟨_, hb', he⟩)
    generalize ht : (⟨i, .mail a (.promise n (had a)), _⟩ : Step) = t at hg ⊢
    have hother : ∀ j, j ≠ i → W.step t j = W j := by intro j hj; subst ht; simp [World.step, hj]
    have hself : (W.step t i).ballot = n ∧ (W.step t i).promises = (W i).promises ++ [(a, had a)] ∧
        (majority ≤ (W.step t i).promises.length → (W.step t i).asked.isSome) := by
      subst ht
      simp only [World.step, ite_true, hheard, State.answer, hme, hi]
      cases hA : (W i).asked with
      | some w => simp [hb, hA, State.sent, hi]
      | none =>
        by_cases hc : majority ≤ (W i).promises.length + 1
        · simp [hb, hA, hc, State.sent, hi]
        · simp [hb, hA, hc, State.sent, hi]
    have ih := proposer_asks hi h0 had Q hg hn'.2 (fun b hb' => by
      refine ⟨(hQ b (by simp [hb'])).1.cons, ?_⟩
      rw [hself.2.1]
      have := (hQ b (by simp [hb'])).2
      simp only [List.map_append, List.mem_append, not_or]
      refine ⟨this, ?_⟩
      simp; rintro rfl; exact hn'.1 hb') hself.1 hself.2.2
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := ih
    refine ⟨h1, fun j m hm => h2 j m hm.cons, fun j hj => by rw [h3 j hj, hother j hj], h4, ?_, h6⟩
    rw [h5, hself.2.1]; simp; omega

theorem votes_come {i n : Nat} {v : String} : ∀ (Q : List Nat) {H : List Step} {W : World}, Good values (H, W) → Q.Nodup →
    (∀ a ∈ Q, isAcceptor a = true ∧ (W a).promised ≤ n) → Sent H i (.accept n v) →
    let r := bring (Q.map (·, .mail i (.accept n v))) (H, W)
    Good values r ∧ (∀ j m, Sent H j m → Sent r.1 j m) ∧ ∀ a ∈ Q, Sent r.1 a (.accepted n v)
  | [], H, W, h, _, _, _ => by simp [bring, h]
  | a :: Q, H, W, h, hn, hQ, hs => by
    have hme : (W a).me = a := (replay_inv h).me a
    obtain ⟨ha, hp⟩ := hQ a (by simp)
    have hn' := List.nodup_cons.mp hn
    have hans : ((W a).hear (.mail i (.accept n v))).answer (.mail i (.accept n v)) = .msg (.accepted n v) := by
      simp [State.hear, State.answer, hme, not_proposer ha, hp]
    simp only [List.map_cons, bring, hans]
    have hg := h.step (sound_code (W := W) (.inr ha) hs)
    rw [hans] at hg
    have ih := votes_come Q hg hn'.2 (fun b hb => by
      have hne : b ≠ a := by rintro rfl; exact hn'.1 hb
      simp only [World.step, hne, ite_false]; exact hQ b (by simp [hb])) hs.cons
    obtain ⟨h1, h2, h3⟩ := ih
    refine ⟨h1, fun j m hm => h2 j m hm.cons, fun b hb => ?_⟩
    rcases List.mem_cons.mp hb with rfl | hb
    · exact h2 _ _ (sent_cons.mpr (.inl ⟨rfl, rfl⟩))
    · exact h3 b hb

/-- **One proposer that is left alone with a majority gets a value chosen**, after any sound run. -/
theorem exchange_chooses {H : List Step} {W : World} (h : Good values (H, W)) {i n : Nat} {Q : List Nat} (hi : isProposer i = true)
    (hn : owner n = i) (hb : (W i).ballot < n) (hQ : Quorum Q) (hp : ∀ a ∈ Q, (W a).promised < n) :
    let r := exchange i n Q (H, W)
    Good values r ∧ ∃ v, Chosen r.1 v := by
  have hme : (W i).me = i := (replay_inv h).me i
  have h0 : n ≠ 0 := by omega
  have hq : ∀ a ∈ Q, a ≠ i := by
    rintro a ha rfl
    have := not_proposer (hQ.acceptor a ha)
    rw [hi] at this; cases this
  -- The proposer's number.
  have hg : Good values (⟨i, .timer, .msg (.prepare n)⟩ :: H, W.step ⟨i, .timer, .msg (.prepare n)⟩) := by
    refine h.step ?_
    have hf : (((W i).hear .timer).judge .timer (.msg (.prepare n))).any Fault.grave = false := by
      simp only [State.judge, State.hear, hme, hi, hn]
      split
      · rfl
      · simp [h0, Nat.ne_of_gt hb, Nat.not_le.mpr hb, Fault.grave]
    simp only [sound, hi, hf]; rfl
  have hother : ∀ j, j ≠ i → W.step ⟨i, .timer, .msg (.prepare n)⟩ j = W j := by intro j hj; simp [World.step, hj]
  have hself : W.step ⟨i, .timer, .msg (.prepare n)⟩ i = { W i with ballot := n, promises := [], asked := none, votes := [] } := by
    simp [World.step, State.hear, State.sent]; omega
  have hsent : Sent (⟨i, .timer, .msg (.prepare n)⟩ :: H) i (.prepare n) := sent_cons.mpr (.inl ⟨rfl, rfl⟩)
  -- The promises.
  obtain ⟨g1, -, g3, g4⟩ := promises_come Q hg hQ.nodup (fun a ha => by
    rw [hother a (hq a ha)]; exact ⟨hQ.acceptor a ha, hp a ha⟩) hsent
  have hni : i ∉ Q := fun hi => hq i hi rfl
  simp only [exchange]
  generalize bring (Q.map (·, .mail i (.prepare n))) (⟨i, .timer, .msg (.prepare n)⟩ :: H, W.step ⟨i, .timer, .msg (.prepare n)⟩) = r₁ at *
  have hi1 := g3 i hni
  rw [hself] at hi1
  -- The question.
  obtain ⟨k1, -, k3, k4, k5, k6⟩ := proposer_asks (i := i) hi h0 (fun a => (W a).had) Q (H := r₁.1) (W := r₁.2) g1 hQ.nodup (fun a ha => by
    have := (g4 a ha).2
    rw [hother a (hq a ha)] at this
    exact ⟨this, by simp [hi1]⟩) (by simp [hi1]) (by
      have : 0 < majority := by unfold majority; omega
      simp [hi1]; omega)
  generalize bring (Q.map fun a => (i, .mail a (.promise n (W a).had))) (r₁.1, r₁.2) = r₂ at *
  have hlen : majority ≤ (r₂.2 i).promises.length := by rw [k5, hi1]; simpa using hQ.many
  obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp (k6 hlen)
  have hask := (replay_inv k1).asked i v hv
  rw [k4] at hask
  -- The votes.
  obtain ⟨m1, -, m3⟩ := votes_come (i := i) (v := v) Q (H := r₂.1) (W := r₂.2) k1 hQ.nodup (fun a ha => by
    rw [k3 a (hq a ha)]; exact ⟨hQ.acceptor a ha, Nat.le_of_eq (g4 a ha).1⟩) hask
  rw [hv]
  exact ⟨m1, v, n, Q, hQ, m3⟩

/-! ## Random waiting -/

theorem sum_same {α : Type} (c : Nat) : ∀ l : List α, (l.map fun _ => c).sum = l.length * c
  | [] => by simp
  | _ :: l => by simp [sum_same c l, Nat.add_mul, Nat.add_comm]

/-- All ways to pick `n` times one of `k` slots. -/
def picks (k : Nat) : Nat → List (List Nat)
  | 0 => [[]]
  | n + 1 => (picks k n).flatMap fun ps => (List.range k).map (· :: ps)

theorem length_picks (k : Nat) : ∀ n, (picks k n).length = k ^ n
  | 0 => rfl
  | n + 1 => by simp [picks, List.length_flatMap, sum_same, length_picks k n, Nat.pow_succ]

/-- The proposer, counted from 1, whose slot is before all others'. -/
def first (p : List Nat) : Option Nat :=
  (List.range p.length).find? (fun i => (List.range p.length).all fun j => i == j || p[i]! < p[j]!) |>.map (· + 1)

/-- The picks in which nobody is first by itself. -/
def unlucky (k : Nat) : List (List Nat) := (picks k proposers).filter fun p => (first p).isNone

/-- All ways in which `n` rounds can go. -/
def runs (k : Nat) : Nat → List (List (List Nat))
  | 0 => [[]]
  | n + 1 => (runs k n).flatMap fun ps => (picks k proposers).map (· :: ps)

theorem runs_all (k : Nat) : ∀ n, (runs k n).length = (k ^ proposers) ^ n
  | 0 => rfl
  | n + 1 => by simp [runs, List.length_flatMap, sum_same, runs_all k n, length_picks, Nat.pow_succ]

/-- The share of the ways without a lucky round is `(unlucky / all) ^ n`. -/
theorem runs_unlucky (k : Nat) : ∀ n, ((runs k n).filter fun ps => ps.all fun p => (first p).isNone).length = (unlucky k).length ^ n
  | 0 => by simp [runs, List.filter]
  | n + 1 => by
    have key : ∀ L : List (List (List Nat)),
        ((L.flatMap fun ps => (picks k proposers).map (· :: ps)).filter fun ps => ps.all fun p => (first p).isNone).length
          = (L.filter fun ps => ps.all fun p => (first p).isNone).length * (unlucky k).length := by
      intro L
      induction L with
      | nil => simp
      | cons ps L ih =>
        simp only [List.flatMap_cons, List.filter_append, List.length_append, ih, List.filter_cons]
        have : ((picks k proposers).map (· :: ps)).filter (fun ps => ps.all fun p => (first p).isNone)
            = if ps.all fun p => (first p).isNone then (unlucky k).map (· :: ps) else [] := by
          rw [List.filter_map]
          split <;> rename_i hc <;> simp [unlucky, Function.comp_def, hc]
        rw [this]
        split <;> simp [Nat.add_mul, Nat.add_comm]
    simp only [runs, key, runs_unlucky k n, Nat.pow_succ]

theorem mem_picks {k : Nat} : ∀ {n : Nat} {p : List Nat}, p.length = n → (∀ x ∈ p, x < k) → p ∈ picks k n
  | 0, [], _, _ => by simp [picks]
  | n + 1, x :: p, hl, h => by
    simp only [picks, List.mem_flatMap, List.mem_map, List.mem_range]
    exact ⟨p, mem_picks (by simpa using hl) (fun y hy => h y (by simp [hy])), x, h x (by simp), rfl⟩

/-- With two slots or more, some pick is lucky. -/
theorem unlucky_lt {k : Nat} (hk : 2 ≤ k) : (unlucky k).length < k ^ proposers := by
  have h1 := Size.one
  rw [← length_picks]
  refine Nat.lt_of_le_of_ne (List.length_filter_le _ _) fun he => ?_
  have hall := List.length_filter_eq_length_iff.mp he
  have hm : (0 :: List.replicate (proposers - 1) 1) ∈ picks k proposers :=
    mem_picks (by simp; omega) (by simp; omega)
  have := hall _ hm
  simp [first] at this
  obtain ⟨j, hj, hj0, hle⟩ := this 0 (by omega)
  cases j with
  | zero => exact hj0 rfl
  | succ j => simp [List.getElem?_replicate] at hle; split at hle <;> simp at hle; omega

/-- A share below 1, often enough, is below every bound. -/
theorem surely {b t : Nat} (h : b < t) (m : Nat) : ∃ n, m * b ^ n < t ^ n := by
  have key : ∀ n, b ^ (n + 1) + (n + 1) * b ^ n ≤ (b + 1) ^ (n + 1) := by
    intro n
    induction n with
    | zero => simp
    | succ n ih =>
      have h1 : (b + 1) ^ (n + 1 + 1) = (b + 1) ^ (n + 1) * b + (b + 1) ^ (n + 1) := by rw [Nat.pow_succ, Nat.mul_add, Nat.mul_one]
      have h2 := Nat.mul_le_mul_right b ih
      have h3 : b ^ (n + 1) ≤ (b + 1) ^ (n + 1) := Nat.pow_le_pow_left (by omega) _
      have h4 : (b ^ (n + 1) + (n + 1) * b ^ n) * b = b ^ (n + 1 + 1) + (n + 1) * b ^ (n + 1) := by
        rw [Nat.add_mul, Nat.mul_assoc, ← Nat.pow_succ, ← Nat.pow_succ]
      have h5 : (n + 1 + 1) * b ^ (n + 1) = (n + 1) * b ^ (n + 1) + b ^ (n + 1) := by rw [Nat.add_mul, Nat.one_mul]
      omega
  refine ⟨m * b + 1, ?_⟩
  have h1 := key (m * b)
  have h2 : (b + 1) ^ (m * b + 1) ≤ t ^ (m * b + 1) := Nat.pow_le_pow_left h _
  have h3 : m * b ^ (m * b + 1) = m * b * b ^ (m * b) := by rw [Nat.pow_succ, Nat.mul_comm (b ^ _) b, Nat.mul_assoc]
  have h4 : (m * b + 1) * b ^ (m * b) = m * b * b ^ (m * b) + b ^ (m * b) := by rw [Nat.add_mul, Nat.one_mul]
  have h5 : m * b * b ^ (m * b) < (b + 1) ^ (m * b + 1) := by
    rcases Nat.eq_zero_or_pos b with rfl | hb
    · simp
    · have := Nat.pow_pos (n := m * b) hb; omega
  omega

/-- Rounds of random waiting; the newest pick is first. After every round all numbers are at most the round's. -/
inductive Play (values : Nat → String) : List (List Nat) → List Step × World → Prop where
  | start : Play values [] ([], .init values)
  | round {ps : List (List Nat)} {p : List Nat} {r r' : List Step × World} :
      Play values ps r → p.length = proposers →
      -- Whatever happens in the round, it is sound, and uses no number of a later one.
      Good values r' → (∀ j, (r'.2 j).ballot ≤ proposers * (ps.length + 1) ∧ (r'.2 j).promised ≤ proposers * (ps.length + 1)) →
      (∃ T, r'.1 = T ++ r.1) →
      -- If one proposer is first, its exchange with some majority is done before anything else.
      (∀ i, first p = some i → ∃ Q T, Quorum Q ∧ r'.1 = T ++ (exchange i (proposers * ps.length + i) Q r).1) →
      Play values (p :: ps) r'

theorem first_proposer {p : List Nat} {i : Nat} (hl : p.length = proposers) (h : first p = some i) : isProposer i = true := by
  simp only [first, Option.map_eq_some_iff] at h
  obtain ⟨j, hj, rfl⟩ := h
  have := List.mem_range.mp (List.mem_of_find?_eq_some hj)
  simp [isProposer]; omega

/-- **With random waiting, a run that chooses nothing had no lucky round.** So by `runs_unlucky` and `runs_all` the chance
that nothing is chosen in `n` rounds is at most `(unlucky / all) ^ n`. -/
theorem lucky_chooses : ∀ {ps : List (List Nat)} {r : List Step × World}, Play values ps r →
    (¬ ∃ v, Chosen r.1 v) → ps.all (fun p => (first p).isNone) = true := by
  intro ps r h
  have hinv : Good values r ∧ ∀ j, (r.2 j).ballot ≤ proposers * ps.length ∧ (r.2 j).promised ≤ proposers * ps.length := by
    cases h with
    | start => exact ⟨rfl, fun j => by simp [World.init]⟩
    | round _ _ hg hb _ _ => exact ⟨hg, by simpa using hb⟩
  induction h with
  | start => simp
  | @round ps p r r' hp hl _ _ hT hE ih =>
    intro hno
    have hinv' : Good values r ∧ ∀ j, (r.2 j).ballot ≤ proposers * ps.length ∧ (r.2 j).promised ≤ proposers * ps.length := by
      cases hp with
      | start => exact ⟨rfl, fun j => by simp [World.init]⟩
      | round _ _ hg hb _ _ => exact ⟨hg, by simpa using hb⟩
    have hps := ih hinv' fun ⟨v, hv⟩ => by
      obtain ⟨T, hT⟩ := hT
      exact hno ⟨v, hT ▸ stays T hv⟩
    simp only [List.all_cons, hps, Bool.and_true, Option.isNone_iff_eq_none]
    cases hf : first p with
    | none => rfl
    | some i =>
      exfalso
      have hi := first_proposer hl hf
      obtain ⟨Q, T, hQ, hr⟩ := hE i hf
      have hi' : 1 ≤ i ∧ i ≤ proposers := by simpa [isProposer] using hi
      have hn : owner (proposers * ps.length + i) = i := by
        unfold owner
        have : proposers * ps.length + i - 1 = (i - 1) + proposers * ps.length := by omega
        rw [this, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt (by omega)]; omega
      obtain ⟨_, v, hv⟩ := exchange_chooses (H := r.1) (W := r.2) hinv'.1 hi hn (by have := (hinv'.2 i).1; omega) hQ
        fun a _ => by have := (hinv'.2 a).2; omega
      exact hno ⟨v, hr ▸ stays T hv⟩


end PaxosModels
