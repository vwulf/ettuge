/-!
# Nearest: the best `k` of many, exactly

Every search ends the same way: each candidate has a score, and the `k` best are
wanted, best first. `search k n score` looks at all `n` candidates once and keeps a
short list. Nothing is skipped and nothing is approximate.

Scores are integers. Floats have no total order (`NaN`), and their sums depend on the
order of adding, so "the best" would need an excuse. A searcher that computes in floats
rounds its score to an integer once, at the end (`Ele.Keywords`), or its vectors once,
at the start (`Ele.Vectors`). Equal scores go to the lower number, so there is exactly
one right answer, and `search_best` and `best_unique` say that `search` returns it.

`fuse` joins the answers of several searches by rank.
-/

namespace Ele
namespace Nearest

/-- A candidate, by its number, and its score. -/
structure Hit where
  id : Nat
  score : Int
  deriving Repr, BEq, DecidableEq, Inhabited

/-- `a` is the better one: a higher score, or the same score and a lower number. -/
def Hit.Before (a b : Hit) : Prop := b.score < a.score ∨ (a.score = b.score ∧ a.id < b.id)

instance (a b : Hit) : Decidable (a.Before b) := inferInstanceAs (Decidable (_ ∨ _))

/-- Put `h` in its place in a list of the best so far, best first, and keep `k`. -/
def insertTop : Nat → Hit → List Hit → List Hit
  | 0, _, _ => []
  | _ + 1, h, [] => [h]
  | k + 1, h, x :: xs => if h.Before x then h :: (x :: xs).take k else x :: insertTop k h xs

/-- Candidates `i`, `i + 1`, … (`left` of them), added to the best so far. -/
def scan (k : Nat) (score : Nat → Int) : (left i : Nat) → List Hit → List Hit
  | 0, _, acc => acc
  | left + 1, i, acc => scan k score left (i + 1) (insertTop k ⟨i, score i⟩ acc)

/-- The `k` best of the candidates `0 … n - 1`, best first. -/
def search (k n : Nat) (score : Nat → Int) : List Hit := scan k score n 0 []

#guard (search 2 5 fun i => #[3, 9, 1, 9, 4][i]!).map (·.id) == [1, 3]
#guard (search 9 3 fun _ => 0).map (·.id) == [0, 1, 2]
#guard search 0 3 (fun _ => 0) == []

/-- Two answers about different candidates, made one: the `k` best of both. -/
def merge (k : Nat) (a b : List Hit) : List Hit := b.foldl (fun acc h => insertTop k h acc) a

