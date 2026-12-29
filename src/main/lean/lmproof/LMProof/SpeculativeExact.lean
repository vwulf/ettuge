import LMProof.CacheExact
import LMProof.Speculative

/-!
# Speculative decoding on the decoder's cache

`Speculative` proves what guessing and checking keeps, for any model with two laws. Here
`Decode`'s KV cache has them (`cached_lawful`), for any configuration and weights, so
`generate_eq`: `write` with any drafter gives the tokens of `Decode.generate`, greedy.

This model still reads its tokens one after the other. `LMProofKv.Speculative` has the one
that reads them in one pass, which is what saves time. Core Lean only.
-/

namespace LMProof.Speculative

open LMProof.Model LMProof.Decode LMProof.CacheExact

/-- The first `n` rows, each `w` wide. -/
def firstRows (w n : Nat) (a : FloatArray) : FloatArray := ⟨a.data.extract 0 (n * w)⟩

/-- Forget all but the first `n` tokens. -/
def cutCache (c : Config) (s : Cache) (n : Nat) : Cache :=
  { keys := s.keys.map (firstRows c.kvDim n), values := s.values.map (firstRows c.kvDim n), len := n }

/-- The decoder with its KV cache. -/
def cached (c : Config) (ps : Params) : Speculative.Model Cache FloatArray where
  read s ts := let r := ts.foldl (feed c ps) (s, #[]); (r.2, r.1)
  add s ts := ts.foldl (fun s t => (s.step c ps t).2) s
  keep := cutCache c

variable {c : Config} {ps : Params}

/-- The cache after a text. -/
def cacheOf (c : Config) (ps : Params) (t : List Nat) : Cache := (prefill c ps t.toArray).2

/-- The logits after a text, as `Decode.generate` takes them. -/
def logitsAfter (c : Config) (ps : Params) (t : List Nat) : FloatArray :=
  (prefill c ps t.toArray).1.back?.getD .empty

theorem prefill_foldl (t : List Nat) :
    prefill c ps t.toArray =
      ((t.foldl (feed c ps) (Cache.empty c, #[])).2, (t.foldl (feed c ps) (Cache.empty c, #[])).1) := by
  unfold prefill
  simp only [← Array.forIn_toList]; loops
  rfl

theorem cacheOf_snoc (t : List Nat) (x : Nat) : cacheOf c ps (t ++ [x]) = ((cacheOf c ps t).step c ps x).2 := by
  simp [cacheOf, prefill_foldl, feed]

theorem logitsAfter_snoc (t : List Nat) (x : Nat) :
    logitsAfter c ps (t ++ [x]) = ((cacheOf c ps t).step c ps x).1 := by
  simp [cacheOf, logitsAfter, prefill_foldl, feed]

theorem cacheOf_nil : cacheOf c ps [] = Cache.empty c := by simp [cacheOf, prefill_foldl]

/-- Reading `ts` after `t`. -/
theorem feed_eq : ∀ (ts t : List Nat) (rows : Array FloatArray),
    ts.foldl (feed c ps) (cacheOf c ps t, rows) =
      (cacheOf c ps (t ++ ts), rows ++ (List.range ts.length).map fun i => logitsAfter c ps (t ++ ts.take (i + 1)))
  | [], t, rows => by simp
  | x :: ts, t, rows => by
    have := feed_eq ts (t ++ [x]) (rows.push (logitsAfter c ps (t ++ [x])))
    rw [List.foldl_cons, feed, ← cacheOf_snoc, ← logitsAfter_snoc, this]
    simp only [List.append_assoc, List.singleton_append, Prod.mk.injEq, true_and]
    apply Array.ext'
    simp [List.range_succ_eq_map, Function.comp_def]

theorem add_eq : ∀ (ts t : List Nat), ts.foldl (fun s x => (s.step c ps x).2) (cacheOf c ps t) = cacheOf c ps (t ++ ts)
  | [], t => by simp
  | x :: ts, t => by rw [List.foldl_cons, ← cacheOf_snoc, add_eq ts]; simp

/-! ## Cutting back -/

theorem data_ext {a b : FloatArray} (h : a.data = b.data) : a = b := by cases a; cases b; simp_all

theorem firstRows_append {w n : Nat} {a y : FloatArray} (h : n * w ≤ a.data.size) :
    firstRows w n (appendRow a y) = firstRows w n a := by
  rw [appendRow_eq]
  apply data_ext
  simp only [firstRows, Array.extract_append]
  rw [show n * w - a.data.size = 0 by omega]; simp

/-- What a cache looks like after `m` tokens. -/
structure Full (c : Config) (m : Nat) (s : Cache) : Prop where
  len : s.len = m
  keys : s.keys.size = c.nLayers ∧ ∀ i < c.nLayers, s.keys[i]!.data.size = m * c.kvDim
  values : s.values.size = c.nLayers ∧ ∀ i < c.nLayers, s.values[i]!.data.size = m * c.kvDim

/-- A step adds one row to every layer and leaves the others as they are. -/
theorem step_grows {m : Nat} {s : Cache} (h : Full c m s) (x : Nat) :
    let s' := (s.step c ps x).2
    Full c (m + 1) s' ∧ ∀ i < c.nLayers, ∀ n ≤ m,
      firstRows c.kvDim n s'.keys[i]! = firstRows c.kvDim n s.keys[i]! ∧
      firstRows c.kvDim n s'.values[i]! = firstRows c.kvDim n s.values[i]! := by
  rw [step_eq]
  have go : ∀ j ≤ c.nLayers, ∀ x : FloatArray,
      let r := (List.range j).foldl (turn c ps s.len) (x, s.keys, s.values)
      r.2.1.size = c.nLayers ∧ r.2.2.size = c.nLayers ∧ ∀ i < c.nLayers,
        r.2.1[i]!.data.size = (if i < j then m + 1 else m) * c.kvDim ∧
        r.2.2[i]!.data.size = (if i < j then m + 1 else m) * c.kvDim ∧ ∀ n ≤ m,
        firstRows c.kvDim n r.2.1[i]! = firstRows c.kvDim n s.keys[i]! ∧
        firstRows c.kvDim n r.2.2[i]! = firstRows c.kvDim n s.values[i]! := by
    intro j
    induction j with
    | zero => intro _ x; exact ⟨h.keys.1, h.values.1, fun i hi => ⟨by simp [h.keys.2 i hi], by simp [h.values.2 i hi],
        fun _ _ => ⟨rfl, rfl⟩⟩⟩
    | succ j ih =>
      intro hj x
      obtain ⟨h1, h2, h3⟩ := ih (by omega) x
      simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
      generalize (List.range j).foldl (turn c ps s.len) (x, s.keys, s.values) = r at h1 h2 h3 ⊢
      refine ⟨by simpa [turn] using h1, by simpa [turn] using h2, fun i hi => ?_⟩
      simp only [turn]
      rw [get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega)]
      obtain ⟨a, b, e⟩ := h3 i hi
      by_cases hij : j = i
      · subst hij
        simp only [Nat.lt_irrefl, ite_false] at a b
        have sz : ∀ {a y : FloatArray}, a.data.size = m * c.kvDim → y.data.size = 1 * c.kvDim →
            (appendRow a y).data.size = (m + 1) * c.kvDim := by
          intro a y ha hy; rw [appendRow_eq]; simp [ha, hy, Nat.succ_mul]
        simp only [ite_true, Nat.lt_succ_self]
        refine ⟨sz a (size_tab _ _ _), sz b (size_matNT _ _ _ _ _), fun n hn => ?_⟩
        have hn' := Nat.mul_le_mul_right c.kvDim hn
        rw [firstRows_append (by omega), firstRows_append (by omega)]
        exact e n hn
      · simp only [hij, ite_false, show (i < j + 1) = (i < j) from propext ⟨fun _ => by omega, fun _ => by omega⟩]
        exact ⟨a, b, e⟩
  obtain ⟨h1, h2, h3⟩ := go c.nLayers (Nat.le_refl _) (embedRows c.dModel #[x] (W c ps .embed))
  refine ⟨⟨by simp [h.len], ⟨h1, fun i hi => ?_⟩, ⟨h2, fun i hi => ?_⟩⟩, fun i hi => (h3 i hi).2.2⟩
  · simpa [hi] using (h3 i hi).1
  · simpa [hi] using (h3 i hi).2.1

theorem full_empty (c : Config) : Full c 0 (Cache.empty c) := by
  refine ⟨rfl, ⟨by simp [Cache.empty], fun i hi => ?_⟩, ⟨by simp [Cache.empty], fun i hi => ?_⟩⟩ <;>
  · simp only [Cache.empty]
    rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
    simp; rfl

theorem cacheOf_full (t : List Nat) : Full c t.length (cacheOf c ps t) := by
  rw [← List.reverse_reverse t]
  induction t.reverse with
  | nil => simpa [cacheOf_nil] using full_empty c
  | cons x t ih => rw [List.reverse_cons, cacheOf_snoc]; simpa using (step_grows ih x).1

theorem cutCache_full {m : Nat} {s : Cache} (h : Full c m s) : cutCache c s m = s := by
  have all : ∀ {a : Array FloatArray}, a.size = c.nLayers → (∀ i < c.nLayers, a[i]!.data.size = m * c.kvDim) →
      a.map (firstRows c.kvDim m) = a := by
    intro a h1 h2
    refine Array.ext (by simp) fun i hi hi' => ?_
    have := h2 i (by omega)
    rw [getElem!_pos a i hi'] at this
    rw [Array.getElem_map]
    exact data_ext (Array.extract_eq_self_of_le (by omega))
  unfold cutCache
  rw [all h.keys.1 h.keys.2, all h.values.1 h.values.2, ← h.len]

theorem cutCache_step {m n : Nat} {s : Cache} (h : Full c m s) (hn : n ≤ m) (x : Nat) :
    cutCache c (s.step c ps x).2 n = cutCache c s n := by
  obtain ⟨h', e⟩ := step_grows (ps := ps) h x
  have all : ∀ {a b : Array FloatArray}, a.size = c.nLayers → b.size = c.nLayers →
      (∀ i < c.nLayers, firstRows c.kvDim n a[i]! = firstRows c.kvDim n b[i]!) →
      a.map (firstRows c.kvDim n) = b.map (firstRows c.kvDim n) := by
    intro a b ha hb hab
    refine Array.ext (by simp [ha, hb]) fun i hi hi' => ?_
    simp only [Array.size_map] at hi hi'
    have := hab i (by omega)
    rw [getElem!_pos a i hi, getElem!_pos b i hi'] at this
    simpa using this
  unfold cutCache
  rw [all h'.keys.1 h.keys.1 fun i hi => (e i hi n hn).1, all h'.values.1 h.values.1 fun i hi => (e i hi n hn).2]

/-- **Cutting back is forgetting**: the first `n` rows are the cache of the first `n` tokens. -/
theorem cutCache_cacheOf (t : List Nat) {n : Nat} (hn : n ≤ t.length) :
    cutCache c (cacheOf c ps t) n = cacheOf c ps (t.take n) := by
  have go : ∀ us : List Nat, cutCache c (cacheOf c ps (t.take n ++ us.reverse)) n = cacheOf c ps (t.take n) := by
    intro us
    induction us with
    | nil =>
      have := cutCache_full (cacheOf_full (c := c) (ps := ps) (t.take n))
      rw [List.length_take, Nat.min_eq_left hn] at this
      simpa using this
    | cons x us ih =>
      rw [List.reverse_cons, ← List.append_assoc, cacheOf_snoc,
        cutCache_step (cacheOf_full _) (by simp; omega), ih]
  simpa using go (t.drop n).reverse

/-! ## The laws, and what follows -/

theorem cached_lawful (c : Config) (ps : Params) :
    (cached c ps).Lawful (fun s t => s = cacheOf c ps t) (logitsAfter c ps) where
  logits ts h := by
    subst h
    simp only [cached, ← Array.foldl_toList, feed_eq]; simp
  read ts h := by
    subst h
    simp only [cached, ← Array.foldl_toList, feed_eq]
  add ts h := by
    subst h
    simp only [cached, ← Array.foldl_toList, add_eq]
  keep h hn := by subst h; exact cutCache_cacheOf _ hn

/-- `Decode.generate`, greedy, is the plain way. -/
theorem generate_plain {s : Sampling} (hs : s.temperature ≤ 0) (prompt : Array Nat) (n seed : Nat) (stop : List Nat) :
    Decode.generate c ps prompt n s seed stop =
      (plain (fun t => argmax (logitsAfter c ps t)) stop.contains n prompt.toList).toArray := by
  unfold Decode.generate
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size]
  have pick : ∀ (l : FloatArray) (g : Rng), (sample s l g).1 = argmax l := by
    intro l g; simp only [sample, hs, ite_true]
  simp only [pick]
  have go : ∀ (l : List Nat) (t : List Nat) (g : Rng) (out : Array Nat),
      (forIn (m := Id) l (cacheOf c ps t, logitsAfter c ps t, g, out) fun _ r =>
        if stop.contains (argmax r.2.1) = true then
          pure (ForInStep.done (r.1, r.2.1, (sample s r.2.1 r.2.2.1).2, r.2.2.2.push (argmax r.2.1)))
        else
          pure (ForInStep.yield ((r.1.step c ps (argmax r.2.1)).2, (r.1.step c ps (argmax r.2.1)).1,
            (sample s r.2.1 r.2.2.1).2, r.2.2.2.push (argmax r.2.1)))).run.2.2.2 =
      out ++ plain (fun t => argmax (logitsAfter c ps t)) stop.contains l.length t := by
    intro l
    induction l with
    | nil => intro t g out; simp [plain]
    | cons _ l ih =>
      intro t g out
      rw [List.forIn_cons]
      by_cases h : stop.contains (argmax (logitsAfter c ps t)) = true
      · simp only [h, ite_true, pure_bind, List.length_cons, plain, Id.run_pure]
        apply Array.ext'; simp
      · simp only [h, ite_false, Bool.false_eq_true, pure_bind, List.length_cons, plain]
        rw [← cacheOf_snoc, ← logitsAfter_snoc]
        refine (ih (t ++ [argmax (logitsAfter c ps t)]) _ _).trans ?_
        apply Array.ext'; simp
  have := go (List.range' 0 ((n - 0 + 1 - 1) / 1)) prompt.toList ⟨seed.toUInt64 * 11400714819323198485 + 5⟩ #[]
  simp only [List.length_range'] at this
  simp only [cacheOf, logitsAfter, Array.toArray_toList, Nat.sub_zero, Nat.add_sub_cancel, Nat.div_one] at this ⊢
  refine this.trans ?_
  apply Array.ext'; simp

/-- **Speculative decoding is greedy decoding.** With any drafter and any number of
guesses, `write` gives the tokens that `Decode.generate` gives at temperature 0, also with
stop tokens. -/
theorem generate_eq {δ : Type} (D : Drafter δ) (drafter : Array Nat → δ) (k : Nat) {prompt : Array Nat}
    (h0 : prompt ≠ #[]) (n : Nat) {s : Sampling} (hs : s.temperature ≤ 0) (seed : Nat) (stop : List Nat) :
    (write (cached c ps) argmax D (Cache.empty c) drafter k prompt n stop.contains).1 =
      Decode.generate c ps prompt n s seed stop := by
  rw [generate_plain hs, write_eq (cached_lawful c ps) cacheOf_nil.symm drafter k h0]

end LMProof.Speculative
