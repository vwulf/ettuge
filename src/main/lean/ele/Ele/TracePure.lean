import Ele.TraceRules

/-!
# The pure handlers obey the rules

`Ele.TraceRules` says what a handler may answer, and `ele-props` tests the real
handlers against it, run by run. The pure handlers, which tests of Ele programs
use in their place, are ordinary functions, so for them it is proved: a pure
handler that differs from the real one in a way that the rule can see does not
get past this file. The pure `Http` handler did, for a status outside 200–299,
until this was written down.

| Handler | |
|---|---|
| `Files.runMemory` | `memory_follows` |
| `Http.runWith` | `served_follows`, for a server that answers whole or not at all |
-/

namespace Ele.Trace

/-! ## Files -/

theorem sameAnswer_refl {β : Type} (same : β → β → Bool) (h : ∀ a, same a a = true) (x : Except FilesError β) :
    sameAnswer same x x = true := by
  match x with
  | .ok a => simp [sameAnswer, h]
  | .error (.io _ _) => simp [sameAnswer]
  | .error (.notFound _) => simp [sameAnswer, BEq.beq, instBEqFilesError.beq]
  | .error (.outside _) => simp [sameAnswer, BEq.beq, instBEqFilesError.beq]

/-- **`Files.runMemory` obeys `filesRule`.** -/
theorem memory_follows (m : Files.Memory) (i : Nat) (o : Files.Op) : filesRule m i o o (m.step o).2 = some (m.step o) := by
  cases o with
  | stat p =>
    have stat : ∀ a : Files.Stat, (a == a) = true := fun a => by cases a; simp [BEq.beq, Files.instBEqStat.beq]
    simp only [filesRule]
    rw [sameAnswer_refl _ fun a => by cases a <;> simp [stat]]
    simp
  | _ =>
    simp only [filesRule]
    rw [sameAnswer_refl _ fun a => by simp]
    simp

/-! ## Http -/

theorem decode_toUTF8 (s : String) : Lines.decode s.toByteArray = s := by
  simp [Lines.decode, String.fromUTF8?, s.isValidUTF8]

theorem cutLine_some {bs l rest : List UInt8} (h : Http.cutLine bs = some (l, rest)) : bs = l ++ 10 :: rest := by
  induction bs generalizing l with
  | nil => cases h
  | cons b bs ih =>
    unfold Http.cutLine at h
    split at h
    · next hb => cases h; simp [hb]
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨l', r'⟩, h1, h2⟩ := h
      cases h2
      simp [ih h1]

theorem lookup_filter {β : Type} (l : List (Nat × β)) (i j : Nat) :
    (l.filter (·.1 != i)).lookup j = if j = i then none else l.lookup j := by
  induction l with
  | nil => simp
  | cons p l ih =>
    obtain ⟨n, b⟩ := p
    by_cases hn : n = i
    · subst hn
      simp only [bne_self_eq_false, Bool.false_eq_true, not_false_eq_true, List.filter_cons_of_neg, ih]
      split
      · rfl
      · next hj => simp [List.lookup, beq_eq_false_iff_ne.2 hj]
    · have : (n != i) = true := by simpa using hn
      simp only [this, List.filter_cons_of_pos, List.lookup]
      by_cases hj : j = n
      · subst hj; simp [hn]
      · simp [beq_eq_false_iff_ne.2 hj, ih]

/-- What a server does that the pure handler's `f` stands for: it sends the
response whole, or closes the connection. -/
def served (f : Http.Request → Except HttpError Http.Response) (r : Http.Request) : Answer :=
  match f r with
  | .ok sent => { response := some sent }
  | .error _ => { response := none }

/-- The pure handler's state `st` and the rule's state `w` say the same. -/
structure Agree (st : Http.Served) (w : Web) : Prop where
  open_ : ∀ id, (w.open_.lookup id).map (fun s => (s.rest, s.ending)) = (st.open_.lookup id).map (·, .whole)
  used  : ∀ id ∈ w.used, id < st.next

/-- They do at the start. -/
theorem agree_start : Agree {} {} := ⟨fun _ => rfl, fun _ h => nomatch h⟩

/-- A stream is read by lines or by chunks, not both. -/
def Unmixed (w : Web) : Http.Op → Prop
  | .next s => ∀ st, w.open_.lookup s.id = some st → st.lines ≠ some false
  | .read s => ∀ st, w.open_.lookup s.id = some st → st.lines ≠ some true
  | _ => True