#guard merge 2 [⟨0, 5⟩, ⟨1, 3⟩] [⟨7, 9⟩, ⟨5, 3⟩] == [⟨7, 9⟩, ⟨0, 5⟩]
#guard merge 2 (scan 2 (#[3, 9, 1, 9, 4][·]!) 2 0 []) (scan 2 (#[3, 9, 1, 9, 4][·]!) 3 2 []) ==
  search 2 5 (#[3, 9, 1, 9, 4][·]!)

/-! ## What "the best `k`" means -/

/-- `out` is the right answer to "the `k` best of `0 … n - 1`". -/
structure Best (k n : Nat) (score : Nat → Int) (out : List Hit) : Prop where
  /-- `k` of them, or all if there are fewer. -/
  length : out.length = min k n
  /-- Each is a candidate, with its own score. -/
  real : ∀ h ∈ out, h.id < n ∧ h.score = score h.id
  /-- Best first. Nothing comes before itself, so none is there twice. -/
  sorted : out.Pairwise Hit.Before
  /-- **Nothing better was left out**: a candidate that is not there comes after
  every one that is. -/
  complete : ∀ i < n, (∀ h ∈ out, h.id ≠ i) → ∀ h ∈ out, h.Before ⟨i, score i⟩

/-! ## Proofs -/

theorem Before.trans {a b c : Hit} (h : a.Before b) (h' : b.Before c) : a.Before c := by
  unfold Hit.Before at *; omega

theorem Before.irrefl (a : Hit) : ¬ a.Before a := by unfold Hit.Before; omega

theorem Before.asymm {a b : Hit} (h : a.Before b) : ¬ b.Before a := by
  unfold Hit.Before at *; omega

theorem before_of_not {a b : Hit} (h : ¬ a.Before b) (hne : a.id ≠ b.id) : b.Before a := by
  unfold Hit.Before at *; omega

/-- `insertTop` with nothing thrown away. -/
def insertAll (h : Hit) : List Hit → List Hit
  | [] => [h]
  | x :: xs => if h.Before x then h :: x :: xs else x :: insertAll h xs

theorem insertTop_take (h : Hit) : ∀ (k : Nat) (l : List Hit),
    insertTop k h (l.take k) = (insertAll h l).take k
  | 0, _ => by simp [insertTop]
  | k + 1, [] => by simp [insertTop, insertAll]
  | k + 1, x :: xs => by
    simp only [List.take_succ_cons, insertTop, insertAll]
    split
    · cases k <;> simp [List.take_take]
    · simp [insertTop_take h k xs]

theorem mem_insertAll {h a : Hit} : ∀ {l : List Hit}, a ∈ insertAll h l ↔ a = h ∨ a ∈ l
  | [] => by simp [insertAll]
  | x :: xs => by
    unfold insertAll
    split
    · simp
    · simp only [List.mem_cons, mem_insertAll (l := xs)]
      constructor <;> (rintro (h | h | h) <;> simp [h])

theorem length_insertAll (h : Hit) : ∀ l : List Hit, (insertAll h l).length = l.length + 1
  | [] => rfl
  | x :: xs => by
    unfold insertAll
    split
    · rfl
    · simp [length_insertAll h xs]

theorem sorted_insertAll {h : Hit} : ∀ {l : List Hit}, l.Pairwise Hit.Before →
    (∀ x ∈ l, x.id ≠ h.id) → (insertAll h l).Pairwise Hit.Before
  | [], _, _ => by simp [insertAll]
  | x :: xs, hs, hne => by
    rw [List.pairwise_cons] at hs
    unfold insertAll
    split
    · next hb =>
      refine List.pairwise_cons.2 ⟨fun a ha => ?_, List.pairwise_cons.2 hs⟩
      rcases List.mem_cons.1 ha with rfl | ha
      · exact hb
      · exact Before.trans hb (hs.1 a ha)
    · next hb =>
      have hx := before_of_not hb (hne x List.mem_cons_self).symm
      refine List.pairwise_cons.2 ⟨fun a ha => ?_, sorted_insertAll hs.2 fun y hy => hne y (List.mem_cons_of_mem _ hy)⟩
      rcases mem_insertAll.1 ha with rfl | ha
      · exact hx
      · exact hs.1 a ha

/-- The candidates from `lo` to below `i`, all of them, best first. -/
structure Ranked (lo i : Nat) (score : Nat → Int) (l : List Hit) : Prop where
  length : lo + l.length = i
  mem : ∀ h, h ∈ l ↔ lo ≤ h.id ∧ h.id < i ∧ h.score = score h.id
  sorted : l.Pairwise Hit.Before

theorem Ranked.next {lo i : Nat} {score : Nat → Int} {l : List Hit} (h : Ranked lo i score l) :
    Ranked lo (i + 1) score (insertAll ⟨i, score i⟩ l) where
  length := by have := h.length; rw [length_insertAll]; omega
  mem := by
    rintro ⟨j, s⟩
    rw [mem_insertAll, h.mem]
    simp only [Hit.mk.injEq]
    constructor
    · have := h.length
      rintro (⟨rfl, rfl⟩ | ⟨h0, h1, h2⟩)
      · exact ⟨by omega, Nat.lt_succ_self _, rfl⟩
      · exact ⟨h0, by omega, h2⟩
    · rintro ⟨h0, h1, h2⟩
      by_cases hj : j = i
      · subst hj; exact .inl ⟨rfl, h2⟩
      · exact .inr ⟨h0, by omega, h2⟩
  sorted := sorted_insertAll h.sorted fun x hx => by have := ((h.mem x).1 hx).2.1; simp; omega

theorem scan_ranked (k : Nat) (score : Nat → Int) {lo : Nat} : ∀ (left i : Nat) (l : List Hit), Ranked lo i score l →
    ∃ l', Ranked lo (i + left) score l' ∧ scan k score left i (l.take k) = l'.take k
  | 0, _, l, h => ⟨l, h, rfl⟩
  | left + 1, i, l, h => by
    obtain ⟨l', h', e⟩ := scan_ranked k score left (i + 1) _ h.next
    refine ⟨l', by rw [show i + (left + 1) = i + 1 + left by omega]; exact h', ?_⟩
    rw [scan, insertTop_take, e]

/-- **`search` returns the best `k`.** -/
theorem search_best (k n : Nat) (score : Nat → Int) : Best k n score (search k n score) := by
  obtain ⟨l, h, e⟩ := scan_ranked k score (lo := 0) n 0 [] ⟨rfl, by simp, .nil⟩
  rw [List.take_nil] at e
  rw [Nat.zero_add] at h
  unfold search
  rw [e]
  have hsplit := h.sorted
  rw [← List.take_append_drop k l, List.pairwise_append] at hsplit
  have hlen := h.length
  refine ⟨by rw [List.length_take]; omega, fun x hx => ((h.mem x).1 (List.mem_of_mem_take hx)).2, hsplit.1, fun i hi hout x hx => ?_⟩
  have hmem := (h.mem ⟨i, score i⟩).2 ⟨Nat.zero_le _, hi, rfl⟩
  rw [← List.take_append_drop k l, List.mem_append] at hmem
  rcases hmem with hmem | hmem
  · exact absurd rfl (hout _ hmem)
  · exact hsplit.2.2 x hx _ hmem

/-- **No candidate that was left out scores higher** than one that was returned. -/
theorem search_complete (k n : Nat) (score : Nat → Int) {i : Nat} (hi : i < n)
    (hout : ∀ h ∈ search k n score, h.id ≠ i) : ∀ h ∈ search k n score, score i ≤ h.score := by
  intro h hh
  have := (search_best k n score).complete i hi hout h hh
  unfold Hit.Before at this
  simp only at this
  omega

/-- Two lists in the same order with the same members are the same list. -/
theorem sorted_ext : ∀ {a b : List Hit}, a.Pairwise Hit.Before → b.Pairwise Hit.Before →
    (∀ x, x ∈ a ↔ x ∈ b) → a = b
  | [], [], _, _, _ => rfl
  | [], y :: _, _, _, h => absurd ((h y).2 List.mem_cons_self) (by simp)
  | x :: _, [], _, _, h => absurd ((h x).1 List.mem_cons_self) (by simp)
  | x :: xs, y :: ys, ha, hb, h => by
    rw [List.pairwise_cons] at ha hb
    have hxy : x = y := by
      rcases List.mem_cons.1 ((h x).1 List.mem_cons_self) with e | hx
      · exact e
      rcases List.mem_cons.1 ((h y).2 List.mem_cons_self) with e | hy
      · exact e.symm
      exact absurd (ha.1 y hy) (Before.asymm (hb.1 x hx))
    subst hxy
    congr 1
    refine sorted_ext ha.2 hb.2 fun z => ⟨fun hz => ?_, fun hz => ?_⟩
    · rcases List.mem_cons.1 ((h z).1 (List.mem_cons_of_mem _ hz)) with rfl | h'
      · exact absurd (ha.1 _ hz) (Before.irrefl _)
      · exact h'
    · rcases List.mem_cons.1 ((h z).2 (List.mem_cons_of_mem _ hz)) with rfl | h'
      · exact absurd (hb.1 _ hz) (Before.irrefl _)
      · exact h'

/-- What an answer leaves out of another answer of the same length, the other
leaves out of it, and then each would have to come before the other. -/
theorem Best.subset {k n : Nat} {score : Nat → Int} {a b : List Hit} (ha : Best k n score a)
    (hb : Best k n score b) : ∀ x ∈ a, x ∈ b := by
  intro x hx
  apply Classical.byContradiction
  intro hxb
  have hit (h : Hit) (l : List Hit) (hl : Best k n score l) (hr : h.score = score h.id) :
      h ∉ l → ∀ y ∈ l, y.id ≠ h.id := by
    intro hn y hy e
    have hs := (hl.real y hy).2
    have : y = h := by cases y; cases h; simp_all
    subst this
    exact hn hy
  have hxr := ha.real x hx
  -- every member of `b` is in `a`, or it would come after `x` and before it
  have hsub : ∀ y ∈ b, y ∈ a := fun y hy => Classical.byContradiction fun hya => by
    have hyr := hb.real y hy
    have h1 := ha.complete y.id hyr.1 (hit y a ha hyr.2 hya) x hx
    have h2 := hb.complete x.id hxr.1 (hit x b hb hxr.2 hxb) y hy
    rw [← hyr.2] at h1
    rw [← hxr.2] at h2
    exact Before.asymm h1 h2
  have nodup (l : List Hit) (hl : l.Pairwise Hit.Before) : l.Nodup :=
    hl.imp (S := (· ≠ ·)) fun {p q} h e => Before.irrefl q (by rw [e] at h; exact h)
  -- so `x :: b` fits into `a`, which is only as long as `b`
  have hle := List.Nodup.length_le_of_subset (List.nodup_cons.2 ⟨hxb, nodup b hb.sorted⟩)
    (fun y hy => (List.mem_cons.1 hy).elim (fun e => by rw [e]; exact hx) (hsub y))
  simp [ha.length, hb.length] at hle
  omega

/-- **There is only one right answer**, so any other exact search, however it skips
and sorts, must return the same list. -/
theorem best_unique {k n : Nat} {score : Nat → Int} {a b : List Hit} (ha : Best k n score a)
    (hb : Best k n score b) : a = b :=
  sorted_ext ha.sorted hb.sorted fun x => ⟨ha.subset hb x, hb.subset ha x⟩

/-! ## A search in parts -/

theorem merge_take (k : Nat) : ∀ b l : List Hit,
    merge k (l.take k) b = (b.foldl (fun acc h => insertAll h acc) l).take k
  | [], _ => rfl
  | h :: b, l => by
    have := merge_take k b (insertAll h l)
    simp only [merge, List.foldl_cons, insertTop_take] at this ⊢
    exact this

theorem mem_foldl_insertAll {a : Hit} : ∀ {b l : List Hit},
    a ∈ b.foldl (fun acc h => insertAll h acc) l ↔ a ∈ b ∨ a ∈ l
  | [], _ => by simp
  | h :: b, l => by
    rw [List.foldl_cons, mem_foldl_insertAll, mem_insertAll, List.mem_cons, or_assoc, or_left_comm]

theorem length_foldl_insertAll : ∀ b l : List Hit,
    (b.foldl (fun acc h => insertAll h acc) l).length = b.length + l.length
  | [], _ => by simp
  | h :: b, l => by rw [List.foldl_cons, length_foldl_insertAll, length_insertAll, List.length_cons]; omega

theorem sorted_foldl_insertAll : ∀ {b l : List Hit}, l.Pairwise Hit.Before → (b.map (·.id)).Nodup →
    (∀ x ∈ l, ∀ y ∈ b, x.id ≠ y.id) → (b.foldl (fun acc h => insertAll h acc) l).Pairwise Hit.Before
  | [], _, hl, _, _ => hl
  | h :: b, l, hl, hb, hne => by
    rw [List.map_cons, List.nodup_cons] at hb
    refine sorted_foldl_insertAll (l := insertAll h l)
      (sorted_insertAll hl fun x hx => hne x hx h List.mem_cons_self) hb.2 ?_
    intro x hx y hy
    rcases mem_insertAll.1 hx with rfl | hx
    · exact fun e => hb.1 (e ▸ List.mem_map_of_mem hy)
    · exact hne x hx y (List.mem_cons_of_mem _ hy)

theorem nodup_of_sorted {l : List Hit} (hl : l.Pairwise Hit.Before) : l.Nodup :=
  hl.imp (S := (· ≠ ·)) fun {p q} h e => Before.irrefl q (by rw [e] at h; exact h)

/-- **Searching in two parts and merging is searching once.** The second part's own best
`k` are enough: whatever it left out has `k` better ones before it. -/
theorem merge_scan (k m n : Nat) (score : Nat → Int) :
    merge k (search k m score) (scan k score n m []) = search k (m + n) score := by
  obtain ⟨l, hl, e⟩ := scan_ranked k score (lo := 0) m 0 [] ⟨rfl, by simp, .nil⟩
  obtain ⟨r, hr, e'⟩ := scan_ranked k score (lo := m) n m [] ⟨rfl, by simp; omega, .nil⟩
  rw [List.take_nil] at e e'
  rw [Nat.zero_add] at hl
  have hll := hl.length
  have hrl := hr.length
  refine best_unique ?_ (search_best k (m + n) score)
  rw [search, e, e', merge_take]
  have hrs := hr.sorted
  rw [← List.take_append_drop k r, List.pairwise_append] at hrs
  have memr (h : Hit) (hh : h ∈ r.take k) := (hr.mem h).1 (List.mem_of_mem_take hh)
  have sorted : ((r.take k).foldl (fun acc h => insertAll h acc) l).Pairwise Hit.Before := by
    refine sorted_foldl_insertAll hl.sorted ?_ fun x hx y hy => ?_
    · refine List.pairwise_map.2 (List.Pairwise.imp_of_mem ?_ (nodup_of_sorted hrs.1))
      intro a b ha hb hab he
      have h1 := (memr a ha).2.2
      have h2 := (memr b hb).2.2
      cases a; cases b; simp_all
    · have h1 := ((hl.mem x).1 hx).2.1
      have h2 := (memr y hy).1
      omega
  have hlen := length_foldl_insertAll (r.take k) l
  have hmem (a : Hit) := mem_foldl_insertAll (a := a) (b := r.take k) (l := l)
  generalize (r.take k).foldl (fun acc h => insertAll h acc) l = all at *
  have hs := sorted
  rw [← List.take_append_drop k all, List.pairwise_append] at hs
  refine ⟨by simp only [List.length_take] at hlen ⊢; omega, fun x hx => ?_, hs.1, fun i hi hout x hx => ?_⟩
  · rcases (hmem x).1 (List.mem_of_mem_take hx) with h | h
    · have := memr x h; exact ⟨by omega, this.2.2⟩
    · have := (hl.mem x).1 h; exact ⟨by omega, this.2.2⟩
  · -- a hit that is in `all` but was not kept comes after what was kept
    have late (y : Hit) (hy : y ∈ all) (hn : y ∉ all.take k) : x.Before y := by
      rw [← List.take_append_drop k all, List.mem_append] at hy
      exact hs.2.2 x hx y (hy.resolve_left hn)
    have hn : (⟨i, score i⟩ : Hit) ∉ all.take k := fun h => hout _ h rfl
    by_cases hin : (⟨i, score i⟩ : Hit) ∈ all
    · exact late _ hin hn
    -- `i` is in the second part, which had `k` better ones
    have him : m ≤ i := Nat.le_of_not_lt fun h => hin ((hmem _).2 (.inr ((hl.mem _).2 ⟨Nat.zero_le _, h, rfl⟩)))
    have hir : (⟨i, score i⟩ : Hit) ∈ r := (hr.mem _).2 ⟨him, hi, rfl⟩
    have hdrop : (⟨i, score i⟩ : Hit) ∈ r.drop k := by
      rw [← List.take_append_drop k r, List.mem_append] at hir
      exact hir.resolve_left fun h => hin ((hmem _).2 (.inl h))
    have hk : (r.take k).length = k := by
      have := List.length_pos_of_mem hdrop
      rw [List.length_drop] at this
      rw [List.length_take]; omega
    by_cases hxr : x ∈ r.take k
    · exact hrs.2.2 x hxr _ hdrop
    -- so one of those `k` was not kept either, as `x` took a place
    apply Classical.byContradiction
    intro hbad
    have hsub : ∀ y ∈ r.take k, y ∈ all.take k := fun y hy => Classical.byContradiction fun h =>
      hbad (Before.trans (late y ((hmem y).2 (.inl hy)) h) (hrs.2.2 y hy _ hdrop))
    have hle := List.Nodup.length_le_of_subset (List.nodup_cons.2 ⟨hxr, nodup_of_sorted hrs.1⟩)
      (fun y hy => (List.mem_cons.1 hy).elim (fun e => by rw [e]; exact hx) (hsub y))
    rw [List.length_cons, hk, List.length_take] at hle
    omega

/-! ## Joining searches -/

/-- A candidate's place in an answer earns it `10⁹ / (60 + place)`, places counted
from 1 (reciprocal rank fusion, Cormack et al. 2009, with their constant). -/
def places (hits : List Hit) (i : Nat) : Int :=
  match hits.findIdx? (·.id == i) with
  | some p => (1000000000 / (61 + p) : Nat)
  | none => 0

/-- The `k` best of `0 … n - 1` by the sum of what their places earn. The scores of
different searches are never compared, only their orders. -/
def fuse (k n : Nat) (answers : List (List Hit)) : List Hit :=
  (search k n fun i => (answers.map (places · i)).sum).filter (0 < ·.score)

#guard (fuse 3 9 [[⟨4, 10⟩, ⟨7, 5⟩], [⟨7, 1⟩, ⟨2, 0⟩]]).map (·.id) == [7, 4, 2]

end Nearest
end Ele

/-- info: 'Ele.Nearest.best_unique' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Nearest.best_unique

/-- info: 'Ele.Nearest.merge_scan' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Nearest.merge_scan
