import LMProofKv.BatchExact

/-!
# Speculative decoding in one pass

`LMProof.Speculative` guesses with something cheap and checks with the model. Here the model
is `Batch.forward`, which checks all of a round's guesses in one pass, so that every weight
is read from memory once for all of them.

`generate_eq`: the tokens are those of `LMProof.Decode.generate`, greedy, one token at a time,
whatever makes the guesses. `caches_right`: after every round, the model's cache and the
drafting model's are the ones that `LMProof.Decode` would have after the text so far without
its last token. `same_model_accepts`: a model that drafts for itself has every guess
accepted.

Like `BatchExact`, this is about the Lean definitions; that the C that runs agrees with them
is tested. Core Lean only.
-/

namespace LMProofKv.Batch

open LMProof.Model LMProof.Decode LMProof.CacheExact LMProof.Speculative

/-- The first `n` numbers, in place when the array has no other owner. -/
@[extern "lmproof_kv_shrink"]
def shrink (x : FloatArray) (n : @& Nat) : FloatArray := cut x 0 n

/-- Forget all but the first `n` tokens. -/
def Cache.keep (c : Config) (s : Cache) (n : Nat) : Cache :=
  { keys := s.keys.map (shrink · (room c.kvDim n)), values := s.values.map (shrink · (n * c.kvDim)), len := n }

