import LMProofKv.Index

/-!
# The picker never drops a true top match

* `score_le_bound`: the bound of a box is at least the score of every row in it.
* `exactTop_sound`: for every head, a row of a block that `exactTop k` did not load
  is matched or beaten by `k` rows that it did load. `exactTop_top` is the case
  `k = 1`.

**About rounding.** The proofs use only that addition is monotone, that multiplying
by a fixed number of either sign is monotone or antitone, and that the order is total
(`OrderedArith`). They use no associativity and no distributivity. Rational
arithmetic that rounds after every operation by any monotone function has these
properties (`Rounded`, and its instance), and so does IEEE arithmetic in any
rounding mode as long as nothing is a NaN. So no margin has to be added to the
bound for rounding. Lean's `Float` is opaque, so for `Float` itself that last step
is an argument, not a theorem; `lmproof-kv-check` counts violations.

What is not claimed: that a *fixed number* of blocks, `Choice.topBox n`, holds the
best row. It need not, and `LMProofKv.Examples` has a case where it does not.

Core Lean only.
-/

namespace LMProofKv

open ProofFormer ProofFormer.Buffer

/-- Arithmetic that respects the order, as rounded arithmetic does. -/
class OrderedArith (α : Type) [Add α] [Mul α] [Zero α] [LE α] : Prop where
  trans {a b c : α} : a ≤ b → b ≤ c → a ≤ c
  total (a b : α) : a ≤ b ∨ b ≤ a
  add_le {a b c d : α} : a ≤ b → c ≤ d → a + c ≤ b + d
  mul_le {q a b : α} : 0 ≤ q → a ≤ b → q * a ≤ q * b
  mul_ge {q a b : α} : q ≤ 0 → a ≤ b → q * b ≤ q * a

/-- Rationals, rounded by `r` after every operation. -/
structure Rounded (r : Rat → Rat) where
  val : Rat

namespace Rounded
variable {r : Rat → Rat}
instance : Add (Rounded r) := ⟨fun a b => ⟨r (a.val + b.val)⟩⟩
instance : Mul (Rounded r) := ⟨fun a b => ⟨r (a.val * b.val)⟩⟩
instance : Zero (Rounded r) := ⟨⟨0⟩⟩
instance : LE (Rounded r) := ⟨fun a b => a.val ≤ b.val⟩
instance : DecidableLE (Rounded r) := fun a b => inferInstanceAs (Decidable (a.val ≤ b.val))
instance : Inhabited (Rounded r) := ⟨0⟩

/-- Whatever the rounding, as long as it is monotone. -/
theorem orderedArith (hr : ∀ a b : Rat, a ≤ b → r a ≤ r b) : OrderedArith (Rounded r) where
  trans h h' := Rat.le_trans h h'
  total a b := Rat.le_total
  add_le {a b c d} h h' := hr _ _ (Rat.le_trans (Rat.add_le_add_right.2 h) (Rat.add_le_add_left.2 h'))
  mul_le {q a b} h h' := hr _ _ (Rat.mul_le_mul_of_nonneg_left h' h)
  mul_ge {q a b} h h' := hr _ _ (by
    have h : q.val ≤ 0 := h
    have h' : a.val ≤ b.val := h'
    have := Rat.mul_le_mul_of_nonneg_left h' (show 0 ≤ -q.val by have := Rat.neg_le_neg h; simpa using this)
    rw [Rat.neg_mul, Rat.neg_mul] at this
    have := Rat.neg_le_neg this
    simpa using this)
end Rounded

section
variable {A α : Type} {extra : Block A → ByteArray} [Buffer A α] [LawfulBuffer A] [Add α] [Mul α] [Zero α] [LE α] [DecidableLE α] [OrderedArith α]

omit [DecidableLE α] in
theorem OrderedArith.refl (a : α) : a ≤ a := (OrderedArith.total a a).elim id id

