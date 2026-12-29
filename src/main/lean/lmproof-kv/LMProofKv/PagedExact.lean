import LMProofKv.BatchExact
import LMProofKv.Paged
import Ele.BatchingLaws

/-!
# The shared blocks give the same logits

`Paged.pass` keeps the rows of all texts in one memory. Here it is shown to be a lawful
`Ele.Batching.Model` (`model_lawful`), and with it what this is all for:

**`engine_exact`: every request gets, token for token, what `LMProof.Decode.generate` writes for it
alone**, whatever else runs, whichever blocks it shares, and however often it was paused. And
`engine_done`: all requests are finished.

The pass is not followed row by row again. `Batch.forward` is known to be exact for texts that have a
cache each (`forward_exact`), and here the two are run side by side: what the tables of the
one read is what the caches of the other have (`Finds`), before and after every part of every
layer. So their attention is equal, and then all of it is.

Nothing is assumed about `Float`. Not covered: that the C of `c/kv_batch.c` computes what the
definitions say, which `lmproof-kv-check` tests. Core Lean only.
-/

namespace LMProofKv.Paged

open LMProof.Model LMProof.Decode LMProof.CacheExact LMProofKv.Batch
open LMProof.Speculative (cacheOf logitsAfter)
open Ele.Batching (Piece)

/-! ## Writing rows -/

