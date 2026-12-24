import LMProof.Eval
import LMProof.CacheExact

/-!
# The eval's shortcut is exact, and the order of the choices does not matter

`Eval.scoreItem` runs a question's context through the model once and lets every
choice continue from its KV cache. A mistake there would change results with no
error. Two theorems about the code that runs:

* **The shortcut** (`scoreItem_eq`): its scores are those of `scoreInFull`,
  which runs every choice in full, context included, with no cache
  (`Model.logits`), and adds up the log-probabilities of the choice's tokens.
  They are equal bit for bit, because the operations are the same
  (`CacheExact.prefill_logits`).
* **The order** (`scoreItem_shuffle`): shuffling a question's choices shuffles
  its scores, and the pick is still the same choice, unless there is a tie for
  the first place. Then the first of the tied choices is picked, so the order
  does matter.

Core Lean only.
-/

namespace LMProof.Eval

open LMProof.Model LMProof.Decode LMProof.CacheExact

/-! ## The shortcut -/

/-- The log-probability of the tokens of `whole` from position `k` on, from the
logits of the whole sequence, computed at once with no cache. -/
def fullScore (c : Config) (ps : Params) (whole : Array Nat) (k : Nat) : Float :=
  let L := logits c ps 1 whole.size whole
  (List.range (whole.size - k)).foldl
    (fun ll i => ll + logProb (rowOf c.vocab (k + i - 1) L) whole[k + i]!) 0.0

