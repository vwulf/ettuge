import Ele.Prefix

/-!
# Blocks: who uses which block of a shared memory

A memory is cut into `N` blocks of the same size, numbered from 0. A user holds a *table*:
the numbers of its blocks, in its own order, so they may lie anywhere. Two tables may name
the same block. This file does the counting, and `Ele.Prefix` remembers which texts the
blocks have. The memory itself is somewhere else.

A block is always one of three things:

* **used**: its count, `refs`, is how often it stands in the tables;
* **kept**: nobody uses it, but the index knows what is in it, so it may be used again;
* **free**.

`take` gives a free block, and if there is none it gives up the kept block that was used
longest ago. `release` never frees a block that somebody else still uses.

`Owns N U P` says that all this is so when `U` is every table, one after the other. Each
operation keeps it (`Owns.take`, `Owns.share`, `Owns.release`, …). `Owns.take` also says that
the block given stood in no table.
-/

namespace Ele

/-- What was done so far. It decides nothing. -/
structure Blocks.Stats where
  /-- Kept blocks given up to make room. -/
  dropped : Nat := 0
  /-- Blocks copied because somebody else has them too. -/
  copied : Nat := 0
  deriving Repr, Inhabited

structure Blocks (τ : Type) where
  /-- By block: how often it is in use. -/
  refs : Array Nat
  free : List Nat
  index : Prefix τ := {}
  stats : Blocks.Stats := {}

namespace Blocks
variable {τ : Type}

/-- `N` free blocks. -/
def start (N : Nat) : Blocks τ := { refs := Array.replicate N 0, free := List.range N }

/-- How many blocks nobody uses, whether kept or free. -/
def idle (P : Blocks τ) : Nat := P.refs.count 0

/-- One more use of a block. -/
def share (P : Blocks τ) (b : Nat) : Blocks τ := { P with refs := P.refs.modify b (· + 1) }
def shares (P : Blocks τ) (bs : List Nat) : Blocks τ := bs.foldl share P

/-- One use less. After the last one it is free, unless the index knows it. -/
def release (P : Blocks τ) (b : Nat) : Blocks τ :=
  let refs := P.refs.modify b (· - 1)
  { P with refs, free := if refs[b]! = 0 ∧ P.index.knows b = false then b :: P.free else P.free }
def releases (P : Blocks τ) (bs : List Nat) : Blocks τ := bs.foldl release P

/-- A block for a new use. -/
def take (P : Blocks τ) : Option (Nat × Blocks τ) :=
  match P.free with
  | b :: free => some (b, { P with refs := P.refs.modify b (· + 1), free })
  | [] => match P.index.oldest fun b => P.refs[b]! == 0 with
    | some b => some (b, { P with
        refs := P.refs.modify b (· + 1), index := P.index.forget b
        stats := { P.stats with dropped := P.stats.dropped + 1 } })
    | none => none

/-! ## The counts are right -/

/-- `U` has every use there is: all the tables, one after the other. -/
structure Owns (N : Nat) (U : List Nat) (P : Blocks τ) : Prop where
  size : P.refs.size = N
  count : ∀ b < N, P.refs[b]! = U.count b
  used : ∀ b ∈ U, b < N
  known : ∀ b, P.index.knows b = true → b < N
  /-- **A free block is in no table**, and nobody will look for it. -/
  free : ∀ b ∈ P.free, b < N ∧ b ∉ U ∧ P.index.knows b = false
  once : P.free.Nodup
  /-- No block is lost. -/
  all : ∀ b < N, b ∉ U → P.index.knows b = true ∨ b ∈ P.free

variable {N : Nat} {U V : List Nat} {P : Blocks τ}

theorem owns_start (N : Nat) : Owns N [] (start N : Blocks τ) where
  size := by simp [start]
  count b hb := by simp [start, hb]
  used := by simp
  known b h := by simp [start, Prefix.knows] at h
  free b h := by simpa [start, Prefix.knows] using h
  once := List.nodup_range
  all b hb _ := .inr (by simpa [start] using hb)

/-- Only how often each block is there matters. -/
theorem Owns.congr (h : Owns N U P) (e : ∀ b, U.count b = V.count b) : Owns N V P := by
  have m : ∀ b, b ∈ V ↔ b ∈ U := fun b => by rw [← List.count_pos_iff, ← List.count_pos_iff, e]
  exact ⟨h.size, fun b hb => (h.count b hb).trans (e b), fun b hb => h.used b ((m b).1 hb), h.known,
    fun b hb => by have := h.free b hb; rwa [m], h.once, fun b hb hn => h.all b hb (by rwa [← m])⟩