theorem leastOf_le (f : Nat → α) : ∀ n, ∀ r ≤ n, leastOf f n ≤ f r
  | 0, r, h => by obtain rfl : r = 0 := by omega
                  exact OrderedArith.refl _
  | n + 1, r, h => by
    simp only [leastOf]
    by_cases e : r = n + 1
    · subst e; split
      · exact OrderedArith.refl _
      · rename_i h'; exact (OrderedArith.total _ _).resolve_left h'
    · have ih := leastOf_le f n r (by omega)
      split
      · rename_i h'; exact OrderedArith.trans h' ih
      · exact ih

theorem le_mostOf (f : Nat → α) : ∀ n, ∀ r ≤ n, f r ≤ mostOf f n
  | 0, r, h => by obtain rfl : r = 0 := by omega
                  exact OrderedArith.refl _
  | n + 1, r, h => by
    simp only [mostOf]
    by_cases e : r = n + 1
    · subst e; split
      · exact OrderedArith.refl _
      · rename_i h'; exact (OrderedArith.total _ _).resolve_left h'
    · have ih := le_mostOf f n r (by omega)
      split
      · rename_i h'; exact OrderedArith.trans ih h'
      · exact ih

omit [DecidableLE α] in
theorem sumTo_le {f g : Nat → α} : ∀ n, (∀ l < n, f l ≤ g l) → sumTo n f ≤ sumTo n g
  | 0, _ => by simpa using OrderedArith.refl (0 : α)
  | n + 1, h => by
    rw [sumTo_succ, sumTo_succ]
    exact OrderedArith.add_le (sumTo_le n fun l hl => h l (by omega)) (h n (by omega))

/-- **The bound holds.** Head `h`'s score of any row of a block is at most the
bound that the block's entry gives, whatever the rounding. The head reads inside the
key row (`hw`), which holds whenever the query heads divide evenly among the
key heads (`Query.off_le`). -/
theorem score_le_bound (y : Query A) (h : Nat) (b : Block A) {r : Nat} (hr : r < b.rows)
    (hw : y.off h + y.hd ≤ y.width) : score y h b.keys r ≤ bound y h (entryOf extra y.width b) := by
  refine sumTo_le _ fun l hl => ?_
  have hc : y.off h + l < y.width := by omega
  have e : r * y.width + y.off h + l = r * y.width + (y.off h + l) := by omega
  simp only [entryOf, e]
  split
  · rename_i h0
    rw [at_ofFn _ _ hc]
    exact OrderedArith.mul_le h0 (le_mostOf (fun r => at! b.keys (r * y.width + (y.off h + l))) _ r (by omega))
  · rename_i h0
    rw [at_ofFn _ _ hc]
    exact OrderedArith.mul_ge ((OrderedArith.total _ _).resolve_left h0)
      (leastOf_le (fun r => at! b.keys (r * y.width + (y.off h + l))) _ r (by omega))

omit [Buffer A α] [LawfulBuffer A] in
theorem Query.off_le (y : Query A) {h : Nat} (hh : h < y.nh) (hd : y.nh % y.nkv = 0) : y.off h + y.hd ≤ y.width := by
  unfold Query.off Query.width
  have hg : y.nh / y.nkv * y.nkv = y.nh := Nat.div_mul_cancel (Nat.dvd_of_mod_eq_zero hd)
  have hlt : h / (y.nh / y.nkv) < y.nkv :=
    Nat.div_lt_of_lt_mul (by rw [hg]; exact hh)
  calc h / (y.nh / y.nkv) * y.hd + y.hd = (h / (y.nh / y.nkv) + 1) * y.hd := by rw [Nat.succ_mul]
    _ ≤ y.nkv * y.hd := Nat.mul_le_mul_right _ hlt

/-! ## Running against a store -/

section Gives
variable {σ : Type} {m : Type → Type} [Monad m] [LawfulMonad m]

omit [LawfulMonad m] in
theorem gives_pure {β : Type} {s : σ} {a : β} {Q : σ → Prop} (h : Q s) : Gives (pure a : StateT σ m β) s a Q :=
  ⟨s, rfl, h⟩