/-- Where a memory has entry `l < w` of row `R < n`: no two are in the same place, and all are below `size`. -/
structure Address (at' : Nat → Nat → Nat) (w n size : Nat) : Prop where
  lt : ∀ {R l : Nat}, R < n → l < w → at' R l < size
  inj : ∀ {R R' l l' : Nat}, l < w → l' < w → at' R l = at' R' l' → R = R' ∧ l = l'

theorem address_keys (w n : Nat) : Address (slot w) w n (room w n) := ⟨slot_lt, slot_inj⟩

theorem address_values (w n : Nat) : Address (fun R l => R * w + l) w n (n * w) :=
  ⟨idx_lt, fun {R R' l l'} hl hl' h => by
    by_cases e : R = R'
    · subst e; exact ⟨rfl, by omega⟩
    · exact absurd h (idx_ne e hl hl')⟩

/-- Row `R m` gets `F m`, for each `m < rows`. What is written may be read from the memory itself,
as long as it is from rows that are not written. -/
theorem write_spec {at' : Nat → Nat → Nat} {w n size : Nat} (A : Address at' w n size) {R : Nat → Nat} {rows : Nat}
    (hR : ∀ r < rows, R r < n) (hinj : ∀ r < rows, ∀ r' < rows, R r = R r' → r = r')
    {F : FloatArray → Nat → Nat → Float} {K : FloatArray} (hK : K.data.size = size) {v : Nat → Nat → Float}
    (hF : ∀ S : FloatArray, (∀ R', R' < n → (∀ r < rows, R r ≠ R') → ∀ l < w, S[at' R' l]! = K[at' R' l]!) →
      ∀ r < rows, ∀ l < w, F S r l = v r l) :
    let S := (List.range rows).foldl (fun K r => (List.range w).foldl (fun K l => K.set! (at' (R r) l) (F K r l)) K) K
    S.data.size = size ∧ (∀ r < rows, ∀ l < w, S[at' (R r) l]! = v r l) ∧
    ∀ R', R' < n → (∀ r < rows, R r ≠ R') → ∀ l < w, S[at' R' l]! = K[at' R' l]! := by
  suffices go : ∀ m ≤ rows,
      let S := (List.range m).foldl (fun K r => (List.range w).foldl (fun K l => K.set! (at' (R r) l) (F K r l)) K) K
      S.data.size = size ∧ (∀ r < m, ∀ l < w, S[at' (R r) l]! = v r l) ∧
      ∀ R', R' < n → (∀ r < m, R r ≠ R') → ∀ l < w, S[at' R' l]! = K[at' R' l]! from go rows (Nat.le_refl _)
  intro m
  induction m with
  | zero => intro _; exact ⟨hK, fun r hr => by omega, fun _ _ _ _ _ => rfl⟩
  | succ m ih =>
    intro hm
    have ⟨a, b, d⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range m).foldl (fun K r => (List.range w).foldl (fun K l => K.set! (at' (R r) l) (F K r l)) K) K = S at a b d ⊢
    have row : ∀ u ≤ w, let T := (List.range u).foldl (fun K l => K.set! (at' (R m) l) (F K m l)) S
        T.data.size = size ∧ (∀ l < u, T[at' (R m) l]! = v m l) ∧ ∀ R', R' < n → R m ≠ R' → ∀ l < w, T[at' R' l]! = S[at' R' l]! := by
      intro u
      induction u with
      | zero => intro _; exact ⟨a, fun l hl => by omega, fun _ _ _ _ _ => rfl⟩
      | succ u ih =>
        intro hu
        have ⟨a', b', d'⟩ := ih (by omega)
        simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
        generalize (List.range u).foldl (fun K l => K.set! (at' (R m) l) (F K m l)) S = T at a' b' d' ⊢
        have hv : F T m u = v m u := hF T (fun R' h h' l hl => by
          rw [d' R' h (h' m (by omega)) l hl, d R' h (fun r hr => h' r (by omega)) l hl]) m (by omega) u (by omega)
        refine ⟨by rw [size_set!, a'], fun l hl => ?_, fun R' h h' l hl => ?_⟩
        · rw [get!_set! _ _ _ _ (by rw [a']; exact A.lt (hR m (by omega)) (by omega))]
          split
          · next e => rw [hv, (A.inj (by omega) (by omega) e).2]
          · next e => exact b' l (by have : u ≠ l := fun e' => e (by rw [e']); omega)
        · rw [get!_set! _ _ _ _ (by rw [a']; exact A.lt h hl), ite_eq_right fun e => h' (A.inj (by omega) hl e).1]
          exact d' R' h h' l hl
    have ⟨a', b', d'⟩ := row w (Nat.le_refl _)
    refine ⟨a', fun r hr l hl => ?_, fun R' h h' l hl => ?_⟩
    · by_cases e : r = m
      · subst e; exact b' l hl
      · rw [d' _ (hR r (by omega)) (fun e' => e (hinj _ (by omega) _ (by omega) e'.symm)) l hl]
        exact b r (by omega) l hl
    · rw [d' R' h (h' m (by omega)) l hl]; exact d R' h (fun r hr => h' r (by omega)) l hl

theorem gather_get {at' : Nat → Nat → Nat} {w B n r l : Nat} {t : Array Nat} (X : FloatArray) (hr : r < n) (hl : l < w) :
    (gather at' w B t n X)[r * w + l]! = X[at' (place B t r) l]! := by
  unfold gather; rw [get_fn _ _ (idx_lt hr hl), div_flat hl, mod_flat hl]

theorem size_gather (at' : Nat → Nat → Nat) (w B n : Nat) (t : Array Nat) (X : FloatArray) :
    (gather at' w B t n X).data.size = n * w := by
  unfold gather; exact ProofFormer.Buffer.size_ofFn (A := FloatArray) _ _

theorem place_block {B r : Nat} (hB : 0 < B) (t : Array Nat) : place B t r / B = t[r / B]! ∧ place B t r % B = r % B := by
  unfold place; exact ⟨div_flat (Nat.mod_lt _ hB), mod_flat (Nat.mod_lt _ hB)⟩

/-- Attention that follows the table is attention over the rows that it finds. -/
theorem attend_eq {nh nkv hd B len start n : Nat} {t : Array Nat} {Q K V K' V' : FloatArray}
    (hk : Panels (nkv * hd) (len + n) K' (gatherKeys (nkv * hd) B t (len + n) K))
    (hv : V' = gatherValues (nkv * hd) B t (len + n) V) :
    attendRows nh nkv hd len start n Q K' V' = attendPaged nh nkv hd B t len start n Q K V := by
  have e : unpack (nkv * hd) (len + n) K' = gatherKeys (nkv * hd) B t (len + n) K := by
    have hs : (unpack (nkv * hd) (len + n) K').data.size = (len + n) * (nkv * hd) :=
      ProofFormer.Buffer.size_ofFn (A := FloatArray) _ _
    refine ext' (hs.trans (size_gather _ _ _ _ _ _).symm) fun k hk' => ?_
    rw [hs] at hk'
    obtain ⟨a, b, e⟩ := split_idx hk'
    rw [← e, unpack_get _ a b, hk.2 _ a _ b]
  unfold attendRows attendPaged
  simp only [e, hv]

/-! ## The two side by side -/

section Pass
variable {c : Config} {B N : Nat}

/-- What a piece's table must be like. -/
structure Good (B N : Nat) (t : Array Nat) (start m : Nat) : Prop where
  room : start + m ≤ t.size * B
  inside : ∀ (q b : Nat), t[q]? = some b → b < N
  own : m ≠ 0 → ∀ (q q' b : Nat), t[q]? = some b → t[q']? = some b → start / B ≤ q → q' = q

theorem Good.at_ {t : Array Nat} {start m r : Nat} (hB : 0 < B) (h : Good B N t start m) (hr : r < start + m) :
    t[r / B]? = some t[r / B]! ∧ place B t r < N * B := by
  have : r / B < t.size := (Nat.div_lt_iff_lt_mul hB).2 (Nat.lt_of_lt_of_le hr h.room)
  have e : t[r / B]? = some t[r / B]! := by rw [getElem?_pos t _ this, getElem!_pos t _ this]
  exact ⟨e, idx_lt (h.inside _ _ e) (Nat.mod_lt _ hB)⟩

/-- Writing a piece's new rows: they are there, and all rows of blocks that it does not write to are as before. -/
theorem put_spec {at' : Nat → Nat → Nat} {w size : Nat} (A : Address at' w (N * B) size) (hB : 0 < B) {t : Array Nat}
    {start m : Nat} (h : Good B N t start m) {K : FloatArray} (hK : K.data.size = size) (x : FloatArray) :
    let S := (List.range m).foldl (fun K r => (List.range w).foldl
      (fun K l => K.set! (at' (place B t (start + r)) l) x[r * w + l]!) K) K
    S.data.size = size ∧
    (gather at' w B t (start + m) S).data.size = (start + m) * w ∧
    (∀ r < start, ∀ l < w, (gather at' w B t (start + m) S)[r * w + l]! = (gather at' w B t start K)[r * w + l]!) ∧
    (∀ r < m, ∀ l < w, (gather at' w B t (start + m) S)[(start + r) * w + l]! = x[r * w + l]!) ∧
    ∀ R < N * B, (∀ q, t[q]? = some (R / B) → ¬ (m ≠ 0 ∧ start / B ≤ q)) → ∀ l < w, S[at' R l]! = K[at' R l]! := by
  have low : ∀ r < m, start / B ≤ (start + r) / B := fun r _ => Nat.div_le_div_right (by omega)
  -- A row before the new ones is in none of their places.
  have apart : ∀ r < start + m, ∀ r' < m, place B t (start + r') = place B t r → r = start + r' := fun r hr r' hr' e => by
    have ⟨e1, e2⟩ := place_block hB t (r := r)
    have ⟨f1, f2⟩ := place_block hB t (r := start + r')
    have g := (h.at_ hB hr).1
    have g' := (h.at_ hB (r := start + r') (by omega)).1
    rw [← e1] at g; rw [← f1, e] at g'
    have q := h.own (by omega) _ _ _ g' g (low r' hr')
    have := Nat.div_add_mod r B
    have := Nat.div_add_mod (start + r') B
    rw [e, e2] at f2; rw [q] at *; omega
  have ⟨a, b, d⟩ := write_spec (R := fun r => place B t (start + r)) (rows := m) A
    (fun r hr => (h.at_ hB (by omega)).2)
    (fun r hr r' hr' e => by have := apart (start + r') (by omega) r hr e; omega)
    (F := fun _ r l => x[r * w + l]!) hK (v := fun r l => x[r * w + l]!) (fun _ _ _ _ _ _ => rfl)
  refine ⟨a, size_gather _ _ _ _ _ _, fun r hr l hl => ?_, fun r hr l hl => ?_, fun R hR hw l hl => ?_⟩
  · rw [gather_get _ (by omega) hl, gather_get _ hr hl]
    exact d _ (h.at_ hB (by omega)).2 (fun r' hr' e => by have := apart r (by omega) r' hr' e; omega) l hl
  · rw [gather_get _ (by omega) hl]; exact b r hr l hl
  · refine d R hR (fun r hr e => ?_) l hl
    have g := (h.at_ hB (r := start + r) (by omega)).1
    rw [← (place_block hB t).1, e] at g
    exact hw _ g ⟨by omega, low r hr⟩

/-- Right sizes for `N` blocks of `B` rows. -/
structure Sized (c : Config) (B N : Nat) (s : Store) : Prop where
  keys : s.keys.size = c.nLayers
  values : s.values.size = c.nLayers
  key : ∀ i < c.nLayers, s.keys[i]!.data.size = room c.kvDim (N * B)
  value : ∀ i < c.nLayers, s.values[i]!.data.size = N * B * c.kvDim

/-- Text `j`'s cache in `C` has what its table finds in `s`: `n i` rows in layer `i`. -/
structure Finds (c : Config) (B : Nat) (t : Array Nat) (n : Nat → Nat) (s : Store) (C : Batch.Cache) : Prop where
  keys : C.keys.size = c.nLayers
  values : C.values.size = c.nLayers
  key : ∀ i < c.nLayers, Panels c.kvDim (n i) C.keys[i]! (gatherKeys c.kvDim B t (n i) s.keys[i]!)
  value : ∀ i < c.nLayers, C.values[i]! = gatherValues c.kvDim B t (n i) s.values[i]!

/-- Row `R` is the same in both. -/
def SameRow (c : Config) (R : Nat) (s s' : Store) : Prop := ∀ i < c.nLayers, ∀ l < c.kvDim,
  s'.keys[i]![slot c.kvDim R l]! = s.keys[i]![slot c.kvDim R l]! ∧
  s'.values[i]![R * c.kvDim + l]! = s.values[i]![R * c.kvDim + l]!

/-- Rows of a table stay readable if they stay the same. -/
theorem Finds.keep {t : Array Nat} {n : Nat → Nat} {s s' : Store} {C : Batch.Cache} (h : Finds c B t n s C)
    (hs : ∀ i < c.nLayers, ∀ r < n i, ∀ l < c.kvDim,
      s'.keys[i]![slot c.kvDim (place B t r) l]! = s.keys[i]![slot c.kvDim (place B t r) l]! ∧
      s'.values[i]![place B t r * c.kvDim + l]! = s.values[i]![place B t r * c.kvDim + l]!) : Finds c B t n s' C := by
  refine ⟨h.keys, h.values, fun i hi => (h.key i hi).of fun k hk => ?_, fun i hi => (h.value i hi).trans (ext' ?_ fun k hk => ?_)⟩
  · obtain ⟨a, b, e⟩ := split_idx hk
    rw [← e]; unfold gatherKeys; rw [gather_get _ a b, gather_get _ a b]; exact (hs i hi _ a _ b).1.symm
  · exact (size_gather _ _ _ _ _ _).trans (size_gather _ _ _ _ _ _).symm
  · rw [gatherValues, size_gather] at hk
    obtain ⟨a, b, e⟩ := split_idx hk
    rw [← e]; unfold gatherValues; rw [gather_get _ a b, gather_get _ a b]; exact (hs i hi _ a _ b).2.symm

/-- One text's rows of layer `i`, in the shared memory and in its own cache. -/
theorem put_reads (hB : 0 < B) {t : Array Nat} {start m : Nat} (h : Good B N t start m) {s : Store} (hs : Sized c B N s) {C : Batch.Cache}
    {i : Nat} (hi : i < c.nLayers) {n : Nat → Nat} (hn : n i = start) (hC : Finds c B t n s C) {k v : FloatArray} (hv : v.data.size = m * c.kvDim) :
    let s' : Store := { keys := s.keys.modify i (putKeys c.kvDim B t start m · k), values := s.values.modify i (putValues c.kvDim B t start m · v) }
    Sized c B N s' ∧
    Finds c B t (fun i' => if i' = i then start + m else n i') s'
      { C with keys := C.keys.modify i (packRows c.kvDim start m · k), values := C.values.modify i (Fast.appendRow · v) } ∧
    ∀ R < N * B, (∀ q, t[q]? = some (R / B) → ¬ (m ≠ 0 ∧ start / B ≤ q)) → SameRow c R s s' := by
  have ⟨a1, a2, a3, a4, a5⟩ := put_spec (address_keys c.kvDim (N * B)) hB h (hs.key i hi) k
  have ⟨b1, b2, b3, b4, b5⟩ := put_spec (address_values c.kvDim (N * B)) hB h (hs.value i hi) v
  have ek : putKeys c.kvDim B t start m s.keys[i]! k = (List.range m).foldl (fun K r => (List.range c.kvDim).foldl
      (fun K l => K.set! (slot c.kvDim (place B t (start + r)) l) k[r * c.kvDim + l]!) K) s.keys[i]! := by
    unfold putKeys; loops
  have ev : putValues c.kvDim B t start m s.values[i]! v = (List.range m).foldl (fun K r => (List.range c.kvDim).foldl
      (fun K l => K.set! (place B t (start + r) * c.kvDim + l) v[r * c.kvDim + l]!) K) s.values[i]! := by
    unfold putValues; loops
  rw [← ek] at a1 a2 a3 a4 a5
  rw [← ev] at b1 b2 b3 b4 b5
  have gk : ∀ i' < c.nLayers, (s.keys.modify i (putKeys c.kvDim B t start m · k))[i']! =
      if i = i' then putKeys c.kvDim B t start m s.keys[i']! k else s.keys[i']! := fun i' hi' =>
    modify_get _ _ _ _ (by rw [hs.keys]; exact hi')
  have gv : ∀ i' < c.nLayers, (s.values.modify i (putValues c.kvDim B t start m · v))[i']! =
      if i = i' then putValues c.kvDim B t start m s.values[i']! v else s.values[i']! := fun i' hi' =>
    modify_get _ _ _ _ (by rw [hs.values]; exact hi')
  refine ⟨⟨by simpa using hs.keys, by simpa using hs.values, fun i' hi' => ?_, fun i' hi' => ?_⟩,
    ⟨by simpa using hC.keys, by simpa using hC.values, fun i' hi' => ?_, fun i' hi' => ?_⟩, fun R hR hw i' hi' l hl => ?_⟩
  · simp only [gk i' hi']
    split
    · next e => subst e; exact a1
    · exact hs.key i' hi'
  · simp only [gv i' hi']
    split
    · next e => subst e; exact b1
    · exact hs.value i' hi'
  · simp only [gk i' hi']
    rw [modify_get _ _ _ _ (by rw [hC.keys]; exact hi')]
    by_cases e : i = i'
    · subst e
      simp only [ite_true]
      have := hC.key i hi
      rw [hn] at this
      refine packRows_panels (this.of fun q hq => ?_) fun r hr l hl => (a4 r hr l hl).symm
      obtain ⟨u, w, e⟩ := split_idx hq
      rw [← e]; exact (a3 _ u _ w).symm
    · rw [ite_eq_right e, ite_eq_right e, ite_eq_right fun h => e h.symm]; exact hC.key i' hi'
  · simp only [gv i' hi']
    rw [modify_get _ _ _ _ (by rw [hC.values]; exact hi')]
    by_cases e : i = i'
    · subst e
      simp only [ite_true]
      have e := hC.value i hi
      rw [hn] at e
      have hu := upto_rows (p := start) (m := m) (a := C.values[i]!) (y := v)
        (A := gatherValues c.kvDim B t (start + m) (putValues c.kvDim B t start m s.values[i]! v))
        ⟨by rw [e]; exact size_gather _ _ _ _ _ _, fun q hq => by
          obtain ⟨u, w, e'⟩ := split_idx hq
          rw [e, ← e']; exact (b3 _ u _ w).symm⟩ hv fun r hr l hl => (b4 r hr l hl).symm
      exact ext' (hu.1.trans b2.symm) fun q hq => hu.2 q (Nat.lt_of_lt_of_eq hq hu.1)
    · rw [ite_eq_right e, ite_eq_right e, ite_eq_right fun h => e h.symm]; exact hC.value i' hi'
  · simp only [gk i' hi', gv i' hi']
    split
    · next e => subst e; exact ⟨a5 R hR hw l hl, b5 R hR hw l hl⟩
    · exact ⟨rfl, rfl⟩

variable {ps : Array (Piece Nat)}

/-- Whether piece `j` writes to block `b`. -/
def Wrote (B : Nat) (ps : Array (Piece Nat)) (j b : Nat) : Prop :=
  ∃ q : Nat, ps[j]!.table[q]? = some b ∧ ps[j]!.tokens.size ≠ 0 ∧ ps[j]!.start / B ≤ q

/-- What the pass relies on: the tables are good, and nobody writes to another one's block. -/
structure Tables (B N : Nat) (ps : Array (Piece Nat)) : Prop where
  good : ∀ j < ps.size, Good B N ps[j]!.table ps[j]!.start ps[j]!.tokens.size
  apart : ∀ j < ps.size, ∀ j' < ps.size, j ≠ j' → ∀ b, Wrote B ps j b → ∀ q : Nat, ps[j']!.table[q]? ≠ some b

/-- The shared memory `s` and the caches `C`, one for each piece, have the same rows. Piece `j`'s new rows
are in the first `i j` layers. No row of a block that is not written to has changed since `s0`. -/
structure Side (c : Config) (B N : Nat) (ps : Array (Piece Nat)) (s0 : Store) (i : Nat → Nat) (s : Store) (C : Array Batch.Cache) : Prop where
  sized : Sized c B N s
  size : C.size = ps.size
  finds : ∀ j < ps.size, Finds c B ps[j]!.table
    (fun i' => if i' < i j then ps[j]!.start + ps[j]!.tokens.size else ps[j]!.start) s C[j]!
  other : ∀ R < N * B, (∀ j < ps.size, ¬ Wrote B ps j (R / B)) → SameRow c R s0 s

theorem get_tables {j : Nat} (hj : j < ps.size) : (ps.map (·.table))[j]! = ps[j]!.table := by
  rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, getElem!_pos ps j hj]

theorem get_part {j : Nat} (hj : j < ps.size) :
    (partsOf ps)[j]! = { text := j, tokens := ps[j]!.tokens, logits := ps[j]!.answer } := by
  unfold partsOf; rw [getElem!_pos _ j (by simpa using hj)]; simp

theorem size_partsOf : (partsOf ps).size = ps.size := by simp [partsOf]

theorem ite_le (p : Prop) [Decidable p] (a b : Nat) : (if p then a + b else a) ≤ a + b := by split <;> omega

/-- One part's rows of a layer. -/
theorem put_side (hB : 0 < B) (ht : Tables B N ps) {P : Layout}
    (hP : At (partsOf ps) (fun j => ps[j]!.start) (fun j => ps[j]!.tokens.size) P) {s0 s : Store}
    {C : Array Batch.Cache} {i J : Nat} (hi : i < c.nLayers) (hJ : J < ps.size)
    (h : Side c B N ps s0 (fun j => if j < J then i + 1 else i) s C) (k : FloatArray) {v : FloatArray} (hv : v.data.size = P.n * c.kvDim) :
    Side c B N ps s0 (fun j => if j < J + 1 then i + 1 else i) (putRows c P B (ps.map (·.table)) i k v s J)
      (addRows c P i k v C J) := by
  obtain ⟨hp, hn, hP⟩ := hP
  obtain ⟨e1, e2, e3⟩ := hP J (by rw [size_partsOf]; exact hJ)
  have hJn := Nat.mul_le_mul_right c.kvDim (total_mono (fun j => ps[j]!.tokens.size) (size_partsOf ▸ hJ : J < (partsOf ps).size))
  rw [← hn] at hJn
  have ⟨a, b, d⟩ := put_reads (k := Batch.cut k (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim))
    (v := Batch.cut v (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim)) hB (ht.good J hJ) h.sized hi (by simp) (h.finds J hJ)
    (by rw [size_cut _ (by rw [e1, e3, hv]; exact hJn), ← Nat.sub_mul, Nat.add_sub_cancel_left, e3])
  have es : putRows c P B (ps.map (·.table)) i k v s J = { keys := s.keys.modify i (putKeys c.kvDim B ps[J]!.table ps[J]!.start ps[J]!.tokens.size · (Batch.cut k (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim))), values := s.values.modify i (putValues c.kvDim B ps[J]!.table ps[J]!.start ps[J]!.tokens.size · (Batch.cut v (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim))) } := by
    simp only [putRows, get_tables hJ, e2, e3]
  have ec : addRows c P i k v C J = C.modify J fun s => { s with keys := s.keys.modify i (packRows c.kvDim ps[J]!.start ps[J]!.tokens.size · (Batch.cut k (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim))), values := s.values.modify i (Fast.appendRow · (Batch.cut v (P.row[J]! * c.kvDim) ((P.row[J]! + P.size J) * c.kvDim))) } := by
    simp only [addRows, hp, get_part hJ, e2, e3]
  rw [es, ec]
  refine ⟨a, by simpa using h.size, fun j hj => ?_, fun R hR hw i' hi' l hl => ?_⟩
  · by_cases e : j = J
    · subst e
      rw [modify_get _ _ _ _ (by rw [h.size]; exact hj), ite_eq_left rfl]
      refine cast ?_ b
      congr 1
      funext i'
      simp only [Nat.lt_irrefl, ite_false, Nat.lt_succ_self, ite_true]
      split
      · next e => rw [ite_eq_left (by omega)]
      · next e => simp only [show (i' < i + 1) = (i' < i) from propext ⟨fun _ => by omega, fun _ => by omega⟩]
    · rw [modify_other _ _ fun e' => e e'.symm]
      simp only [show (j < J + 1) = (j < J) from propext ⟨fun _ => by omega, fun _ => by omega⟩]
      refine (h.finds j hj).keep fun i' hi' r hr l hl => ?_
      have ⟨g1, g2⟩ := (ht.good j hj).at_ hB (r := r) (Nat.lt_of_lt_of_le hr (ite_le _ _ _))
      refine d _ g2 (fun q hq hw => ?_) i' hi' l hl
      rw [(place_block hB _).1] at hq
      exact ht.apart J hJ j hj (fun h => e h.symm) _ ⟨q, hq, hw⟩ _ g1
  · have x := h.other R hR hw i' hi' l hl
    have y := d R hR (fun q hq hw' => hw J hJ ⟨q, hq, hw'⟩) i' hi' l hl
    exact ⟨y.1.trans x.1, y.2.trans x.2⟩

/-- One step of `attend`. -/
theorem attend_step {P : Layout} {tables : Array (Array Nat)} {i J : Nat} {q k v : FloatArray} {s : Store} {C : Array Batch.Cache} {a : FloatArray}
    (h : attendRows c.nHeads c.nKv c.headDim P.pos[J]! P.row[J]! (P.size J) q (addRows c P i k v C J)[P.parts[J]!.text]!.keys[i]!
        (addRows c P i k v C J)[P.parts[J]!.text]!.values[i]! =
      attendPaged c.nHeads c.nKv c.headDim B tables[J]! P.pos[J]! P.row[J]! (P.size J) q
        (putRows c P B tables i k v s J).keys[i]! (putRows c P B tables i k v s J).values[i]!) :
    Fast.appendRow a (attendPaged c.nHeads c.nKv c.headDim B tables[J]! P.pos[J]! P.row[J]! (P.size J) q
        (putRows c P B tables i k v s J).keys[i]! (putRows c P B tables i k v s J).values[i]!) =
      Fast.appendRow a (attendRows c.nHeads c.nKv c.headDim P.pos[J]! P.row[J]! (P.size J) q (addRows c P i k v C J)[P.parts[J]!.text]!.keys[i]!
        (addRows c P i k v C J)[P.parts[J]!.text]!.values[i]!) := by rw [h]

/-- **Attention is the same**, and afterwards both still have the same rows. -/
theorem attend_side (hB : 0 < B) (ht : Tables B N ps) {P : Layout}
    (hP : At (partsOf ps) (fun j => ps[j]!.start) (fun j => ps[j]!.tokens.size) P) {s0 s : Store}
    {C : Array Batch.Cache} {i : Nat} (hi : i < c.nLayers) (h : Side c B N ps s0 (fun _ => i) s C) (q k : FloatArray) {v : FloatArray}
    (hv : v.data.size = P.n * c.kvDim) :
    let r := attend c P B (ps.map (·.table)) i q k v s
    let r' := Batch.attend c P i q k v C
    Side c B N ps s0 (fun _ => i + 1) r.1 r'.1 ∧ r.2 = r'.2 := by
  have hs : P.parts.size = ps.size := by rw [hP.1, size_partsOf]
  suffices go : ∀ J ≤ ps.size,
      let r := (List.range J).foldl (fun (s, a) j =>
        let s := putRows c P B (ps.map (·.table)) i k v s j
        (s, Fast.appendRow a (attendPaged c.nHeads c.nKv c.headDim B (ps.map (·.table))[j]! P.pos[j]! P.row[j]! (P.size j) q
          s.keys[i]! s.values[i]!))) (s, FloatArray.empty)
      let r' := (List.range J).foldl (fun (caches, a) j =>
        let caches := addRows c P i k v caches j
        (caches, Fast.appendRow a (attendRows c.nHeads c.nKv c.headDim P.pos[j]! P.row[j]! (P.size j) q
          caches[P.parts[j]!.text]!.keys[i]! caches[P.parts[j]!.text]!.values[i]!))) (C, FloatArray.empty)
      Side c B N ps s0 (fun j => if j < J then i + 1 else i) r.1 r'.1 ∧ r.2 = r'.2 by
    have ⟨a, b⟩ := go ps.size (Nat.le_refl _)
    unfold attend Batch.attend
    rw [hs]
    exact ⟨⟨a.sized, a.size, fun j hj => by simpa only [hj, ite_true] using a.finds j hj, a.other⟩, b⟩
  intro J
  induction J with
  | zero => intro _; exact ⟨by simpa using h, rfl⟩
  | succ J ih =>
    intro hJ
    have ⟨a, b⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range J).foldl _ (s, FloatArray.empty) = r at a b ⊢
    generalize (List.range J).foldl _ (C, FloatArray.empty) = r' at a b ⊢
    obtain ⟨s1, a1⟩ := r
    obtain ⟨C1, a2⟩ := r'
    simp only at a b ⊢
    subst b
    have g := put_side hB ht hP hi (by omega : J < ps.size) a k hv
    refine ⟨g, ?_⟩
    have f := g.finds J (by omega)
    obtain ⟨e1, e2, e3⟩ := hP.2.2 J (by rw [size_partsOf]; omega)
    simp only [Nat.lt_succ_self, ite_true] at f
    have fk := f.key i hi
    have fv := f.value i hi
    simp only [Nat.lt_succ_self, ite_true] at fk fv
    have ht' : P.parts[J]!.text = J := by rw [hP.1, get_part (by omega)]
    refine attend_step ?_
    rw [ht', get_tables (by omega), e2, e3]
    exact attend_eq (nh := c.nHeads) (nkv := c.nKv) (hd := c.headDim) fk fv

/-- If two ways to attend give the same, so does the layer. -/
theorem layer_side {σ σ' : Type} {Rel' : σ → σ' → Prop} (m : Batch.Weights) (P : Layout) (i : Nat)
    {att : Nat → FloatArray → FloatArray → FloatArray → σ → σ × FloatArray}
    {att' : Nat → FloatArray → FloatArray → FloatArray → σ' → σ' × FloatArray} {s : σ} {s' : σ'}
    (h : ∀ q k v, v.data.size = P.n * c.kvDim → Rel' (att i q k v s).1 (att' i q k v s').1 ∧ (att i q k v s).2 = (att' i q k v s').2)
    (x : FloatArray) :
    let r := layerWith c m P att (s, x) i
    let r' := layerWith c m P att' (s', x) i
    Rel' r.1 r'.1 ∧ r.2 = r'.2 := by
  simp only [layerWith]
  have ⟨a, b⟩ := h (rotate (P.cos, P.sin) 1 P.n P.n c.nHeads c.headDim (matPacked P.n c.qDim c.dModel
      (rmsnormRows c.eps P.n c.dModel x m.packed[c.index (.attnNorm i)]!).1 m.packed[c.index (.proj i .q)]!))
    (rotate (P.cos, P.sin) 1 P.n P.n c.nKv c.headDim (matPacked P.n c.kvDim c.dModel
      (rmsnormRows c.eps P.n c.dModel x m.packed[c.index (.attnNorm i)]!).1 m.packed[c.index (.proj i .k)]!))
    (matPacked P.n c.kvDim c.dModel (rmsnormRows c.eps P.n c.dModel x m.packed[c.index (.attnNorm i)]!).1 m.packed[c.index (.proj i .v)]!)
    (by unfold matPacked; exact size_matNT _ _ _ _ _)
  exact ⟨a, by rw [b]⟩

/-- **The layers**, side by side. -/
theorem layers_side (hB : 0 < B) (ht : Tables B N ps) {P : Layout}
    (hP : At (partsOf ps) (fun j => ps[j]!.start) (fun j => ps[j]!.tokens.size) P) (m : Batch.Weights) {s : Store}
    {C : Array Batch.Cache} (h : Side c B N ps s (fun _ => 0) s C) (x : FloatArray) : ∀ i ≤ c.nLayers,
    let r := (List.range i).foldl (layerWith c m P (attend c P B (ps.map (·.table)))) (s, x)
    let r' := (List.range i).foldl (layer c m P) (C, x)
    Side c B N ps s (fun _ => i) r.1 r'.1 ∧ r.2 = r'.2 := by
  intro i
  induction i with
  | zero => intro _; exact ⟨h, rfl⟩
  | succ i ih =>
    intro hi
    have ⟨a, b⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range i).foldl _ (s, x) = r at a b ⊢
    generalize (List.range i).foldl _ (C, x) = r' at a b ⊢
    obtain ⟨s1, x1⟩ := r
    obtain ⟨C1, x2⟩ := r'
    simp only at a b ⊢
    subst b
    exact layer_side (Rel' := Side c B N ps s (fun _ => i + 1)) m P i
      (fun q k v hv => attend_side hB ht hP (by omega) a q k hv) x1

end Pass

/-! ## Copying a block -/

section Copy
variable {c : Config} {B N : Nat}

theorem copy_spec {at' : Nat → Nat → Nat} {w size : Nat} (A : Address at' w (N * B) size) {src dst n : Nat}
    (hs : src < N) (hd : dst < N) (hne : src ≠ dst) (hn : n ≤ B) {K : FloatArray} (hK : K.data.size = size) :
    let S := (List.range n).foldl (fun K r => (List.range w).foldl
      (fun K l => K.set! (at' (dst * B + r) l) K[at' (src * B + r) l]!) K) K
    S.data.size = size ∧ (∀ r < n, ∀ l < w, S[at' (dst * B + r) l]! = K[at' (src * B + r) l]!) ∧
    ∀ R < N * B, (∀ r < n, dst * B + r ≠ R) → ∀ l < w, S[at' R l]! = K[at' R l]! :=
  write_spec (R := fun r => dst * B + r) A (fun r hr => idx_lt hd (by omega)) (fun r _ r' _ e => by omega)
    (F := fun S r l => S[at' (src * B + r) l]!) hK fun S h r hr l hl =>
      h _ (idx_lt hs (by omega)) (fun r' hr' e => idx_ne (Ne.symm hne) (by omega) (by omega) e) l hl

/-- A copy is in every layer the copy of that layer. -/
theorem copy_layers (s : Store) (hk : s.keys.size = c.nLayers) (hv : s.values.size = c.nLayers) (src dst n : Nat) :
    (copy c B s src dst n).keys.size = c.nLayers ∧ (copy c B s src dst n).values.size = c.nLayers ∧
    ∀ i < c.nLayers, (copy c B s src dst n).keys[i]! = copyKeys c.kvDim B src dst n s.keys[i]! ∧
      (copy c B s src dst n).values[i]! = copyValues c.kvDim B src dst n s.values[i]! := by
  suffices go : ∀ I ≤ c.nLayers, let s' := (List.range I).foldl (fun (s : Store) i =>
        { keys := s.keys.modify i (copyKeys c.kvDim B src dst n), values := s.values.modify i (copyValues c.kvDim B src dst n) }) s
      s'.keys.size = c.nLayers ∧ s'.values.size = c.nLayers ∧
      ∀ i < c.nLayers, s'.keys[i]! = (if i < I then copyKeys c.kvDim B src dst n s.keys[i]! else s.keys[i]!) ∧
        s'.values[i]! = (if i < I then copyValues c.kvDim B src dst n s.values[i]! else s.values[i]!) by
    have ⟨a, b, d⟩ := go c.nLayers (Nat.le_refl _)
    exact ⟨a, b, fun i hi => by have := d i hi; simp only [hi, ite_true] at this; exact this⟩
  intro I
  induction I with
  | zero => intro _; exact ⟨hk, hv, fun i _ => by simp⟩
  | succ I ih =>
    intro hI
    have ⟨a, b, d⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range I).foldl _ s = s' at a b d ⊢
    refine ⟨by simpa using a, by simpa using b, fun i hi => ?_⟩
    rw [modify_get _ _ _ _ (by rw [a]; exact hi), modify_get _ _ _ _ (by rw [b]; exact hi), (d i hi).1, (d i hi).2]
    by_cases e : I = i
    · subst e; simp
    · simp only [e, ite_false, show (i < I + 1) = (i < I) from propext ⟨fun _ => by omega, fun _ => by omega⟩, and_self]

theorem copy_all {s : Store} (h : Sized c B N s) {src dst n : Nat} (hs : src < N) (hd : dst < N) (hne : src ≠ dst) (hn : n ≤ B) :
    Sized c B N (copy c B s src dst n) ∧
    (∀ r < n, ∀ i < c.nLayers, ∀ l < c.kvDim,
      (copy c B s src dst n).keys[i]![slot c.kvDim (dst * B + r) l]! = s.keys[i]![slot c.kvDim (src * B + r) l]! ∧
      (copy c B s src dst n).values[i]![(dst * B + r) * c.kvDim + l]! = s.values[i]![(src * B + r) * c.kvDim + l]!) ∧
    ∀ R < N * B, (∀ r < n, dst * B + r ≠ R) → SameRow c R s (copy c B s src dst n) := by
  have ⟨a, b, d⟩ := copy_layers (B := B) s h.keys h.values src dst n
  have ek : ∀ i < c.nLayers, _ := fun i hi => copy_spec (address_keys c.kvDim (N * B)) hs hd hne hn (h.key i hi)
  have ev : ∀ i < c.nLayers, _ := fun i hi => copy_spec (address_values c.kvDim (N * B)) hs hd hne hn (h.value i hi)
  have fk : ∀ K, copyKeys c.kvDim B src dst n K = (List.range n).foldl (fun K r => (List.range c.kvDim).foldl
      (fun K l => K.set! (slot c.kvDim (dst * B + r) l) K[slot c.kvDim (src * B + r) l]!) K) K := fun K => by
    unfold copyKeys; loops
  have fv : ∀ K, copyValues c.kvDim B src dst n K = (List.range n).foldl (fun K r => (List.range c.kvDim).foldl
      (fun K l => K.set! ((dst * B + r) * c.kvDim + l) K[(src * B + r) * c.kvDim + l]!) K) K := fun K => by
    unfold copyValues; loops
  simp only [← fk] at ek
  simp only [← fv] at ev
  refine ⟨⟨a, b, fun i hi => ?_, fun i hi => ?_⟩, fun r hr i hi l hl => ?_, fun R hR hw i hi l hl => ?_⟩
  · rw [(d i hi).1]; exact (ek i hi).1
  · rw [(d i hi).2]; exact (ev i hi).1
  · rw [(d i hi).1, (d i hi).2]; exact ⟨(ek i hi).2.1 r hr l hl, (ev i hi).2.1 r hr l hl⟩
  · rw [(d i hi).1, (d i hi).2]; exact ⟨(ek i hi).2.2 R hR hw l hl, (ev i hi).2.2 R hR hw l hl⟩
end Copy

/-! ## A lawful model -/

section Lawful
variable {c : Config} {w : Params} {B N : Nat}

/-- Block `b` of the memory has the rows that belong into block `q` of the text `t`: those that
`LMProof.Decode` has in its cache after it. -/
def Has (c : Config) (w : Params) (B N : Nat) (s : Store) (b q : Nat) (t : List Nat) : Prop :=
  b < N → ∀ r, r / B = q → r < t.length → ∀ i < c.nLayers, ∀ l < c.kvDim,
    s.keys[i]![slot c.kvDim (b * B + r % B) l]! = (cacheOf c w t).keys[i]![r * c.kvDim + l]! ∧
    s.values[i]![(b * B + r % B) * c.kvDim + l]! = (cacheOf c w t).values[i]![r * c.kvDim + l]!

/-- A row of a cache depends on the tokens up to it alone. -/
theorem cache_row (hdvd : c.nHeads % c.nKv = 0) {t : List Nat} {r i l : Nat} (hr : r < t.length) (hi : i < c.nLayers) (hl : l < c.kvDim) :
    (cacheOf c w t).keys[i]![r * c.kvDim + l]! = (cacheOf c w (t.take (r + 1))).keys[i]![r * c.kvDim + l]! ∧
    (cacheOf c w t).values[i]![r * c.kvDim + l]! = (cacheOf c w (t.take (r + 1))).values[i]![r * c.kvDim + l]! := by
  have ⟨_, _, a⟩ := whole_cache (ps := w) hdvd t (r := t.length) (Nat.le_refl _)
  have ⟨_, _, b⟩ := whole_cache (ps := w) hdvd t (r := r + 1) hr
  rw [List.take_length] at a
  have h1 := idx_lt hr hl
  have h2 := idx_lt (Nat.lt_succ_self r) hl
  exact ⟨((a i hi).1.2 _ h1).trans ((b i hi).1.2 _ h2).symm, ((a i hi).2.2 _ h1).trans ((b i hi).2.2 _ h2).symm⟩

theorem has_local (hB : 0 < B) (hdvd : c.nHeads % c.nKv = 0) (s : Store) : Ele.Prefix.Local B (Has c w B N s) := by
  intro b q t u h hu hbN r hr hrl i hi l hl
  have hq : r < (q + 1) * B := by
    have h1 := Nat.div_add_mod r B
    have := Nat.mod_lt r hB
    rw [hr] at h1; rw [Nat.succ_mul, Nat.mul_comm q]; omega
  have hle := hu.length_le
  rw [List.length_take] at hle
  have hrt : r < t.length := by omega
  have e : t.take (r + 1) = u.take (r + 1) := by
    obtain ⟨z, hz⟩ := hu
    rw [← hz, List.take_append_of_le_length (by rw [List.length_take]; omega), List.take_take, Nat.min_eq_left (by omega)]
  have ⟨a1, a2⟩ := cache_row (w := w) hdvd hrt hi hl
  have ⟨b1, b2⟩ := cache_row (w := w) hdvd hrl hi hl
  have ⟨h1, h2⟩ := h hbN r hr hrt i hi l hl
  exact ⟨h1.trans (a1.trans (by rw [e, b1])), h2.trans (a2.trans (by rw [e, b2]))⟩

/-- The caches that the pieces' tables stand for. -/
def cachesOf (c : Config) (B : Nat) (s : Store) (ps : Array (Piece Nat)) : Array Batch.Cache :=
  (Array.range ps.size).map fun j =>
    { keys := (Array.range c.nLayers).map fun i =>
        packRows c.kvDim 0 ps[j]!.start .empty (gatherKeys c.kvDim B ps[j]!.table ps[j]!.start s.keys[i]!)
      values := (Array.range c.nLayers).map fun i => gatherValues c.kvDim B ps[j]!.table ps[j]!.start s.values[i]!
      len := ps[j]!.start }

theorem range_map_get {α : Type} [Inhabited α] {n i : Nat} (f : Nat → α) (hi : i < n) : ((Array.range n).map f)[i]! = f i := by
  rw [getElem!_pos _ i (by simpa using hi)]; simp

variable {s : Store} {ps : Array (Piece Nat)}

theorem cachesOf_get {j : Nat} (hj : j < ps.size) : Finds c B ps[j]!.table (fun _ => ps[j]!.start) s (cachesOf c B s ps)[j]! ∧
    (cachesOf c B s ps)[j]!.len = ps[j]!.start := by
  unfold cachesOf
  rw [range_map_get _ hj]
  refine ⟨⟨by simp, by simp, fun i hi => ?_, fun i hi => ?_⟩, rfl⟩
  · simp only [range_map_get _ hi]
    have := packRows_panels (rows := ps[j]!.start) (x := gatherKeys c.kvDim B ps[j]!.table ps[j]!.start s.keys[i]!)
      (panels_empty c.kvDim (gatherKeys c.kvDim B ps[j]!.table ps[j]!.start s.keys[i]!)) fun r _ l _ => by rw [Nat.zero_add]
    rwa [Nat.zero_add] at this
  · simp only [range_map_get _ hi]

/-- `layout` looks only at how long the caches are. -/
theorem layoutOf_eq : layoutOf c ps = layout c (cachesOf c B s ps) (partsOf ps) := by
  have e : (partsOf ps).map (fun p => (ps.map fun p => ({ keys := #[], values := #[], len := p.start } : Batch.Cache))[p.text]!.len) =
      (partsOf ps).map fun p => (cachesOf c B s ps)[p.text]!.len := by
    refine Array.map_congr_left fun p hp => ?_
    simp only [partsOf, Array.mem_map, Array.mem_range] at hp
    obtain ⟨j, hj, rfl⟩ := hp
    simp only [(cachesOf_get hj).2]
    rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, getElem!_pos ps j hj]
  unfold layoutOf layout
  rw [e]

theorem layoutOf_at : At (partsOf ps) (fun j => ps[j]!.start) (fun j => ps[j]!.tokens.size) (layoutOf c ps) := by
  have tot : ∀ J ≤ ps.size, total (fun j => (partsOf ps)[j]!.tokens.size) J = total (fun j => ps[j]!.tokens.size) J :=
    fun J hJ => total_congr J fun j hj => by rw [get_part (by omega)]
  refine ⟨rfl, tot _ (by rw [size_partsOf]; exact Nat.le_refl _), fun j hj => ?_⟩
  rw [size_partsOf] at hj
  refine ⟨?_, ?_, by simp only [Layout.size, layoutOf, layout]; rw [get_part hj]⟩
  · simp only [layoutOf, layout, size_partsOf]
    rw [range_map_get _ hj, tot j (by omega)]
  · simp only [layoutOf, layout]
    rw [getElem!_pos _ j (by simpa [size_partsOf] using hj), Array.getElem_map, ← getElem!_pos (partsOf ps) j, get_part hj]
    simp only
    rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, getElem!_pos ps j hj]

/-- `forward` changes the lengths last, and nothing else then. -/
theorem lens_keep (parts : Array Part) (t : Nat) : ∀ (js : List Nat) (now : Array Batch.Cache),
    let z := js.foldl (fun (a : Array Batch.Cache) j => a.modify parts[j]!.text fun s => { s with len := s.len + parts[j]!.tokens.size }) now
    z[t]!.keys = now[t]!.keys ∧ z[t]!.values = now[t]!.values
  | [], _ => ⟨rfl, rfl⟩
  | j :: js, now => by
    have ⟨a, b⟩ := lens_keep parts t js (now.modify parts[j]!.text fun s => { s with len := s.len + parts[j]!.tokens.size })
    simp only [List.foldl_cons]
    refine ⟨a.trans ?_, b.trans ?_⟩
    all_goals
      by_cases e : parts[j]!.text = t
      · by_cases ht : t < now.size
        · rw [e, modify_get _ _ _ _ ht, ite_eq_left rfl]
        · rw [getElem!_neg _ t (by simpa using ht), getElem!_neg now t ht]
      · rw [modify_other _ _ e]

theorem get_piece {j : Nat} {p : Piece Nat} (h : ps[j]? = some p) : j < ps.size ∧ ps[j]! = p := by
  have ⟨a, b⟩ := Array.getElem?_eq_some_iff.1 h
  exact ⟨a, by rw [getElem!_pos ps j a, b]⟩

theorem tables_of {Has : Nat → Nat → List Nat → Prop} {texts : Nat → List Nat} (hf : Ele.Batching.Fits B N Has ps texts) :
    Tables B N ps := by
  have at' : ∀ {j : Nat}, j < ps.size → ps[j]? = some ps[j]! := fun hj => by rw [getElem?_pos ps _ hj, getElem!_pos ps _ hj]
  refine ⟨fun j hj => ⟨hf.room j _ (at' hj), fun q b h => hf.inside j _ q b (at' hj) h, fun hm q q' b h h' hq =>
    (hf.own j _ q b (at' hj) h ⟨hm, hq⟩ j _ q' (at' hj) h').2⟩, fun j hj j' hj' hne b ⟨q, h, hw⟩ q' h' => hne ?_⟩
  exact (hf.own j _ q b (at' hj) h hw j' _ q' (at' hj') h').1.symm

/-- **A pass over the shared blocks** gives each piece the logits that `LMProof.Decode` gives for its
text, and leaves that decoder's rows in its blocks. -/
theorem pass_exact (hB : 0 < B) (hdvd : c.nHeads % c.nKv = 0) (hs : Sized c B N s) {texts : Nat → List Nat}
    (hf : Ele.Batching.Fits B N (Has c w B N s) ps texts) :
    let r := pass c (Weights.of c w) B s ps
    Sized c B N r.2 ∧
    (∀ (j : Nat) (p : Piece Nat), ps[j]? = some p → p.answer = true → p.tokens.size ≠ 0 →
      r.1[j]! = logitsAfter c w (texts j ++ p.tokens.toList)) ∧
    (∀ (j : Nat) (p : Piece Nat) (q b : Nat), ps[j]? = some p → p.table[q]? = some b → Has c w B N r.2 b q (texts j ++ p.tokens.toList)) ∧
    ∀ R < N * B, (∀ j < ps.size, ¬ Wrote B ps j (R / B)) → SameRow c R s r.2 := by
  have ht := tables_of hf
  have at' : ∀ {j : Nat}, j < ps.size → ps[j]? = some ps[j]! := fun hj => by rw [getElem?_pos ps _ hj, getElem!_pos ps _ hj]
  have hstart : ∀ {j : Nat}, j < ps.size → ps[j]!.start = (texts j).length := fun hj => hf.start _ _ (at' hj)
  have hC : (cachesOf c B s ps).size = ps.size := by simp [cachesOf]
  have side0 : Side c B N ps s (fun _ => 0) s (cachesOf c B s ps) :=
    ⟨hs, hC, fun j hj => by simpa using (cachesOf_get hj).1, fun _ _ _ _ _ _ _ => ⟨rfl, rfl⟩⟩
  -- What the caches have is what the decoder has.
  have same : ∀ j < ps.size, Same c w (cachesOf c B s ps)[j]! (texts j) := fun j hj => by
    have ⟨f, l⟩ := cachesOf_get (c := c) (B := B) (s := s) hj
    have ⟨_, _, h⟩ := whole_cache (ps := w) hdvd (texts j) (r := (texts j).length) (Nat.le_refl _)
    rw [List.take_length] at h
    have rows : ∀ r < ps[j]!.start, ∀ i < c.nLayers, ∀ l < c.kvDim, _ := fun r hr i hi l hl => by
      have g := ((ht.good j hj).at_ hB (r := r) (by omega)).1
      exact hf.right j _ _ _ (at' hj) g ((ht.good j hj).inside _ _ g) r rfl (by rw [← hstart hj]; exact hr) i hi l hl
    refine ⟨l.trans (hstart hj), f.keys, f.values, fun i hi => ⟨?_, ?_⟩⟩
    · rw [← hstart hj]
      refine (f.key i hi).of fun k hk => ?_
      obtain ⟨a, b, e⟩ := split_idx hk
      rw [← e]; unfold gatherKeys; rw [gather_get _ a b]; exact (rows _ a i hi _ b).1
    · refine (f.value i hi).trans (ext' ((size_gather _ _ _ _ _ _).trans ?_) fun k hk => ?_)
      · rw [(h i hi).2.1, hstart hj]
      · rw [gatherValues, size_gather] at hk
        obtain ⟨a, b, e⟩ := split_idx hk
        rw [← e]; unfold gatherValues; rw [gather_get _ a b]; exact (rows _ a i hi _ b).2
  have ⟨f1, f2, f3, _⟩ := forward_exact (c := c) (ps := w) (caches := cachesOf c B s ps) (parts := partsOf ps) hdvd texts
    (fun j hj => by rw [size_partsOf] at hj; rw [get_part hj, hC]; exact hj)
    (fun j hj j' hj' e => by rw [size_partsOf] at hj hj'; rw [get_part hj, get_part hj'] at e; exact e)
    (fun j hj => by rw [size_partsOf] at hj; rw [get_part hj]; exact same j hj)
  have ⟨a, b⟩ := layers_side hB ht (layoutOf_at (c := c)) (Weights.of c w) side0
    (embedRows c.dModel (layoutOf c ps).ids (Weights.of c w).embed) c.nLayers (Nat.le_refl _)
  simp only [Batch.forward, ← layoutOf_eq] at f1 f2 f3
  simp only [pass]
  generalize (List.range c.nLayers).foldl (layerWith c _ _ _) _ = r at a b ⊢
  generalize (List.range c.nLayers).foldl (layer c _ _) _ = r' at a b f1 f2 f3
  obtain ⟨s1, x1⟩ := r
  obtain ⟨C1, x2⟩ := r'
  simp only at a b f1 f2 f3 ⊢
  subst b
  refine ⟨a.sized, fun j p hp ha hm => ?_, fun j p q b hp hb _ r hr hrl i hi l hl => ?_, a.other⟩
  · obtain ⟨hj, rfl⟩ := get_piece hp
    have ⟨⟨h1, h2⟩, _⟩ := f3 j (by rw [size_partsOf]; exact hj)
    have hw : (partsOf ps)[j]!.wanted = 1 := by rw [get_part hj]; simp only [Part.wanted, ha, ite_true, Bool.false_eq_true, ite_false]; omega
    rw [hw] at h1 h2
    have h2 := h2 0 Nat.zero_lt_one
    have e : (partsOf ps)[j]!.tokens = ps[j]!.tokens ∧ (partsOf ps)[j]!.text = j := by rw [get_part hj]; exact ⟨rfl, rfl⟩
    rw [e.1, e.2, show ps[j]!.tokens.size - 1 + 0 + 1 = ps[j]!.tokens.toList.length by simp; omega, List.take_length] at h2
    have hlen : 0 < (texts j ++ ps[j]!.tokens.toList).length := by simp; omega
    have hsz := (whole_logits (c := c) (ps := w) hdvd (texts j ++ ps[j]!.tokens.toList)
      (r := (texts j ++ ps[j]!.tokens.toList).length - 1) (by omega)).1
    rw [Nat.sub_add_cancel hlen, List.take_length] at hsz
    refine ext' (h1.trans (by rw [Nat.one_mul, hsz])) fun k hk => ?_
    rw [h1, Nat.one_mul] at hk
    have := h2 k hk
    rwa [Nat.zero_mul, Nat.zero_add] at this
  · obtain ⟨hj, rfl⟩ := get_piece hp
    have ⟨_, h3⟩ := f3 j (by rw [size_partsOf]; exact hj)
    have e : (partsOf ps)[j]!.tokens = ps[j]!.tokens ∧ (partsOf ps)[j]!.text = j := by rw [get_part hj]; exact ⟨rfl, rfl⟩
    rw [e.1, e.2] at h3
    have ⟨k1, k2⟩ := lens_keep (partsOf ps) j (List.range (partsOf ps).size) C1
    have ⟨h4, h5⟩ := h3.rows i hi
    rw [k1] at h4; rw [k2] at h5
    have f := a.finds j hj
    have hn : ps[j]!.start + ps[j]!.tokens.size = (texts j ++ ps[j]!.tokens.toList).length := by simp [hstart hj]
    have fk := f.key i hi
    have fv := f.value i hi
    simp only [hi, ite_true, hn] at fk fv
    have hpl : b * B + r % B = place B ps[j]!.table r := by
      unfold place; rw [hr, getElem!_def, hb]
    rw [hpl]
    refine ⟨?_, ?_⟩
    · rw [← h4.2 r hrl l hl, fk.2 r hrl l hl]; unfold gatherKeys; rw [gather_get _ hrl hl]
    · rw [← h5, fv]; unfold gatherValues; rw [gather_get _ hrl hl]

/-- **The model over shared blocks is lawful**, so all of `Ele.BatchingLaws` holds for it. -/
theorem model_lawful (hB : 0 < B) (hdvd : c.nHeads % c.nKv = 0) :
    (model c (Weights.of c w) B).Lawful B N (Sized c B N) (Has c w B N) (logitsAfter c w) where
  before := has_local hB hdvd
  empty s b q t h _ r hr hrl := by
    have := Nat.div_mul_le_self r B
    rw [hr] at this; omega
  copy_ok s src dst n hs h1 h2 hne hn := (copy_all hs h1 h2 hne hn).1
  copy_has s src dst n q t hs h1 h2 hne hn hlen h _ r hr hrl i hi l hl := by
    have e := Nat.div_add_mod r B
    rw [hr, Nat.mul_comm] at e
    have ⟨a, b⟩ := (copy_all hs h1 h2 hne hn).2.1 (r % B) (by omega) i hi l hl
    have ⟨a', b'⟩ := h h1 r hr hrl i hi l hl
    exact ⟨a.trans a', b.trans b'⟩
  copy_other s src dst n b q t hs h1 h2 hne hn hb h hbN r hr hrl i hi l hl := by
    have ⟨a, b⟩ := (copy_all hs h1 h2 hne hn).2.2 (b * B + r % B) (idx_lt hbN (Nat.mod_lt _ hB))
      (fun r' hr' => idx_ne (Ne.symm hb) (by omega) (Nat.mod_lt _ hB)) i hi l hl
    have ⟨a', b'⟩ := h hbN r hr hrl i hi l hl
    exact ⟨a.trans a', b.trans b'⟩
  pass_ok s parts texts hs hf := (pass_exact hB hdvd hs hf).1
  pass_answers s parts texts hs hf j p hp ha hm := (pass_exact hB hdvd hs hf).2.1 j p hp ha hm
  pass_has s parts texts hs hf j p q b hp hb := (pass_exact hB hdvd hs hf).2.2.1 j p q b hp hb
  pass_other s parts texts hs hf b hb q t h hbN r hr hrl i hi l hl := by
    have ⟨a, b⟩ := (pass_exact hB hdvd hs hf).2.2.2 (b * B + r % B) (idx_lt hbN (Nat.mod_lt _ hB)) (fun j hj hw => by
      rw [div_flat (Nat.mod_lt _ hB)] at hw
      obtain ⟨q', h1, h2⟩ := hw
      exact hb j _ q' (by rw [getElem?_pos parts j hj, getElem!_pos parts j hj]) h1 h2) i hi l hl
    have ⟨a', b'⟩ := h hbN r hr hrl i hi l hl
    exact ⟨a.trans a', b.trans b'⟩

end Lawful

/-! ## The engine -/

section Engine
variable {c : Config} {w : Params}

theorem size_zeros (n : Nat) : (zeros n).data.size = n := by simp [zeros]

theorem sized_empty (B N : Nat) : Sized c B N (.empty c B N) := by
  refine ⟨by simp [Store.empty], by simp [Store.empty], fun i hi => ?_, fun i hi => ?_⟩
  · simp only [Store.empty, range_map_get _ hi, size_zeros]; rfl
  · simp only [Store.empty, range_map_get _ hi, size_zeros]

/-- What a request gets alone is what `LMProof.Decode.generate` writes. -/
theorem alone_eq (a : Ask) {smp : Sampling} (hs : smp.temperature ≤ 0) (seed : Nat) :
    (a.request.alone (logitsAfter c w)).toArray = generate c w a.prompt a.limit smp seed a.stop := by
  rw [LMProof.Speculative.generate_plain hs]
  suffices go : ∀ n out, a.request.write (logitsAfter c w) n out =
      out ++ LMProof.Speculative.plain (fun t => argmax (logitsAfter c w t)) a.stop.contains n (a.prompt.toList ++ out) by
    have := go a.limit []
    simp only [List.nil_append, List.append_nil] at this
    unfold Ele.Batching.Request.alone; exact congrArg _ this
  intro n
  induction n with
  | zero => intro out; simp [Ele.Batching.Request.write, LMProof.Speculative.plain]
  | succ n ih =>
    intro out
    have e : a.request.write (logitsAfter c w) (n + 1) out =
        if a.stop.contains (argmax (logitsAfter c w (a.prompt.toList ++ out))) then
          out ++ [argmax (logitsAfter c w (a.prompt.toList ++ out))]
        else a.request.write (logitsAfter c w) n (out ++ [argmax (logitsAfter c w (a.prompt.toList ++ out))]) := rfl
    rw [e, LMProof.Speculative.plain]
    split
    · rfl
    · rw [ih]; simp

variable {cfg : Ele.Batching.Config Nat FloatArray} {asks : List Ask} {st : Ele.Batching.State Nat FloatArray Store}

/-- The states that the engine can be in after these requests, which may come at any time. -/
abbrev Reach (c : Config) (w : Params) (cfg : Ele.Batching.Config Nat FloatArray) (asks : List Ask) :=
  Ele.Batching.Reach cfg (model c (Weights.of c w) cfg.rows) (.empty c cfg.rows cfg.blocks) (asks.map Ask.request)

/-- **Every request gets what `LMProof.Decode.generate` writes for it alone**, token for token: for any lookup
rule and order, any size of block and memory, and any requests, and also if it was paused. -/
theorem engine_exact (hB : 0 < cfg.rows) (hdvd : c.nHeads % c.nKv = 0) (h : Reach c w cfg asks st)
    {s : Ele.Batching.Job Nat FloatArray} (hs : s ∈ st.done) {smp : Sampling} (ht : smp.temperature ≤ 0) (seed : Nat) :
    ∃ a, asks[s.id]? = some a ∧ s.out = generate c w a.prompt a.limit smp seed a.stop := by
  have ⟨h1, h2⟩ := h.alone hB (model_lawful hB hdvd) (sized_empty _ _) hs
  rw [List.getElem?_map, Option.map_eq_some_iff] at h1
  obtain ⟨a, h1, e⟩ := h1
  exact ⟨a, h1, by rw [← alone_eq a ht seed, e, ← h2]⟩

/-- **And every request is finished**, after at most as many steps as there are tokens to read, once each. -/
theorem engine_done (hB : 0 < cfg.rows) (hdvd : c.nHeads % c.nKv = 0) (h : Reach c w cfg asks st) :
    let st' := Ele.Batching.steps cfg (model c (Weights.of c w) cfg.rows) ((asks.map fun a => a.prompt.size + a.limit - 1).sum + 1) st
    st'.running = [] ∧ st'.waiting = [] ∧ (st'.done.map (·.id)).Perm (List.range asks.length) := by
  have := h.all_done hB (model_lawful (w := w) hB hdvd) (sized_empty _ _)
  rw [List.map_map] at this
  refine ⟨this.1, this.2.1, ?_⟩
  have p := this.2.2.map (·.1)
  rw [List.map_map] at p
  refine p.trans ?_
  have e : (Ele.Batching.numbered (asks.map Ask.request)).map (·.1) = List.range asks.length := by
    unfold Ele.Batching.numbered
    rw [List.map_map]
    have := List.zipIdx_map_snd 0 (asks.map Ask.request)
    rw [List.length_map, ← List.range_eq_range'] at this
    exact this
  rw [e]

end Engine

end LMProofKv.Paged