theorem get_modify (a : Array Nat) (f : Nat → Nat) {i j : Nat} (hj : j < a.size) :
    (a.modify i f)[j]! = if i = j then f a[j]! else a[j]! := by
  rw [getElem!_pos _ j (by simpa using hj), Array.getElem_modify, getElem!_pos a j hj]

/-- A block that is used or known may be used once more. -/
theorem Owns.share (h : Owns N U P) {b : Nat} (hb : b ∈ U ∨ P.index.knows b = true) : Owns N (b :: U) (P.share b) where
  size := by simpa [Blocks.share] using h.size
  count b' hb' := by
    simp only [Blocks.share]
    rw [get_modify _ _ (by rw [h.size]; exact hb'), h.count b' hb', List.count_cons]
    by_cases e : b = b' <;> simp [e]
  used b' hb' := by
    rcases List.mem_cons.1 hb' with rfl | hb'
    · exact hb.elim (h.used _) (h.known _)
    · exact h.used _ hb'
  known := h.known
  free b' hb' := by
    have ⟨a, c, d⟩ := h.free b' hb'
    refine ⟨a, fun hm => ?_, d⟩
    rcases List.mem_cons.1 hm with rfl | hm
    · rcases hb with hb | hb
      · exact c hb
      · rw [d] at hb; cases hb
    · exact c hm
  once := h.once
  all b' hb' hn := h.all b' hb' fun hm => hn (List.mem_cons_of_mem _ hm)

theorem Owns.shares : ∀ {bs : List Nat} {U : List Nat} {P : Blocks τ}, Owns N U P →
    (∀ b ∈ bs, b ∈ U ∨ P.index.knows b = true) → Owns N (bs ++ U) (P.shares bs)
  | [], _, _, h, _ => h
  | b :: bs, U, P, h, hb => by
    have := Owns.shares (bs := bs) (h.share (hb b (by simp))) fun b' hb' =>
      (hb b' (by simp [hb'])).imp (List.mem_cons_of_mem _) id
    exact this.congr fun b' => by simp only [List.count_append, List.count_cons]; omega

/-- **Giving a block back**: it stays used if anybody else has it. -/
theorem Owns.release {b : Nat} (h : Owns N (b :: U) P) : Owns N U (P.release b) := by
  have hbN := h.used b (by simp)
  have hc : ∀ b' < N, (P.refs.modify b (· - 1))[b']! = U.count b' := fun b' hb' => by
    rw [get_modify _ _ (by rw [h.size]; exact hb'), h.count b' hb', List.count_cons]
    by_cases e : b = b' <;> simp [e]
  have hz : (P.refs.modify b (· - 1))[b]! = 0 ↔ b ∉ U := by rw [hc b hbN, List.count_eq_zero]
  refine ⟨by simpa [Blocks.release] using h.size, hc, fun b' hb' => h.used b' (by simp [hb']), h.known, fun b' hb' => ?_, ?_,
    fun b' hb' hn => ?_⟩
  · simp only [Blocks.release] at hb' ⊢
    split at hb'
    · next hf =>
      rcases List.mem_cons.1 hb' with rfl | hb'
      · exact ⟨hbN, hz.1 hf.1, hf.2⟩
      · have ⟨a, c, d⟩ := h.free b' hb'
        exact ⟨a, fun hm => c (by simp [hm]), d⟩
    · have ⟨a, c, d⟩ := h.free b' hb'
      exact ⟨a, fun hm => c (by simp [hm]), d⟩
  · simp only [Blocks.release]
    split
    · exact List.nodup_cons.2 ⟨fun hm => (h.free b hm).2.1 (by simp), h.once⟩
    · exact h.once
  · simp only [Blocks.release]
    by_cases e : b' = b
    · subst e
      cases hk : P.index.knows b'
      · exact .inr (by rw [ite_eq_left ⟨hz.2 hn, rfl⟩]; simp)
      · exact .inl rfl
    · rcases h.all b' hb' (by simp [e, hn]) with hk | hf
      · exact .inl hk
      · refine .inr ?_
        split
        · simp [hf]
        · exact hf