theorem gives_bind {β γ : Type} {x : StateT σ m β} {f : β → StateT σ m γ} {s : σ} {a : β} {b : γ} {P Q : σ → Prop}
    (h : Gives x s a P) (hf : ∀ s', P s' → Gives (f a) s' b Q) : Gives (x >>= f) s b Q := by
  obtain ⟨s', e, hp⟩ := h
  obtain ⟨s'', e', hq⟩ := hf s' hp
  exact ⟨s'', by show (x s >>= fun p => f p.1 p.2) = _; rw [e, pure_bind]; exact e', hq⟩

/-- `x` returns something that satisfies `R`, and leaves `Q` true. -/
def Yields {β : Type} (x : StateT σ m β) (s : σ) (R : β → Prop) (Q : σ → Prop) : Prop := ∃ a, R a ∧ Gives x s a Q

theorem yields_bind {β γ : Type} {x : StateT σ m β} {f : β → StateT σ m γ} {s : σ} {R : β → Prop} {R' : γ → Prop}
    {P Q : σ → Prop} (h : Yields x s R P) (hf : ∀ a s', R a → P s' → Yields (f a) s' R' Q) :
    Yields (x >>= f) s R' Q := by
  obtain ⟨a, ha, s', e, hp⟩ := h
  obtain ⟨b, hb, g⟩ := hf a s' ha hp
  exact ⟨b, hb, gives_bind ⟨s', e, rfl⟩ fun t ht => by subst ht; exact g⟩

omit [LawfulMonad m] in
theorem yields_pure {β : Type} {s : σ} {a : β} {R : β → Prop} {Q : σ → Prop} (h : R a) (hq : Q s) :
    Yields (pure a : StateT σ m β) s R Q := ⟨a, h, gives_pure hq⟩

theorem yields_foldlM {β γ : Type} {f : β → γ → StateT σ m β} {R : β → Prop} {Q : σ → Prop} :
    ∀ (l : List γ), (∀ g ∈ l, ∀ b s, R b → Q s → Yields (f b g) s R Q) →
      ∀ b s, R b → Q s → Yields (l.foldlM f b) s R Q
  | [], _, b, s, hb, hs => yields_pure hb hs
  | g :: l, h, b, s, hb, hs => by
    rw [List.foldlM_cons]
    exact yields_bind (h g (by simp) b s hb hs) fun b' s' hb' hs' =>
      yields_foldlM l (fun g' hg' => h g' (by simp [hg'])) b' s' hb' hs'

end Gives

/-! ## The search -/

section Search
variable {σ : Type} {m : Type → Type} [Monad m] [LawfulMonad m]

/-- The loaded blocks are the stream's. -/
def Real (bs : List (Block A)) (L : Loaded A) : Prop := ∀ p ∈ L, bs[p.1]? = some p.2

/-- For head `h`, every row of a block that is not loaded is reached by `k` loaded rows. -/
def Covers (y : Query A) (k : Nat) (bs : List (Block A)) (h : Nat) (L : Loaded A) : Prop :=
  ∀ i (hi : i < bs.length), L.any (·.1 == i) = false → ∀ r < bs[i].rows,
    k ≤ (allScores y h L).countP fun s => decide (score y h bs[i].keys r ≤ s)

omit [LawfulBuffer A] [OrderedArith α] in
theorem Covers.mono {y : Query A} {k h : Nat} {bs : List (Block A)} {L : Loaded A} (hc : Covers y k bs h L)
    (N : Loaded A) : Covers y k bs h (N ++ L) := by
  intro i hi hn r hr
  rw [List.any_append, Bool.or_eq_false_iff] at hn
  have := hc i hi hn.2 r hr
  simp only [allScores, List.flatMap_append, List.countP_append] at this ⊢
  omega

omit [LawfulBuffer A] in
theorem countP_mono {l : List α} {a b : α} (h : a ≤ b) :
    l.countP (fun s => decide (b ≤ s)) ≤ l.countP fun s => decide (a ≤ s) :=
  List.countP_mono_left fun s _ hs => by simpa using OrderedArith.trans h (by simpa using hs)