/-- `scoreItem` without its shortcut: every choice is run in full. -/
def scoreInFull (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (it : Item) :
    Except String (Array Float) := do
  let some ctx := tok.encode it.context | throw s!"{it.id}: context does not encode"
  if ctx.isEmpty then throw s!"{it.id}: empty context"
  it.choices.mapM fun ch => do
    let some whole := tok.encode (it.context ++ ch) | throw s!"{it.id}: choice does not encode"
    return fullScore c ps whole.toArray ctx.length

variable {c : Config} {ps : Params}

/-- The cache and the rows after the first `m` tokens of `ids`. -/
def after (c : Config) (ps : Params) (ids : Array Nat) (m : Nat) : Cache × Array FloatArray :=
  (ids.toList.take m).foldl (feed c ps) (Cache.empty c, #[])

theorem after_succ {ids : Array Nat} {m : Nat} (hm : m < ids.size) :
    after c ps ids (m + 1) = feed c ps (after c ps ids m) ids[m]! := by
  have h : m < ids.toList.length := by simpa using hm
  rw [after, List.take_succ_eq_append_getElem h, List.foldl_append, getElem!_pos ids m hm]
  simp [after]

theorem size_after (ids : Array Nat) : ∀ m ≤ ids.size, (after c ps ids m).2.size = m := by
  intro m
  induction m with
  | zero => intro _; rfl
  | succ m ih => intro hm; rw [after_succ (by omega)]; simp [feed, ih (by omega)]

/-- Rows stay as they were written. -/
theorem after_get {ids : Array Nat} {r : Nat} : ∀ m ≤ ids.size, r < m →
    (after c ps ids m).2[r]! = ((after c ps ids r).1.step c ps ids[r]!).1 := by
  intro m
  induction m with
  | zero => intro _ h; omega
  | succ m ih =>
    intro hm hr
    have hs := size_after (c := c) (ps := ps) ids m (by omega)
    rw [after_succ (by omega)]
    simp only [feed]
    rw [getElem!_pos (Array.push _ _) r (by simp [hs]; omega), Array.getElem_push]
    by_cases e : r < m
    · rw [dite_eq_left (by rw [hs]; exact e), ← ih (by omega) e, getElem!_pos _ r (by rw [hs]; exact e)]
    · have : r = m := by omega
      subst this
      rw [dite_eq_right (by rw [hs]; exact e)]

theorem prefill_eq (ids : Array Nat) :
    prefill c ps ids = ((after c ps ids ids.size).2, (after c ps ids ids.size).1) := by
  have : ids.toList.take ids.size = ids.toList := by simp [← Array.length_toList]
  rw [after, this]
  unfold prefill
  simp only [← Array.forIn_toList]; loops
  rfl

/-- The logits after token `r` are row `r` of the recomputation. -/
theorem step_row (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) {ids : Array Nat} {r : Nat} (hr : r < ids.size) :
    ((after c ps ids r).1.step c ps ids[r]!).1 = rowOf c.vocab r (logits c ps 1 ids.size ids) := by
  rw [← after_get ids.size (Nat.le_refl _) hr]
  have := prefill_logits hdvd hps ids
  rw [prefill_eq] at this
  simp only at this
  rw [this, getElem!_pos _ r (by simpa using hr)]
  simp

/-- An invariant of a loop over `[0:n]` that never breaks. -/
theorem forIn_inv {S : Type} {n : Nat} {body : Nat → S → Id (ForInStep S)} (I : Nat → S → Prop) {s : S} (h0 : I 0 s)
    (h : ∀ m < n, ∀ s, I m s → ∃ s', body m s = pure (.yield s') ∧ I (m + 1) s') :
    I n (forIn (List.range n) s body).run := by
  have go : ∀ j m s, m + j = n → I m s → I n (forIn (List.range' m j) s body).run := by
    intro j
    induction j with
    | zero => intro m s hm hs; simp only [Nat.add_zero] at hm; subst hm; exact hs
    | succ j ih =>
      intro m s hm hs
      obtain ⟨s', e, hs'⟩ := h m (by omega) s hs
      rw [List.range'_succ, List.forIn_cons, e]
      exact ih (m + 1) s' (by omega) hs'
  rw [List.range_eq_range']
  exact go n 0 s (by omega) h0

/-- Continuing from the cache of the first `k` tokens gives the full score. -/
theorem continuation_eq (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) {whole : Array Nat} {k : Nat} (_ : 0 < k) :
    continuation c ps (after c ps whole k).1 (rowOf c.vocab (k - 1) (logits c ps 1 whole.size whole))
      (whole.extract k whole.size) = fullScore c ps whole k := by
  have hsize : (whole.extract k whole.size).size = whole.size - k := by simp
  unfold continuation fullScore
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero, Nat.add_sub_cancel,
    Nat.div_one, ← List.range_eq_range', hsize]
  let F := fun (ll : Float) i => ll + logProb (rowOf c.vocab (k + i - 1) (logits c ps 1 whole.size whole)) whole[k + i]!
  refine (forIn_inv (fun m (s : Float × Cache × FloatArray) => s.1 = (List.range m).foldl F 0.0 ∧
    (m < whole.size - k → s.2.1 = (after c ps whole (k + m)).1 ∧
      s.2.2 = rowOf c.vocab (k + m - 1) (logits c ps 1 whole.size whole))) ⟨rfl, fun _ => ⟨rfl, rfl⟩⟩ ?_).1
  intro m hm s ⟨h1, h2⟩
  obtain ⟨h2, h3⟩ := h2 hm
  have ht : (whole.extract k)[m]! = whole[k + m]! := by
    rw [getElem!_pos _ m (by simpa using hm), getElem!_pos whole (k + m) (by omega)]; simp
  have hsum : s.1 + logProb s.2.2 (whole.extract k)[m]! = (List.range (m + 1)).foldl F 0.0 := by
    rw [List.range_succ, List.foldl_append, ← h1, h3, ht]; rfl
  by_cases e : m + 1 < whole.size - k
  · refine ⟨_, by simp only [e, ite_true]; rfl, hsum, fun _ => ?_⟩
    simp only [h2, ht]
    constructor
    · rw [show k + (m + 1) = k + m + 1 by omega, after_succ (by omega)]; rfl
    · rw [step_row hdvd hps (by omega)]; rfl
  · exact ⟨_, by simp only [e, ite_false]; rfl, hsum, fun h => absurd h e⟩

theorem after_extract (whole : Array Nat) {k : Nat} (hk : k ≤ whole.size) :
    after c ps (whole.extract 0 k) (whole.extract 0 k).size = after c ps whole k := by
  simp only [after]
  congr 1
  simp [Nat.min_eq_left hk, List.take_take]

/-- The head of `whole` alone leaves the cache and the logits that continuing needs. -/
theorem afterIds_eq (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) (whole : Array Nat) {k : Nat} (hk : 0 < k)
    (hkw : k ≤ whole.size) :
    afterIds c ps (whole.extract 0 k) =
      ((after c ps whole k).1, rowOf c.vocab (k - 1) (logits c ps 1 whole.size whole)) := by
  unfold afterIds
  rw [prefill_eq, after_extract whole hkw]
  have hs := size_after (c := c) (ps := ps) whole k hkw
  simp only [Array.back?_eq_getElem?, hs]
  rw [getElem?_pos _ (k - 1) (by rw [hs]; omega), ← step_row hdvd hps (by omega), ← after_get k hkw (by omega),
    getElem!_pos _ (k - 1) (by rw [hs]; omega)]
  rfl

/-- A choice's score, from whichever cache `scoreItem` takes for it. -/
theorem choice_eq (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) (ctx whole : Array Nat) (hc : 0 < ctx.size) :
    (let head := whole.extract 0 ctx.size
     let s := if head == ctx then afterIds c ps ctx else afterIds c ps head
     continuation c ps s.1 s.2 (whole.extract ctx.size whole.size)) = fullScore c ps whole ctx.size := by
  have same : (if whole.extract 0 ctx.size == ctx then afterIds c ps ctx else afterIds c ps (whole.extract 0 ctx.size)) =
      afterIds c ps (whole.extract 0 ctx.size) := by
    split
    · next h => rw [eq_of_beq h]
    · rfl
  simp only [same]
  by_cases h : ctx.size ≤ whole.size
  · rw [afterIds_eq hdvd hps whole hc h]
    exact continuation_eq hdvd hps hc
  · have : whole.extract ctx.size whole.size = #[] := by simp; omega
    rw [this, fullScore, show whole.size - ctx.size = 0 by omega]
    unfold continuation
    simp

/-- **The shortcut is exact**: scoring the choices from the context's shared cache
gives, for every question, the scores of running every choice in full. Bit for
bit, for any weights, with nothing assumed about `Float`. -/
theorem scoreItem_eq (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) (tok : HfTokenizer.Tokenizer) :
    scoreItem c ps tok = scoreInFull c ps tok := by
  funext it
  unfold scoreItem scoreInFull
  cases tok.encode it.context with
  | none => rfl
  | some ctx =>
    cases ctx with
    | nil => rfl
    | cons t ts =>
      simp only [List.isEmpty_cons]
      show Array.mapM _ _ = Array.mapM _ _
      congr 1
      funext ch
      cases tok.encode (it.context ++ ch) with
      | none => rfl
      | some whole => exact congrArg Except.ok (choice_eq hdvd hps (t :: ts).toArray whole.toArray (by simp))

/-! ## The order of the choices -/

section Shuffle

/-- `ys` is `xs` in the order `π`: entry `k` of `ys` is entry `π[k]` of `xs`. -/
def Shuffled {α : Type} [Inhabited α] (π : List Nat) (xs ys : Array α) : Prop :=
  ys = (π.map (xs[·]!)).toArray

theorem Shuffled.get {α : Type} [Inhabited α] {π : List Nat} {xs ys : Array α} (h : Shuffled π xs ys) {k : Nat}
    (hk : k < π.length) : ys[k]! = xs[π[k]!]! := by
  subst h; rw [getElem!_pos _ k (by simpa using hk), getElem!_pos π k hk]; simp

theorem Shuffled.size {α : Type} [Inhabited α] {π : List Nat} {xs ys : Array α} (h : Shuffled π xs ys) :
    ys.size = π.length := by subst h; simp

variable {α : Type} [Inhabited α] [LT α] [DecidableLT α]

/-- No other entry is as large as entry `a`. -/
def Alone (xs : Array α) (a : Nat) : Prop := ∀ j < xs.size, j ≠ a → xs[j]! < xs[a]!

/-- **Shuffling does not change the pick**, if nothing ties with it: the entry
picked from the shuffled array is the one picked before. -/
theorem argmax_shuffle {π : List Nat} {xs ys : Array α} (hπ : π.Perm (List.range xs.size)) (h : Shuffled π xs ys)
    (h0 : 0 < xs.size) (hr : Ranked xs) (ha : Alone xs (argmax xs)) :
    argmax ys < π.length ∧ π[argmax ys]! = argmax xs := by
  have hlen : π.length = xs.size := by simpa using hπ.length_eq
  have hin : ∀ k < π.length, π[k]! < xs.size := fun k hk => by
    rw [getElem!_pos π k hk]; simpa using hπ.mem_iff.1 (List.getElem_mem hk)
  have hys := h.size
  have hry : Ranked ys := by
    refine ⟨fun i hi j hj => ?_, fun i hi j hj k hk => ?_⟩
    · rw [h.get (by omega), h.get (by omega)]; exact hr.1 _ (hin _ (by omega)) _ (hin _ (by omega))
    · rw [h.get (by omega), h.get (by omega), h.get (by omega)]
      exact hr.2 _ (hin _ (by omega)) _ (hin _ (by omega)) _ (hin _ (by omega))
  have ⟨hp, hmax⟩ := argmax_largest ys hry (by omega)
  have ⟨hx, _⟩ := argmax_largest xs hr h0
  obtain ⟨q, hq, e⟩ := List.getElem_of_mem (hπ.mem_iff.2 (List.mem_range.2 hx))
  refine ⟨by omega, Decidable.byContradiction fun hne => hmax q (by omega) ?_⟩
  rw [h.get (by omega), h.get hq, getElem!_pos π q hq, e]
  exact ha _ (hin _ (by omega)) hne

/-- So it is right exactly when it was, for an answer that moved along. -/
theorem right_shuffle {π : List Nat} {xs ys : Array α} (hπ : π.Perm (List.range xs.size)) (h : Shuffled π xs ys)
    (h0 : 0 < xs.size) (hr : Ranked xs) (ha : Alone xs (argmax xs)) (answer : Nat) :
    (argmax ys == π.idxOf answer) = (argmax xs == answer) := by
  have ⟨hry, e⟩ := argmax_shuffle hπ h h0 hr ha
  rw [Bool.eq_iff_iff, beq_iff_eq, beq_iff_eq, ← e, getElem!_pos π _ hry]
  constructor
  · intro ha
    have hlt : π.idxOf answer < π.length := ha ▸ hry
    have := List.getElem_idxOf hlt
    simp only [ha]; exact this
  · intro ha
    have hnd : π.Nodup := hπ.nodup_iff.2 List.nodup_range
    rw [← ha]; exact (hnd.idxOf_getElem _ hry).symm

end Shuffle

/-- A question with its choices in the order `π`, and the answer's new place. -/
def Item.shuffle (it : Item) (π : List Nat) : Item :=
  { it with choices := (π.map (it.choices[·]!)).toArray, answer := π.idxOf it.answer }

theorem mapM_ok {α β : Type} (g : α → Except String β) (xs : Array α) (ys : Array β) :
    xs.mapM g = .ok ys ↔ xs.toList.map g = ys.toList.map .ok := by
  rw [Array.mapM_eq_mapM_toList]
  have go : ∀ (l : List α) (m : List β), l.mapM g = .ok m ↔ l.map g = m.map .ok := by
    intro l
    induction l with
    | nil => intro m; cases m <;> simp [pure, Except.pure]
    | cons a l ih =>
      intro m
      rw [List.mapM_cons]
      cases hg : g a with
      | error e => cases m <;> simp [bind, Except.bind, hg]
      | ok b =>
        cases hl : l.mapM g with
        | error e =>
          cases m with
          | nil => simp [bind, Except.bind]
          | cons b' m =>
            have := ih m
            rw [hl] at this
            simp only [bind, Except.bind, List.map_cons, hg, List.cons.injEq, reduceCtorEq, false_iff] at this ⊢
            exact fun h => this h.2
        | ok m' =>
          have := (ih m').1 hl
          cases m with
          | nil => simp [bind, Except.bind, pure, Except.pure]
          | cons b' m =>
            simp only [bind, Except.bind, pure, Except.pure, List.map_cons, hg, this, List.cons.injEq, Except.ok.injEq]
            refine and_congr_right fun _ => ⟨fun h => by rw [h], fun h => ?_⟩
            exact (List.map_inj_right fun _ _ h => Except.ok.inj h).1 h
  rw [← go]
  cases h : xs.toList.mapM g with
  | error e => simp [Functor.map, Except.map]
  | ok m => simp [Functor.map, Except.map, ← Array.toList_inj]

/-- What a question's scores depend on: each choice on its own, given the context. -/
theorem scoreItem_each {tok : HfTokenizer.Tokenizer} {it : Item} {ll : Array Float} (h : scoreItem c ps tok it = .ok ll) :
    ∃ g : String → Except String Float, ∀ cs a, scoreItem c ps tok { it with choices := cs, answer := a } = cs.mapM g := by
  unfold scoreItem at h ⊢
  cases hctx : tok.encode it.context with
  | none => rw [hctx] at h; cases h
  | some ctx =>
    cases ctx with
    | nil => rw [hctx] at h; cases h
    | cons t ts => exact ⟨_, fun cs a => by simp only [hctx, List.isEmpty_cons]; rfl⟩

theorem shuffled_scores {tok : HfTokenizer.Tokenizer} {it : Item} {ll : Array Float} {π : List Nat}
    (h : scoreItem c ps tok it = .ok ll) (hπ : π.Perm (List.range it.choices.size)) :
    ll.size = it.choices.size ∧ ∃ ll', scoreItem c ps tok (it.shuffle π) = .ok ll' ∧ Shuffled π ll ll' := by
  obtain ⟨g, hg⟩ := scoreItem_each h
  have h1 : it.choices.mapM g = .ok ll := by rw [← hg it.choices it.answer]; exact h
  rw [mapM_ok] at h1
  have hs : ll.size = it.choices.size := by simpa using (congrArg List.length h1).symm
  refine ⟨hs, _, ?_, rfl⟩
  rw [Item.shuffle, hg, mapM_ok]
  simp only [List.map_map]
  refine List.map_congr_left fun i hi => ?_
  have hi : i < it.choices.size := by simpa using hπ.mem_iff.1 hi
  simp only [Function.comp]
  rw [getElem!_pos it.choices i hi, getElem!_pos ll i (by omega)]
  have := congrArg (·[i]?) h1
  simpa [hi, hs] using this

/-- **The order of the choices does not matter.** Shuffle a question's choices:
the scores are the same ones, shuffled, and the question is judged right exactly
when it was before. That needs the scores to be `Ranked` (no NaN) and no tie for
the first place, for the raw and for the length-normalised scores. -/
theorem scoreItem_shuffle {tok : HfTokenizer.Tokenizer} {it : Item} {ll : Array Float} {π : List Nat}
    (h : scoreItem c ps tok it = .ok ll) (hπ : π.Perm (List.range it.choices.size)) (h0 : 0 < it.choices.size)
    (hr : Ranked ll) (ha : Alone ll (argmax ll))
    (hrn : Ranked (normalised it ll)) (han : Alone (normalised it ll) (argmax (normalised it ll))) :
    ∃ ll', scoreItem c ps tok (it.shuffle π) = .ok ll' ∧ Shuffled π ll ll' ∧
      judge (it.shuffle π) ll' = judge it ll := by
  obtain ⟨hs, ll', h', hsh⟩ := shuffled_scores h hπ
  refine ⟨ll', h', hsh, ?_⟩
  have hlen : π.length = it.choices.size := by simpa using hπ.length_eq
  have hsn : (normalised it ll).size = it.choices.size := by simp [normalised, hs]
  have hshn : Shuffled π (normalised it ll) (normalised (it.shuffle π) ll') := by
    subst hsh
    unfold Shuffled
    refine Array.ext (by simp [normalised, Item.shuffle]) fun k h1 h2 => ?_
    have hk : k < π.length := by simpa using h2
    have hin : π[k] < it.choices.size := by simpa using hπ.mem_iff.1 (List.getElem_mem hk)
    simp only [List.getElem_toArray, List.getElem_map]
    rw [getElem!_pos _ π[k] (by omega)]
    simp only [normalised, Item.shuffle, Array.getElem_map, Array.getElem_zip, List.getElem_toArray, List.getElem_map]
    rw [getElem!_pos ll _ (by omega), getElem!_pos it.choices _ hin]
  unfold judge
  rw [show (it.shuffle π).answer = π.idxOf it.answer from rfl]
  rw [right_shuffle (by rw [hsn]; exact hπ) hshn (by omega) hrn han]
  rw [right_shuffle (by rw [hs]; exact hπ) hsh (by omega) hr ha]

-- With a tie the order does matter: the first of the two is picked.
#guard argmax #[1.0, 2.0, 2.0] == 1 && argmax #[2.0, 1.0, 2.0] == 0

/-- info: 'LMProof.Eval.scoreItem_eq' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms scoreItem_eq

/-- info: 'LMProof.Eval.scoreItem_shuffle' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms scoreItem_shuffle

end LMProof.Eval