theorem Owns.releases : ∀ {bs : List Nat} {P : Blocks τ}, Owns N (bs ++ U) P → Owns N U (P.releases bs)
  | [], _, h => h
  | _ :: bs, _, h => Owns.releases (bs := bs) (Owns.release h)

theorem release_index (P : Blocks τ) (b : Nat) : (P.release b).index = P.index := rfl
theorem releases_index : ∀ (bs : List Nat) (P : Blocks τ), (P.releases bs).index = P.index
  | [], _ => rfl
  | _ :: bs, P => releases_index bs (P.release _)
theorem shares_index : ∀ (bs : List Nat) (P : Blocks τ), (P.shares bs).index = P.index
  | [], _ => rfl
  | _ :: bs, P => shares_index bs (P.share _)

/-- The index may change, as long as what it knows is used or was known, and it forgets only
what is used. -/
theorem Owns.reindex (h : Owns N U P) {x : Prefix τ} {s : Stats} (h1 : ∀ b, x.knows b = true → P.index.knows b = true ∨ b ∈ U)
    (h2 : ∀ b, P.index.knows b = true → x.knows b = true ∨ b ∈ U) :
    Owns N U { P with index := x, stats := s } where
  size := h.size
  count := h.count
  used := h.used
  known b hb := (h1 b hb).elim (h.known b) (h.used b)
  free b hb := by
    have ⟨a, c, d⟩ := h.free b hb
    refine ⟨a, c, ?_⟩
    cases hk : x.knows b
    · rfl
    · rcases h1 b hk with h' | h'
      · rw [d] at h'; cases h'
      · exact absurd h' c
  once := h.once
  all b hb hn := (h.all b hb hn).imp (fun hk => (h2 b hk).resolve_right hn) id