/-- One head's search ends with that head covered, having only added blocks. -/
theorem search_spec {S : Nat → StateT σ m (Block A)} {Q : σ → Prop} {bs : List (Block A)}
    (hS : ∀ i (hi : i < bs.length) s, Q s → Gives (S i) s bs[i] Q) (y : Query A) (h k : Nat)
    (hw : y.off h + y.hd ≤ y.width) :
    ∀ (todo : List (Nat × α)) (L : Loaded A) (s : σ), Q s → Real bs L →
      (∀ p ∈ todo, ∃ hi : p.1 < bs.length, p.2 = bound y h (entryOf extra y.width bs[p.1])) →
      todo.Pairwise (fun a b => b.2 ≤ a.2) →
      (∀ i < bs.length, L.any (·.1 == i) = false → ∃ p ∈ todo, p.1 = i) →
      Yields (search y h k S todo (allScores y h L) L) s
        (fun L' => Real bs L' ∧ Covers y k bs h L' ∧ ∃ N, L' = N ++ L) Q := by
  intro todo
  induction todo with
  | nil =>
    intro L s hs hL _ _ hall
    refine yields_pure ⟨hL, fun i hi hn => ?_, [], rfl⟩ hs
    obtain ⟨p, hp, _⟩ := hall i hi hn
    simp at hp
  | cons p todo ih =>
    intro L s hs hL hb hsort hall
    obtain ⟨i, u⟩ := p
    have ⟨hi, hu⟩ := hb (i, u) (by simp)
    simp only at hi hu
    rw [List.pairwise_cons] at hsort
    unfold search
    split
    · -- Every remaining bound is at most `u`, which `k` loaded rows reach.
      rename_i hk
      refine yields_pure ⟨hL, fun j hj hn r hr => ?_, [], rfl⟩ hs
      obtain ⟨p, hp, rfl⟩ := hall j hj hn
      have ⟨_, e⟩ := hb p hp
      have hpu : p.2 ≤ u := by
        rcases List.mem_cons.1 hp with rfl | hp'
        · exact OrderedArith.refl _
        · exact hsort.1 p hp'
      exact Nat.le_trans hk (countP_mono (OrderedArith.trans (e ▸ score_le_bound y h _ hr hw) hpu))
    · split
      · rename_i hin
        refine ih L s hs hL (fun p hp => hb p (by simp [hp])) hsort.2 fun j hj hn => ?_
        obtain ⟨p, hp, rfl⟩ := hall j hj hn
        rcases List.mem_cons.1 hp with rfl | hp'
        · rw [hin] at hn; cases hn
        · exact ⟨p, hp', rfl⟩
      · refine yields_bind (R := (· = bs[i])) (P := Q) ⟨_, rfl, hS i hi s hs⟩ fun b s' e hs' => ?_
        subst e
        have hL' : Real bs ((i, bs[i]) :: L) := by
          intro p hp
          rcases List.mem_cons.1 hp with rfl | hp'
          · exact List.getElem?_eq_getElem hi
          · exact hL p hp'
        obtain ⟨L', ⟨h1, h2, N, h3⟩, g⟩ := ih ((i, bs[i]) :: L) s' hs' hL' (fun p hp => hb p (by simp [hp])) hsort.2
          fun j hj hn => by
            rw [List.any_cons, Bool.or_eq_false_iff] at hn
            obtain ⟨p, hp, rfl⟩ := hall j hj hn.2
            rcases List.mem_cons.1 hp with rfl | hp'
            · simp at hn
            · exact ⟨p, hp', rfl⟩
        exact ⟨L', ⟨h1, h2, N ++ [(i, bs[i])], by simp [h3]⟩, g⟩