/-- The decoder that reads many tokens in a pass. -/
def onePass (c : Config) (m : Weights) : LMProof.Speculative.Model Cache FloatArray where
  read s ts :=
    let (ls, caches) := forward c m #[s] #[{ text := 0, tokens := ts, every := true }]
    ((Array.range ts.size).map fun i => cut ls[0]! (i * c.vocab) ((i + 1) * c.vocab), caches[0]!)
  add s ts := (forward c m #[s] #[{ text := 0, tokens := ts, logits := false }]).2[0]!
  keep := Cache.keep c

variable {c : Config} {ps : Params}

/-- `forward_exact` for one text. -/
theorem forward_one (hdvd : c.nHeads % c.nKv = 0) {s : Cache} {t : List Nat} (h : Same c ps s t) (q : Part)
    (hq : q.text = 0) :
    let r := forward c (Weights.of c ps) #[s] #[q]
    (r.1[0]!.data.size = q.wanted * c.vocab ∧ ∀ i < q.wanted, Row c.vocab i r.1[0]!
      (logitsAfter c ps (t ++ q.tokens.toList.take (q.tokens.size - q.wanted + i + 1)))) ∧
    Same c ps r.2[0]! (t ++ q.tokens.toList) := by
  have := (forward_exact (c := c) (ps := ps) (caches := #[s]) (parts := #[q]) hdvd (fun _ => t)
    (fun j hj => by obtain rfl : j = 0 := by simpa using hj
                    simp [hq])
    (fun j hj j' hj' _ => by simp at hj hj'; omega)
    (fun j hj => by obtain rfl : j = 0 := by simpa using hj
                    simpa [hq] using h)).2.2.1 0 (by simp)
  simpa [hq] using this

theorem same_empty : Same c ps (Cache.empty c) [] := by
  refine ⟨rfl, by simp [Cache.empty], by simp [Cache.empty], fun i hi => ?_⟩
  rw [cacheOf_nil]
  simp only [Cache.empty, LMProof.Decode.Cache.empty]
  rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
  exact ⟨panels_empty _ _, trivial⟩

theorem Same.keep {s : Cache} {t : List Nat} (h : Same c ps s t) {n : Nat} (hn : n ≤ t.length) :
    Same c ps (s.keep c n) (t.take n) := by
  have full := cacheOf_full (c := c) (ps := ps) t
  refine ⟨by simp [Cache.keep, hn], by simp [Cache.keep, h.keys], by simp [Cache.keep, h.values], fun i hi => ?_⟩
  have ⟨a, b⟩ := h.rows i hi
  rw [← cutCache_cacheOf t hn, List.length_take, Nat.min_eq_left hn]
  simp only [Cache.keep, cutCache]
  have get : ∀ {xs : Array FloatArray} (f : FloatArray → FloatArray), xs.size = c.nLayers → (xs.map f)[i]! = f xs[i]! := by
    intro xs f hx
    rw [getElem!_pos _ i (by simpa [hx] using hi), Array.getElem_map, getElem!_pos xs i (by omega)]
  rw [get _ h.keys, get _ h.values, get _ full.keys.1, get _ full.values.1, b]
  refine ⟨⟨?_, fun j hj l hl => ?_⟩, rfl⟩
  · rw [shrink, size_cut _ (by rw [a.1]; exact room_mono hn), Nat.sub_zero]
  · have fr : firstRows c.kvDim n (cacheOf c ps t).keys[i]! = cut (cacheOf c ps t).keys[i]! 0 (n * c.kvDim) := rfl
    rw [fr, cut_get _ (by rw [Nat.zero_add]; exact idx_lt hj hl), shrink,
      cut_get _ (by rw [Nat.zero_add]; exact slot_lt hj hl), Nat.zero_add, Nat.zero_add]
    exact a.2 j (by omega) l hl

/-- `onePass` has the laws, against the decoder that reads one token at a time. -/
theorem onePass_lawful (hdvd : c.nHeads % c.nKv = 0) :
    (onePass c (Weights.of c ps)).Lawful (Same c ps) (logitsAfter c ps) where
  logits {s t} ts h := by
    have ⟨⟨h1, h2⟩, _⟩ := forward_one hdvd h { text := 0, tokens := ts, every := true } rfl
    simp only [Part.wanted, ite_true, Nat.sub_self, Nat.zero_add] at h1 h2
    simp only [onePass]
    apply List.ext_getElem (by simp)
    intro i hi hi'
    have hi : i < ts.size := by simpa using hi'
    simp only [Array.getElem_toList, Array.getElem_map, Array.getElem_range, List.getElem_map, List.getElem_range]
    have hv := (whole_logits (c := c) (ps := ps) hdvd (t ++ ts.toList) (r := t.length + i) (by simp; omega)).1
    rw [Nat.add_assoc, List.take_append, List.take_of_length_le (by omega), Nat.add_sub_cancel_left] at hv
    have hle := Nat.mul_le_mul_right c.vocab (show i + 1 ≤ ts.size from hi)
    have hc := size_cut _ (i := i * c.vocab) (Nat.le_trans hle (Nat.le_of_eq h1.symm))
    rw [← Nat.sub_mul, Nat.add_sub_cancel_left, Nat.one_mul] at hc
    refine ext' (hc.trans hv.symm) fun l hl => ?_
    rw [hc] at hl
    rw [cut_get _ (by rw [Nat.succ_mul]; omega)]
    exact h2 i hi l hl
  read ts h := (forward_one hdvd h { text := 0, tokens := ts, every := true } rfl).2
  add ts h := (forward_one hdvd h { text := 0, tokens := ts, logits := false } rfl).2
  keep h hn := h.keep hn

/-- **Speculative decoding in one pass per round is greedy decoding, one token at a time.**
With any drafter, any number of guesses and any stop tokens. -/
theorem generate_eq (hdvd : c.nHeads % c.nKv = 0) {δ : Type} (D : Drafter δ) (drafter : Array Nat → δ) (k : Nat)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) {s : Sampling} (hs : s.temperature ≤ 0) (seed : Nat)
    (stop : List Nat) :
    (write (onePass c (Weights.of c ps)) argmax D (Cache.empty c) drafter k prompt n stop.contains).1 =
      LMProof.Decode.generate c ps prompt n s seed stop := by
  rw [generate_plain hs, write_eq (onePass_lawful hdvd) same_empty drafter k h0]

/-- **Both caches are right after every round**, however many guesses were right: a model
`c'` drafts for a model `c`. -/
theorem caches_right (hdvd : c.nHeads % c.nKv = 0) {c' : Config} {ps' : Params} (hdvd' : c'.nHeads % c'.nKv = 0)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (ks : List Nat) :
    let M := onePass c (Weights.of c ps)
    let M' := onePass c' (Weights.of c' ps')
    let s := rounds M argmax (drafted M' argmax) (start M (Cache.empty c) (M'.add (Cache.empty c')) prompt) ks
    Same c ps s.model s.text.toList.dropLast ∧ Same c' ps' s.drafter s.text.toList.dropLast :=
  rounds_hold (onePass_lawful hdvd) (drafted_lawful (onePass_lawful hdvd')) ks h0
    (start_holds (onePass_lawful hdvd) same_empty _ prompt)
    (by simpa [start] using (onePass_lawful (ps := ps') hdvd').add prompt.pop same_empty)

/-- A model that drafts for itself has every guess accepted, in every round. -/
theorem same_model_accepts (hdvd : c.nHeads % c.nKv = 0) {prompt : Array Nat} (h0 : prompt ≠ #[]) (ks : List Nat) (k : Nat) :
    let M := onePass c (Weights.of c ps)
    let D := drafted M argmax
    (round M argmax D k (rounds M argmax D (start M (Cache.empty c) (M.add (Cache.empty c)) prompt) ks)).1.2 = (k, k) := by
  have ⟨a, b⟩ := caches_right (ps := ps) (ps' := ps) hdvd hdvd h0 ks
  exact accepts_all (onePass_lawful hdvd) (onePass_lawful hdvd) (fun _ => rfl) k
    (rounds_text (onePass_lawful hdvd) ks h0 (start_holds (onePass_lawful hdvd) same_empty _ prompt)) a b

end LMProofKv.Batch