/-- **A block that is given out was in no table**, and the index no longer knows it. -/
theorem Owns.take (h : Owns N U P) {b : Nat} {P' : Blocks τ} (e : P.take = some (b, P')) :
    b < N ∧ b ∉ U ∧ P'.index.knows b = false ∧ Owns N (b :: U) P' ∧
    (P'.index = P.index ∨ P'.index = P.index.forget b) := by
  unfold Blocks.take at e
  have cnt : ∀ b' < N, (P.refs.modify b (· + 1))[b']! = (b :: U).count b' := fun b' hb' => by
    rw [get_modify _ _ (by rw [h.size]; exact hb'), h.count b' hb', List.count_cons]
    by_cases e : b = b' <;> simp [e]
  split at e
  · next b₀ free hf =>
    cases e
    have ⟨a, c, d⟩ := h.free b (by simp [hf])
    have nd := h.once
    rw [hf, List.nodup_cons] at nd
    refine ⟨a, c, d, ⟨by simpa using h.size, cnt, ?_, h.known, fun b' hb' => ?_, nd.2, fun b' hb' hn => ?_⟩, .inl rfl⟩
    · intro b' hb'
      rcases List.mem_cons.1 hb' with rfl | hb'
      · exact a
      · exact h.used _ hb'
    · have ⟨a', c', d'⟩ := h.free b' (by rw [hf]; exact List.mem_cons_of_mem _ hb')
      refine ⟨a', fun hm => ?_, d'⟩
      rcases List.mem_cons.1 hm with rfl | hm
      · exact nd.1 hb'
      · exact c' hm
    · simp only [List.mem_cons, not_or] at hn
      refine (h.all b' hb' hn.2).imp id fun hm => ?_
      rw [hf] at hm
      exact (List.mem_cons.1 hm).resolve_left hn.1
  · next hf =>
    split at e
    · next b₀ ho =>
      cases e
      have ⟨hk, hi⟩ := (P.index.oldest_spec _).1 b ho
      have a := h.known b hk
      have c : b ∉ U := by
        rw [← List.count_eq_zero, ← h.count b a]; simpa using hi
      have kn := P.index.forget_knows b
      refine ⟨a, c, by simp [kn], ⟨by simpa using h.size, cnt, ?_, fun b' hb' => h.known b' ?_, fun b' hb' => ?_, h.once,
        fun b' hb' hn => ?_⟩, .inr rfl⟩
      · intro b' hb'
        rcases List.mem_cons.1 hb' with rfl | hb'
        · exact a
        · exact h.used _ hb'
      · simp only [kn, Bool.and_eq_true] at hb'; exact hb'.1
      · simp only [hf] at hb'; cases hb'
      · simp only [List.mem_cons, not_or] at hn
        rcases h.all b' hb' hn.2 with hk' | hm
        · exact .inl (by simp [kn, hk', Ne.symm hn.1])
        · rw [hf] at hm; cases hm
    · cases e

/-! ## There is a block when there should be -/

theorem length_le_of_subset : ∀ {l m : List Nat}, l.Nodup → (∀ b ∈ l, b ∈ m) → l.length ≤ m.length
  | [], _, _, _ => Nat.zero_le _
  | a :: l, m, h, hs => by
    have ⟨h1, h2⟩ := List.nodup_cons.1 h
    have ha := hs a (by simp)
    have := length_le_of_subset (l := l) (m := m.erase a) h2 fun b hb =>
      (List.mem_erase_of_ne fun e => h1 (by rwa [e] at hb)).2 (hs b (by simp [hb]))
    rw [List.length_erase_of_mem ha] at this
    have := List.length_pos_of_mem ha
    simp only [List.length_cons]; omega

/-- If there is nothing to take, every block is in use. -/
theorem Owns.full (h : Owns N U P) (e : P.take = none) : ∀ b < N, b ∈ U := by
  unfold Blocks.take at e
  intro b hb
  apply Classical.byContradiction
  intro hn
  split at e
  · cases e
  · next hf =>
    split at e
    · cases e
    · next ho =>
      rcases h.all b hb hn with hk | hm
      · have := (P.index.oldest_spec _).2 ho b hk
        rw [h.count b hb, List.count_eq_zero.2 hn] at this
        simp at this
      · rw [hf] at hm; cases hm

/-- So with fewer than `N` uses there is one. -/
theorem Owns.takes (h : Owns N U P) (hU : U.length < N) : ∃ b P', P.take = some (b, P') := by
  cases e : P.take with
  | some r => exact ⟨r.1, r.2, rfl⟩
  | none =>
    have := length_le_of_subset (List.nodup_range (n := N)) fun b hb => h.full e b (by simpa using hb)
    simp at this; omega

/-- With `N` uses and nothing to take, each block is used once. -/
theorem Owns.full_once (h : Owns N U P) (e : P.take = none) (hU : U.length ≤ N) {b : Nat} (hb : b ∈ U) :
    P.refs[b]! = 1 := by
  rw [h.count b (h.used b hb)]
  have h1 := List.count_pos_iff.2 hb
  apply Classical.byContradiction
  intro hne
  have hin : b ∈ U.erase b := by rw [← List.count_pos_iff, List.count_erase_self]; omega
  have := length_le_of_subset (l := List.range N) (m := U.erase b) List.nodup_range fun b' hb' => by
    by_cases e' : b' = b
    · subst e'; exact hin
    · exact (List.mem_erase_of_ne e').2 (h.full e b' (by simpa using hb'))
  rw [List.length_erase_of_mem hb] at this
  have := List.length_pos_of_mem hb
  simp at *; omega

/-- All but the used blocks are idle. -/
theorem Owns.idle_le (h : Owns N U P) : N ≤ P.idle + U.length := by
  have hr : P.refs.toList = (List.range N).map fun b => U.count b := by
    apply List.ext_getElem (by simp [h.size])
    intro i h1 h2
    have hi : i < N := by simpa using h2
    have := h.count i hi
    rw [getElem!_pos _ i (by rw [h.size]; exact hi)] at this
    simpa using this
  have : P.idle = ((List.range N).filter fun b => U.count b == 0).length := by
    rw [idle, ← Array.count_toList, hr, List.count, List.countP_map, List.countP_eq_length_filter]; rfl
  rw [this]
  have h1 := length_le_of_subset (l := (List.range N).filter fun b => !(U.count b == 0)) (m := U)
    (List.nodup_range.filter _) fun b hb => by
      have := (List.mem_filter.1 hb).2
      rw [← List.count_pos_iff]; simp only [Bool.not_eq_true', beq_eq_false_iff_ne] at this; omega
  have h2 := List.length_eq_countP_add_countP (fun b => U.count b == 0) (l := List.range N)
  simp only [List.countP_eq_length_filter, List.length_range, Bool.not_eq_true, Bool.decide_eq_false] at h2
  omega

end Blocks
end Ele