omit [Buffer A α] [LawfulBuffer A] in
/-- `ranked` lists every block once, by falling bound. -/
theorem ranked_spec (f : Entry A → α) (ix : Array (Entry A)) :
    (ranked f ix).Pairwise (fun a b => b.2 ≤ a.2) ∧
    (∀ p ∈ ranked f ix, ∃ hi : p.1 < ix.size, p.2 = f ix[p.1]) ∧
    ∀ i < ix.size, ∃ p ∈ ranked f ix, p.1 = i := by
  refine ⟨?_, fun p hp => ?_, fun i hi => ?_⟩
  · have := List.pairwise_mergeSort (le := fun (a b : Nat × α) => decide (b.2 ≤ a.2))
      (fun a b c h h' => by simp at h h' ⊢; exact OrderedArith.trans h' h)
      (fun a b => by simpa using OrderedArith.total b.2 a.2) (ix.toList.zipIdx.map fun (e, i) => (i, f e))
    exact this.imp fun h => by simpa using h
  · rw [ranked, List.mem_mergeSort, List.mem_map] at hp
    obtain ⟨⟨e, i⟩, h, rfl⟩ := hp
    rw [List.mk_mem_zipIdx_iff_getElem?] at h
    obtain ⟨hi, he⟩ := List.getElem?_eq_some_iff.1 h
    exact ⟨by simpa using hi, by simp at he ⊢; rw [he]⟩
  · refine ⟨(i, f ix[i]), ?_, rfl⟩
    rw [ranked, List.mem_mergeSort, List.mem_map]
    exact ⟨(ix[i], i), by rw [List.mk_mem_zipIdx_iff_getElem?]; simp [hi], rfl⟩

/-- **The picker never drops a true top match.** Let the index hold the boxes of a
stream's blocks `bs`, and let `S.read` return those blocks. Then `exactTop k` returns
blocks `out`, all of the stream, such that for every head and every block of the
stream either the block is in `out`, or each of its rows scores no higher than at
least `k` rows of `out`. -/
theorem exactTop_sound {S : Reader A (StateT σ m)} {Q : σ → Prop} {bs : List (Block A)}
    {ix : Array (Entry A)} (y : Query A) (hd : y.nh % y.nkv = 0) (hix : ix.toList = bs.map (entryOf extra y.width))
    (hread : ∀ i (hi : i < bs.length) s, Q s → Gives (S.read i) s bs[i] Q)
    (hhint : ∀ is s, Q s → Gives (S.hint is) s () Q) (k : Nat) (also : Choice A) {s : σ} (hs : Q s) :
    Yields (exactTop k also y ix S) s
      (fun out => (∀ b ∈ out, b ∈ bs) ∧ ∀ h < y.nh, ∀ b ∈ bs, b ∈ out ∨ ∀ r < b.rows,
        k ≤ (out.flatMap (scoresOf y h)).countP fun t => decide (score y h b.keys r ≤ t)) Q := by
  have hsz : ix.size = bs.length := by rw [← Array.length_toList, hix, List.length_map]
  have hget : ∀ i (h : i < ix.size) (h' : i < bs.length), ix[i] = entryOf extra y.width bs[i] := by
    intro i h h'
    have : ix.toList[i]'(by simpa using h) = (bs.map (entryOf extra y.width))[i]'(by simpa using h') := by simp only [hix]
    simpa using this
  unfold exactTop
  -- What `also` asks for.
  refine yields_bind (R := fun _ => True) (P := Q) ⟨(), trivial, hhint _ s hs⟩ fun _ s _ hs => ?_
  refine yields_bind (R := Real bs) (P := Q)
    (yields_foldlM _ (fun i hi L s hL hs => ?_) _ _ (by intro p hp; simp at hp) hs) fun L s hL hs => ?_
  · have hi : i < bs.length := by simp at hi; omega
    refine yields_bind (R := (· = bs[i])) (P := Q) ⟨_, rfl, hread i hi s hs⟩ fun b s' e hs' => yields_pure ?_ hs'
    subst e
    intro p hp
    rcases List.mem_cons.1 hp with rfl | hp'
    · exact List.getElem?_eq_getElem hi
    · exact hL p hp'
  -- The heads, one after another.
  have heads : ∀ n ≤ y.nh, Yields ((List.range n).foldlM
      (fun L h => search y h k S.read (ranked (bound y h) ix) (allScores y h L) L) L) s
      (fun L' => Real bs L' ∧ ∀ h < n, Covers y k bs h L') Q := by
    intro n
    induction n with
    | zero => intro _; exact yields_pure ⟨hL, fun h hh => by omega⟩ hs
    | succ n ih =>
      intro hn
      rw [List.range_succ, List.foldlM_append]
      refine yields_bind (ih (by omega)) fun L' s' ⟨h1, h2⟩ hs' => ?_
      simp only [List.foldlM_cons, List.foldlM_nil, bind_pure]
      have ⟨r1, r2, r3⟩ := ranked_spec (bound y n) ix
      obtain ⟨L'', ⟨g1, g2, N, g3⟩, g⟩ := search_spec hread y n k (y.off_le (by omega) hd) (ranked (bound y n) ix) L' s' hs' h1
        (fun p hp => by
          obtain ⟨hi, e⟩ := r2 p hp
          exact ⟨by omega, by rw [e, hget _ hi (by omega)]⟩)
        r1 (fun i hi _ => r3 i (by omega))
      refine ⟨L'', ⟨g1, fun h hh => ?_⟩, g⟩
      by_cases e : h = n
      · exact e ▸ g2
      · exact g3 ▸ (h2 h (by omega)).mono N
  refine yields_bind (heads y.nh (Nat.le_refl _)) fun L' s' ⟨h1, h2⟩ hs' => yields_pure ?_ hs'
  have hp := List.mergeSort_perm L' fun a b => decide (a.1 ≤ b.1)
  refine ⟨fun b hb => ?_, fun h hh b hb => ?_⟩
  · obtain ⟨p, hp', rfl⟩ := List.mem_map.1 hb
    exact List.mem_of_getElem? (h1 p (hp.mem_iff.1 hp'))
  · obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hb
    cases hc : L'.any (·.1 == i) with
    | true =>
      left
      obtain ⟨p, hpm, e⟩ := List.any_eq_true.1 hc
      have e : p.1 = i := by simpa using e
      have := h1 p hpm
      rw [e, List.getElem?_eq_getElem hi] at this
      exact List.mem_map.2 ⟨p, hp.mem_iff.2 hpm, (Option.some.inj this).symm⟩
    | false =>
      right
      intro r hr
      have := h2 h hh i hi hc r hr
      rw [List.flatMap_map]
      rwa [(hp.flatMap_right fun p => scoresOf y h p.2).countP_eq]

/-- The case `k = 1`: whatever the best row is, a loaded row scores as high. -/
theorem exactTop_top {S : Reader A (StateT σ m)} {Q : σ → Prop} {bs : List (Block A)}
    {ix : Array (Entry A)} (y : Query A) (hd : y.nh % y.nkv = 0) (hix : ix.toList = bs.map (entryOf extra y.width))
    (hread : ∀ i (hi : i < bs.length) s, Q s → Gives (S.read i) s bs[i] Q)
    (hhint : ∀ is s, Q s → Gives (S.hint is) s () Q) (also : Choice A) {s : σ} (hs : Q s) :
    Yields (exactTop 1 also y ix S) s
      (fun out => ∀ h < y.nh, ∀ b ∈ bs, ∀ r < b.rows, ∃ b' ∈ out, ∃ r' < b'.rows,
        score y h b.keys r ≤ score y h b'.keys r') Q := by
  obtain ⟨out, ⟨_, h⟩, g⟩ := exactTop_sound y hd hix hread hhint 1 also hs
  refine ⟨out, fun j hj b hb r hr => ?_, g⟩
  rcases h j hj b hb with hin | hc
  · exact ⟨b, hin, r, hr, OrderedArith.refl _⟩
  · obtain ⟨t, ht, hle⟩ := List.countP_pos_iff.1 (Nat.lt_of_lt_of_le Nat.zero_lt_one (hc r hr))
    obtain ⟨b', hb', ht⟩ := List.mem_flatMap.1 ht
    obtain ⟨r', hr', rfl⟩ := List.mem_map.1 ht
    exact ⟨b', hb', r', by simpa using hr', by simpa using hle⟩

end Search
end

end LMProofKv