/-- **`Http.runWith f` obeys `httpRule`**, for the server that `f` stands for:
the rule allows each of its answers, and the two states go on agreeing. -/
theorem served_follows (f : Http.Request → Except HttpError Http.Response) (hf : ∀ r e, f r = .error e → ∃ m, e = .transport m)
    {st : Http.Served} {w : Web} (h : Agree st w) (i : Nat) (o : Http.Op) (hm : Unmixed w o) :
    ∃ w', httpRule (served f) w i o o (st.step f o).2 = some (w', (st.step f o).2) ∧ Agree (st.step f o).1 w' := by
  -- What reading `id` down to `rest` leaves.
  have put : ∀ (id : Nat) (rest : List UInt8) (s : Stream), s.rest = rest → s.ending = .whole →
      Agree (st.put id rest) { w with open_ := (id, s) :: w.open_.filter (·.1 != id) } := by
    intro id rest s h1 h2
    refine ⟨fun j => ?_, h.used⟩
    simp only [Http.Served.put, List.lookup]
    by_cases hj : j = id
    · subst hj; simp [h1, h2]
    · simp [beq_eq_false_iff_ne.2 hj, lookup_filter, hj, h.open_ j]
  -- The two states have the same streams.
  have look : ∀ id, (st.open_.lookup id = none ∧ w.open_.lookup id = none) ∨
      ∃ s, st.open_.lookup id = some s.rest ∧ w.open_.lookup id = some s ∧ s.ending = .whole := by
    intro id
    have := h.open_ id
    cases h1 : st.open_.lookup id <;> cases h2 : w.open_.lookup id <;> rw [h1, h2] at this
    · exact .inl ⟨rfl, rfl⟩
    · cases this
    · cases this
    · simp only [Option.map_some, Option.some.injEq, Prod.mk.injEq] at this
      exact .inr ⟨_, by rw [this.1], rfl, this.2⟩
  cases o with
  | send req =>
    refine ⟨w, ?_, h⟩
    cases hr : f req with
    | ok a => simp [httpRule, Http.Served.step, served, hr, sameResponse, decode_toUTF8]
    | error e =>
      obtain ⟨m, rfl⟩ := hf req e hr
      simp [httpRule, Http.Served.step, served, hr]
  | openStream req =>
    cases hr : f req with
    | error e =>
      obtain ⟨m, rfl⟩ := hf req e hr
      exact ⟨w, by simp [httpRule, Http.Served.step, served, hr, Http.check], by simpa [Http.Served.step, hr, Http.check] using h⟩
    | ok a =>
      by_cases ha : Http.ok a.status = true
      · have hn : st.next ∉ w.used := fun hc => Nat.lt_irrefl _ (h.used _ hc)
        refine ⟨_, by simp [httpRule, Http.Served.step, served, hr, Http.check, ha, hn]; rfl, ?_⟩
        simp only [Http.Served.step, hr, Http.check, ha, ite_true]
        refine ⟨fun j => ?_, fun id hid => ?_⟩
        · by_cases hj : j = st.next
          · subst hj; simp [List.lookup]
          · simp [List.lookup, beq_eq_false_iff_ne.2 hj, h.open_ j]
        · rcases List.mem_cons.1 hid with rfl | hid
          · exact Nat.lt_succ_self _
          · exact Nat.lt_succ_of_lt (h.used _ hid)
      · exact ⟨w, by simp [httpRule, Http.Served.step, served, hr, Http.check, ha, sameResponse, decode_toUTF8],
          by simpa [Http.Served.step, hr, Http.check, ha] using h⟩
  | next s =>
    rcases look s.id with ⟨h1, h2⟩ | ⟨t, h1, h2, h3⟩
    · exact ⟨w, by simp [httpRule, Http.Served.step, h1, h2], by simpa [Http.Served.step, h1] using h⟩
    · have hl := hm t h2
      cases hb : t.rest with
      | nil =>
        rw [hb] at h1
        exact ⟨w, by simp [httpRule, Http.Served.step, h1, h2, h3, hl, hb, Http.cutLine], by simpa [Http.Served.step, h1] using h⟩
      | cons b bs =>
        rw [hb] at h1
        cases hc : Http.cutLine (b :: bs) with
        | some p =>
          obtain ⟨l, rest⟩ := p
          refine ⟨_, by simp [httpRule, Http.Served.step, h1, h2, hl, hb, hc]; rfl, ?_⟩
          simp only [Http.Served.step, h1, hc]
          exact put _ _ _ rfl h3
        | none =>
          refine ⟨_, by simp [httpRule, Http.Served.step, h1, h2, h3, hl, hb, hc]; rfl, ?_⟩
          simp only [Http.Served.step, h1, hc]
          exact put _ _ _ rfl rfl
  | read s =>
    rcases look s.id with ⟨h1, h2⟩ | ⟨t, h1, h2, h3⟩
    · exact ⟨w, by simp [httpRule, Http.Served.step, h1, h2], by simpa [Http.Served.step, h1] using h⟩
    · have hl := hm t h2
      cases hb : t.rest with
      | nil =>
        rw [hb] at h1
        exact ⟨w, by simp [httpRule, Http.Served.step, h1, h2, h3, hl, hb], by simpa [Http.Served.step, h1] using h⟩
      | cons b bs =>
        rw [hb] at h1
        cases hc : Http.cutLine (b :: bs) with
        | some p =>
          obtain ⟨l, rest⟩ := p
          have hn : ((b :: bs).take (l.length + 1)).length = l.length + 1 := by
            rw [cutLine_some hc]; simp
          refine ⟨{ w with open_ := (s.id, { t with rest := (b :: bs).drop (l.length + 1), lines := some false }) :: w.open_.filter (·.1 != s.id) }, ?_, ?_⟩
          · have hp := List.isPrefixOf_iff_prefix.2 (List.take_prefix (l.length + 1) (b :: bs))
            simp only [httpRule, Http.Served.step, h1, h2, hc, ByteArray.size, List.size_toArray, hn, hb]
            simp only [hp]; simp [hl]
          · simp only [Http.Served.step, h1, hc]
            exact put _ _ _ rfl h3
        | none =>
          refine ⟨_, by simp [httpRule, Http.Served.step, h1, h2, hl, hb, hc, ByteArray.size]; rfl, ?_⟩
          simp only [Http.Served.step, h1, hc]
          exact put _ _ _ (by simp) h3
  | close s =>
    refine ⟨{ w with open_ := w.open_.filter (·.1 != s.id) }, by simp [httpRule, Http.Served.step], fun j => ?_, h.used⟩
    simp only [Http.Served.step, lookup_filter]
    split
    · rfl
    · exact h.open_ j

end Ele.Trace
