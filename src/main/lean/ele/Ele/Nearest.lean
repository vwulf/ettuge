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

/-- The `k` best of the candidates in a list. -/
def pick (k : Nat) (score : Nat → Int) (ids : List Nat) (best : List Hit := []) : List Hit :=
  ids.foldl (fun acc i => insertTop k ⟨i, score i⟩ acc) best

theorem scan_eq_pick (k : Nat) (score : Nat → Int) : ∀ (left i : Nat) (acc : List Hit),
    scan k score left i acc = pick k score (List.range' i left) acc
  | 0, _, _ => rfl
  | left + 1, i, acc => by rw [scan, scan_eq_pick k score left (i + 1)]; rfl

/-- `out` is the right answer to "the `k` best of `ids`". -/
structure BestOf (k : Nat) (ids : List Nat) (score : Nat → Int) (out : List Hit) : Prop where
  length : out.length = min k ids.length
  real : ∀ h ∈ out, h.id ∈ ids ∧ h.score = score h.id
  sorted : out.Pairwise Hit.Before
  complete : ∀ i ∈ ids, (∀ h ∈ out, h.id ≠ i) → ∀ h ∈ out, h.Before ⟨i, score i⟩

theorem best_of_range {k n : Nat} {score : Nat → Int} {out : List Hit} (h : BestOf k (List.range n) score out) :
    Best k n score out where
  length := by rw [h.length, List.length_range]
  real x hx := by have := h.real x hx; rwa [List.mem_range] at this
  sorted := h.sorted
  complete i hi := h.complete i (List.mem_range.2 hi)

/-- If `k` things come before `y`, and each of them was kept or comes after all that were,
then all that were kept, at most `k`, come before `y`. -/
theorem before_of_enough {k : Nat} {out enough : List Hit} {y : Hit} (hout : out.length ≤ k)
    (hn : enough.Nodup) (hk : enough.length = k) (hy : ∀ s ∈ enough, s.Before y)
    (h : ∀ s ∈ enough, s ∈ out ∨ ∀ x ∈ out, x.Before s) : ∀ x ∈ out, x.Before y := by
  intro x hx
  by_cases hxe : x ∈ enough
  · exact hy x hxe
  apply Classical.byContradiction
  intro hbad
  have hsub : ∀ s ∈ enough, s ∈ out := fun s hs =>
    (h s hs).resolve_right fun h' => hbad (Before.trans (h' x hx) (hy s hs))
  have hle := List.Nodup.length_le_of_subset (List.nodup_cons.2 ⟨hxe, hn⟩)
    (fun s hs => (List.mem_cons.1 hs).elim (fun e => by rw [e]; exact hx) (hsub s))
  rw [List.length_cons] at hle
  omega

theorem nodup_ids {l : List Hit} {score : Nat → Int} (hl : l.Pairwise Hit.Before)
    (hr : ∀ h ∈ l, h.score = score h.id) : (l.map (·.id)).Nodup := by
  refine List.pairwise_map.2 (List.Pairwise.imp_of_mem ?_ (nodup_of_sorted hl))
  intro a b ha hb hab he
  have h1 := hr a ha
  have h2 := hr b hb
  cases a; cases b; simp_all

/-- What was left out of the best had `k` better ones. -/
theorem BestOf.full {k : Nat} {ids : List Nat} {score : Nat → Int} {out : List Hit} (h : BestOf k ids score out)
    {i : Nat} (hi : i ∈ ids) (hout : ∀ x ∈ out, x.id ≠ i) : out.length = k := by
  have hn := nodup_ids h.sorted fun x hx => (h.real x hx).2
  have hle := List.Nodup.length_le_of_subset (l₂ := ids) (List.nodup_cons.2 ⟨fun hm => by
      obtain ⟨x, hx, e⟩ := List.mem_map.1 hm; exact hout x hx e, hn⟩)
    (fun s hs => (List.mem_cons.1 hs).elim (fun e => by rw [e]; exact hi) fun hs => by
      obtain ⟨x, hx, e⟩ := List.mem_map.1 hs; exact e ▸ (h.real x hx).1)
  rw [List.length_cons, List.length_map] at hle
  have := h.length
  omega

/-- **The best of two lists come from the best of each.** -/
theorem BestOf.merge {k : Nat} {a b : List Nat} {score : Nat → Int} {l r : List Hit} (hl : BestOf k a score l)
    (hr : BestOf k b score r) (hd : ∀ i ∈ a, i ∉ b) : BestOf k (a ++ b) score (merge k l r) := by
  have hll := hl.length
  have hrl := hr.length
  have e : Nearest.merge k l r = (r.foldl (fun acc h => insertAll h acc) l).take k := by
    have := merge_take k r l
    rwa [List.take_of_length_le (by omega)] at this
  rw [e]
  have sorted : (r.foldl (fun acc h => insertAll h acc) l).Pairwise Hit.Before :=
    sorted_foldl_insertAll hl.sorted (nodup_ids hr.sorted fun x hx => (hr.real x hx).2) fun x hx y hy he =>
      hd x.id (hl.real x hx).1 (he ▸ (hr.real y hy).1)
  have hlen := length_foldl_insertAll r l
  have hmem (x : Hit) := mem_foldl_insertAll (a := x) (b := r) (l := l)
  generalize r.foldl (fun acc h => insertAll h acc) l = all at *
  have hs := sorted
  rw [← List.take_append_drop k all, List.pairwise_append] at hs
  have late (y : Hit) (hy : y ∈ all) : y ∈ all.take k ∨ ∀ x ∈ all.take k, x.Before y := by
    rw [← List.take_append_drop k all, List.mem_append] at hy
    exact hy.imp id fun h x hx => hs.2.2 x hx y h
  refine ⟨by rw [List.length_take, List.length_append]; omega, fun x hx => ?_, hs.1, fun i hi hout => ?_⟩
  · rw [List.mem_append]
    rcases (hmem x).1 (List.mem_of_mem_take hx) with h | h
    · exact ⟨.inr (hr.real x h).1, (hr.real x h).2⟩
    · exact ⟨.inl (hl.real x h).1, (hl.real x h).2⟩
  · have kept (y : Hit) (hy : y ∈ all) (he : y.id = i) (hs : y.score = score y.id) :
        ∀ x ∈ all.take k, x.Before ⟨i, score i⟩ := by
      obtain ⟨j, s⟩ := y
      simp only at he hs
      subst he hs
      exact (late _ hy).resolve_left fun h => hout _ h rfl
    -- one side at a time: `i` was kept there, or `k` better ones were
    have side (ids : List Nat) (part : List Hit) (hp : BestOf k ids score part) (hin : i ∈ ids)
        (hsub : ∀ y ∈ part, y ∈ all) : ∀ x ∈ all.take k, x.Before ⟨i, score i⟩ := by
      by_cases h : ∃ y ∈ part, y.id = i
      · obtain ⟨y, hy, he⟩ := h
        exact kept y (hsub y hy) he (hp.real y hy).2
      · have h' : ∀ y ∈ part, y.id ≠ i := fun y hy he => h ⟨y, hy, he⟩
        exact before_of_enough (by rw [List.length_take]; omega) (nodup_of_sorted hp.sorted) (hp.full hin h')
          (hp.complete i hin h') fun s hs => late s (hsub s hs)
    rcases List.mem_append.1 hi with h | h
    · exact side a l hl h fun y hy => (hmem y).2 (.inr hy)
    · exact side b r hr h fun y hy => (hmem y).2 (.inl hy)

theorem pick_cons (k : Nat) (score : Nat → Int) (i : Nat) (best : List Hit) (ids : List Nat) :
    pick k score (i :: ids) best = pick k score ids (merge k best [⟨i, score i⟩]) := rfl

theorem BestOf.pick {k : Nat} {score : Nat → Int} : ∀ {b a : List Nat} {best : List Hit}, BestOf k a score best →
    (a ++ b).Nodup → BestOf k (a ++ b) score (pick k score b best)
  | [], a, best, h, _ => by rw [List.append_nil]; exact h
  | i :: b, a, best, h, hn => by
    rw [pick_cons, show a ++ i :: b = a ++ [i] ++ b by simp]
    rw [show a ++ i :: b = a ++ [i] ++ b by simp] at hn
    have hd := (List.nodup_append.1 (List.nodup_append.1 hn).1).2.2
    by_cases hk : k = 0
    · subst hk
      have e : best = [] := List.length_eq_zero_iff.1 (by rw [h.length]; omega)
      subst e
      have e : Nearest.merge 0 [] [⟨i, score i⟩] = [] := rfl
      rw [e]
      exact BestOf.pick ⟨by simp, by simp, .nil, by simp⟩ hn
    · refine BestOf.pick (h.merge ⟨by simp; omega, by simp, by simp, by simp⟩ fun j hj hj' => ?_) hn
      exact hd j hj j hj' rfl

/-- **`pick` returns the best `k` of its list.** -/
theorem pick_best (k : Nat) (score : Nat → Int) {ids : List Nat} (hn : ids.Nodup) :
    BestOf k ids score (pick k score ids) :=
  BestOf.pick (a := []) (best := []) ⟨by simp, by simp, .nil, by simp⟩ hn

/-- **What may be skipped.** If each candidate that is not in `ids` has `k` better ones there,
the best of `ids` are the best of all. -/
theorem BestOf.skip {k n : Nat} {ids : List Nat} {score : Nat → Int} {out : List Hit} (h : BestOf k ids score out)
    (hn : ids.Nodup) (hids : ∀ i ∈ ids, i < n)
    (hskip : ∀ i < n, i ∉ ids → ∃ enough : List Hit, enough.Nodup ∧ enough.length = k ∧
      ∀ s ∈ enough, s.id ∈ ids ∧ s.score = score s.id ∧ score i < s.score) : out = search k n score := by
  refine best_unique ⟨?_, fun x hx => ⟨hids _ (h.real x hx).1, (h.real x hx).2⟩, h.sorted, fun i hi hout => ?_⟩
    (search_best k n score)
  · have hle := List.Nodup.length_le_of_subset hn (l₂ := List.range n) fun i hi => List.mem_range.2 (hids i hi)
    rw [List.length_range] at hle
    have hl := h.length
    by_cases hall : ∀ i < n, i ∈ ids
    · have := List.Nodup.length_le_of_subset (List.nodup_range (n := n)) fun i hi => hall i (List.mem_range.1 hi)
      rw [List.length_range] at this
      omega
    · simp only [Classical.not_forall] at hall
      obtain ⟨i, hi, hi'⟩ := hall
      obtain ⟨e, he, hk, hs⟩ := hskip i hi hi'
      have hsub := List.Nodup.length_le_of_subset (l₁ := e.map (·.id)) (l₂ := ids) (by
        refine List.pairwise_map.2 (List.Pairwise.imp_of_mem ?_ he)
        intro a b ha hb hab heq
        have h1 := (hs a ha).2.1
        have h2 := (hs b hb).2.1
        cases a; cases b; simp_all) fun j hj => by
          obtain ⟨s, hs', rfl⟩ := List.mem_map.1 hj; exact (hs s hs').1
      rw [List.length_map] at hsub
      omega
  · by_cases hin : i ∈ ids
    · exact h.complete i hin hout
    · obtain ⟨e, he, hk, hs⟩ := hskip i hi hin
      refine before_of_enough (by rw [h.length]; omega) he hk (fun s hs' => .inl (hs s hs').2.2) fun s hs' => ?_
      by_cases hs'' : ∃ x ∈ out, x.id = s.id
      · obtain ⟨x, hx, e⟩ := hs''
        refine .inl ?_
        have h1 := (h.real x hx).2
        have h2 := (hs s hs').2.1
        have : x = s := by cases x; cases s; simp_all
        exact this ▸ hx
      · refine .inr ?_
        have := h.complete s.id (hs s hs').1 fun x hx e => hs'' ⟨x, hx, e⟩
        rwa [← (hs s hs').2.1] at this

theorem scan_best (k : Nat) (score : Nat → Int) (n i : Nat) :
    BestOf k (List.range' i n) score (scan k score n i []) := by
  rw [scan_eq_pick]; exact pick_best k score List.nodup_range'

/-- **Searching in two parts and merging is searching once.** The second part's own best
`k` are enough: whatever it left out has `k` better ones before it. -/
theorem merge_scan (k m n : Nat) (score : Nat → Int) :
    merge k (search k m score) (scan k score n m []) = search k (m + n) score := by
  have h := (scan_best k score m 0).merge (scan_best k score n m) fun i hi hi' => by
    rw [List.mem_range'_1] at hi hi'; omega
  rw [show List.range' 0 m ++ List.range' m n = List.range (m + n) by
    rw [List.range_eq_range', ← List.range'_append_1, Nat.zero_add]] at h
  exact best_unique (best_of_range h) (search_best k (m + n) score)

/-! ## A quick no

Most candidates are worse than all that are kept. `scan` finds that out at the end of the
list. Compiled code asks the last one first (`scan_eq_fast`, proved).

These loops are compiled anew for each score (`specialize`). Otherwise each candidate would
be a call of a closure that several threads share, and they would wait for each other to
count its uses: 1.5 µs a row on four cores, where the arithmetic takes 0.05. -/

/-- `last` is the worst of `k` that are kept, or nothing while there are fewer. -/
def worst (k : Nat) (l : List Hit) : Option Hit := if l.length = k then l.getLast? else none

@[specialize] def scanFast (k : Nat) (score : Nat → Int) : (left i : Nat) → (last : Option Hit) → List Hit → List Hit
  | 0, _, _, acc => acc
  | left + 1, i, last, acc =>
    let h : Hit := ⟨i, score i⟩
    match last with
    | some w =>
      if w.Before h then scanFast k score left (i + 1) (some w) acc
      else let acc := insertTop k h acc; scanFast k score left (i + 1) (worst k acc) acc
    | none => let acc := insertTop k h acc; scanFast k score left (i + 1) (worst k acc) acc

/-- What comes after the last of a sorted full list leaves it as it is; in a list that is not
sorted it may not, so `scan` starts the quick way only from a list that is. -/
theorem insertTop_late {h : Hit} : ∀ {k : Nat} {l : List Hit}, l.length = k → (∀ x ∈ l, x.Before h) →
    insertTop k h l = l
  | 0, [], _, _ => rfl
  | k + 1, x :: xs, hl, hb => by
    rw [insertTop, ite_eq_right (Before.asymm (hb x List.mem_cons_self)),
      insertTop_late (by simpa using hl) fun y hy => hb y (List.mem_cons_of_mem _ hy)]

theorem mem_insertTop {k : Nat} {h x : Hit} {l : List Hit} (hl : l.length ≤ k) (hx : x ∈ insertTop k h l) :
    x = h ∨ x ∈ l := by
  rw [← List.take_of_length_le hl, insertTop_take] at hx
  exact mem_insertAll.1 (List.mem_of_mem_take hx)

theorem before_last {l : List Hit} {w x : Hit} (hs : l.Pairwise Hit.Before) (hw : l.getLast? = some w) (hx : x ∈ l) :
    x = w ∨ x.Before w := by
  obtain ⟨ys, rfl⟩ := List.getLast?_eq_some_iff.1 hw
  rw [List.pairwise_append] at hs
  rcases List.mem_append.1 hx with h | h
  · exact .inr (hs.2.2 x h w (by simp))
  · exact .inl (by simpa using h)

theorem scanFast_eq (k : Nat) (score : Nat → Int) : ∀ (left i : Nat) (acc : List Hit), acc.length ≤ k →
    acc.Pairwise Hit.Before → (∀ x ∈ acc, x.id < i) →
    scanFast k score left i (worst k acc) acc = scan k score left i acc
  | 0, _, _, _, _, _ => rfl
  | left + 1, i, acc, hl, hs, hi => by
    have next : scanFast k score left (i + 1) (worst k (insertTop k ⟨i, score i⟩ acc)) (insertTop k ⟨i, score i⟩ acc) =
        scan k score left (i + 1) (insertTop k ⟨i, score i⟩ acc) := by
      have e := insertTop_take ⟨i, score i⟩ k acc
      rw [List.take_of_length_le hl] at e
      refine scanFast_eq k score left (i + 1) _ (by rw [e, List.length_take]; omega) ?_ fun x hx => ?_
      · rw [e]
        exact (sorted_insertAll hs fun x hx => Nat.ne_of_lt (hi x hx)).sublist (List.take_sublist _ _)
      · rcases mem_insertTop hl hx with rfl | hx
        · exact Nat.lt_succ_self _
        · exact Nat.lt_succ_of_lt (hi x hx)
    rw [scanFast.eq_def, scan]
    simp only
    split
    · next w hw =>
      split
      · next hb =>
        unfold worst at hw
        split at hw
        · next hk =>
          have hall : ∀ x ∈ acc, x.Before ⟨i, score i⟩ := fun x hx =>
            (before_last hs hw hx).elim (fun e => e ▸ hb) fun h => Before.trans h hb
          rw [insertTop_late hk hall]
          have := scanFast_eq k score left (i + 1) acc hl hs fun x hx => Nat.lt_succ_of_lt (hi x hx)
          rwa [worst, ite_eq_left hk, hw] at this
        · cases hw
      · exact next
    · exact next

/-- `scan` from nothing, the quick way. -/
@[specialize] def scanNew (k : Nat) (score : Nat → Int) (left i : Nat) : List Hit := scanFast k score left i (worst k []) []

theorem scan_eq_fast (k : Nat) (score : Nat → Int) (left i : Nat) :
    scan k score left i [] = scanNew k score left i :=
  (scanFast_eq k score left i [] (Nat.zero_le _) .nil (by simp)).symm

@[specialize] def searchFast (k n : Nat) (score : Nat → Int) : List Hit := scanNew k score n 0

@[csimp] theorem search_eq_fast : @search = @searchFast := by
  funext k n score; exact scan_eq_fast k score n 0

/-! ## Merging in one pass

`merge` puts each hit in its place from the top of the list. Compiled code walks down both
lists once (`merge_eq_fast`, proved). -/

def zip : Nat → List Hit → List Hit → List Hit
  | 0, _, _ => []
  | k + 1, [], b => b.take (k + 1)
  | k + 1, a, [] => a.take (k + 1)
  | k + 1, x :: a, y :: b => if y.Before x then y :: zip k (x :: a) b else x :: zip k a (y :: b)

def inOrder : List Hit → Bool
  | x :: y :: l => x.Before y && inOrder (y :: l)
  | _ => true

theorem inOrder_pairwise : ∀ {l : List Hit}, inOrder l = true → l.Pairwise Hit.Before
  | [], _ => .nil
  | [_], _ => by simp
  | x :: y :: l, h => by
    rw [inOrder, Bool.and_eq_true, decide_eq_true_eq] at h
    have hl := inOrder_pairwise h.2
    refine List.pairwise_cons.2 ⟨fun z hz => ?_, hl⟩
    rcases List.mem_cons.1 hz with rfl | hz
    · exact h.1
    · exact Before.trans h.1 ((List.pairwise_cons.1 hl).1 z hz)

theorem foldl_insertAll_cons (x : Hit) : ∀ (b a : List Hit), (∀ y ∈ b, ¬ y.Before x) →
    b.foldl (fun acc h => insertAll h acc) (x :: a) = x :: b.foldl (fun acc h => insertAll h acc) a
  | [], _, _ => rfl
  | y :: b, a, h => by
    rw [List.foldl_cons, List.foldl_cons, insertAll, ite_eq_right (h y List.mem_cons_self),
      foldl_insertAll_cons x b _ fun z hz => h z (List.mem_cons_of_mem _ hz)]

theorem foldl_insertAll_nil : ∀ {b : List Hit}, b.Pairwise Hit.Before → b.foldl (fun acc h => insertAll h acc) [] = b
  | [], _ => rfl
  | y :: b, h => by
    rw [List.pairwise_cons] at h
    rw [List.foldl_cons, insertAll, foldl_insertAll_cons y b [] fun z hz => Before.asymm (h.1 z hz),
      foldl_insertAll_nil h.2]

theorem zip_eq : ∀ (k : Nat) (a b : List Hit), b.Pairwise Hit.Before →
    zip k a b = (b.foldl (fun acc h => insertAll h acc) a).take k
  | 0, _, _, _ => by simp [zip]
  | k + 1, [], b, h => by rw [foldl_insertAll_nil h]; cases b <;> rfl
  | k + 1, x :: a, [], _ => rfl
  | k + 1, x :: a, y :: b, h => by
    have h' := List.pairwise_cons.1 h
    rw [zip]
    split
    · next hb =>
      rw [zip_eq k (x :: a) b h'.2, List.foldl_cons, insertAll, ite_eq_left hb,
        foldl_insertAll_cons y b _ fun z hz => Before.asymm (h'.1 z hz), List.take_succ_cons]
    · next hb =>
      rw [zip_eq k a (y :: b) h, foldl_insertAll_cons x (y :: b) a fun z hz hz' => ?_, List.take_succ_cons]
      rcases List.mem_cons.1 hz with rfl | hz
      · exact hb hz'
      · exact hb (Before.trans (h'.1 z hz) hz')

theorem insertTop_take' (h : Hit) (k : Nat) (l : List Hit) : insertTop k h (l.take k) = insertTop k h l := by
  induction k generalizing l with
  | zero => rfl
  | succ k ih => cases l with
    | nil => rfl
    | cons x xs =>
      rw [List.take_succ_cons, insertTop, insertTop, ih,
        show (x :: xs.take k).take k = (x :: xs).take k by cases k <;> simp [List.take_take]]

def mergeFast (k : Nat) (a b : List Hit) : List Hit :=
  if b.isEmpty then a else if inOrder b then zip k a b else b.foldl (fun acc h => insertTop k h acc) a

@[csimp] theorem merge_eq_fast : @merge = @mergeFast := by
  funext k a b
  rw [mergeFast]
  split
  · next h => rw [List.isEmpty_iff.1 h]; rfl
  · next h =>
    split
    · next ho =>
      rw [zip_eq k a b (inOrder_pairwise ho), ← merge_take]
      cases b with
      | nil => exact absurd rfl h
      | cons y b => rw [merge, merge, List.foldl_cons, List.foldl_cons, insertTop_take']
    · rfl

/-! ## On several cores -/

theorem get_spawn {α : Type} (f : Unit → α) : (Task.spawn f).get = f () := rfl

/-- The answers of `left` parts of `per` candidates from `lo` on, each its own task. -/
@[specialize] def partTasks (k : Nat) (score : Nat → Int) (n per : Nat) : (left lo : Nat) → List (Task (List Hit))
  | 0, _ => []
  | left + 1, lo => Task.spawn (fun _ => scanNew k score (min per (n - lo)) lo) :: partTasks k score n per left (lo + per)

/-- `search`, with a task for every `per` candidates. -/
@[specialize] def searchTasks (per k n : Nat) (score : Nat → Int) : List Hit :=
  (partTasks k score n per ((n + per) / max 1 per) 0).foldl (fun best t => merge k best t.get) []

theorem foldl_partTasks (k : Nat) (score : Nat → Int) (n per : Nat) : ∀ left lo : Nat, lo ≤ n →
    (partTasks k score n per left lo).foldl (fun best t => merge k best t.get) (search k lo score) =
      search k (min n (lo + left * per)) score
  | 0, lo, h => by simp [partTasks, Nat.min_eq_right h]
  | left + 1, lo, h => by
    rw [partTasks, List.foldl_cons, get_spawn, ← scan_eq_fast, merge_scan]
    by_cases hn : lo + per ≤ n
    · rw [show min per (n - lo) = per by omega, foldl_partTasks k score n per left (lo + per) hn, Nat.add_mul]
      congr 1; omega
    · -- nothing is left for the other parts
      have rest : ∀ left lo', n ≤ lo' → ∀ best : List Hit, best = search k n score →
          (partTasks k score n per left lo').foldl (fun best t => merge k best t.get) best = search k n score := by
        intro left
        induction left with
        | zero => intro lo' _ best hb; exact hb
        | succ left ih =>
          intro lo' hl best hb
          rw [partTasks, List.foldl_cons, get_spawn, ← scan_eq_fast, show min per (n - lo') = 0 by omega]
          exact ih (lo' + per) (by omega) _ hb
      rw [show lo + min per (n - lo) = n by omega, rest left (lo + per) (by omega) _ rfl, Nat.add_mul]
      congr 1; omega

/-- **The same answer.** -/
theorem searchTasks_eq {per : Nat} (hp : 0 < per) (k n : Nat) (score : Nat → Int) :
    searchTasks per k n score = search k n score := by
  have h := foldl_partTasks k score n per ((n + per) / per) 0 (Nat.zero_le _)
  have h' := Nat.lt_div_mul_add (a := n + per) hp
  rw [Nat.zero_add, Nat.min_eq_left (by omega)] at h
  rw [searchTasks, Nat.max_eq_right hp]
  exact h

/-! ## Joining searches -/

/-- A candidate's place in an answer earns it `10⁹ / (60 + place)`, places counted
from 1 (reciprocal rank fusion, Cormack et al. 2009, with their constant). -/
def places (hits : List Hit) (i : Nat) : Int :=
  match hits.findIdx? (·.id == i) with
  | some p => (1000000000 / (61 + p) : Nat)
  | none => 0

/-- `l` without what is there a second time. -/
def once : List Nat → List Nat
  | [] => []
  | i :: l => let l := once l; if l.contains i then l else i :: l

theorem mem_once {i : Nat} : ∀ {l : List Nat}, i ∈ once l ↔ i ∈ l
  | [] => Iff.rfl
  | j :: l => by
    rw [once]
    split
    · next h => 
      rw [List.contains_iff_mem] at h
      rw [mem_once, List.mem_cons]
      exact ⟨.inr, fun h' => h'.elim (fun e => e ▸ mem_once.1 h) id⟩
    · rw [List.mem_cons, List.mem_cons, mem_once]

theorem nodup_once : ∀ l : List Nat, (once l).Nodup
  | [] => .nil
  | j :: l => by
    rw [once]
    split
    · exact nodup_once l
    · next h => exact List.nodup_cons.2 ⟨by simpa [List.contains_iff_mem] using h, nodup_once l⟩

/-- What the places of candidate `i` earn. -/
def earned (answers : List (List Hit)) (i : Nat) : Int := (answers.map (places · i)).sum

/-- The `k` best of all candidates in `answers`, by the sum of what their places earn. The
scores of different searches are never compared, only their orders. -/
def fuse (k : Nat) (answers : List (List Hit)) : List Hit :=
  pick k (earned answers) (once (answers.flatten.map (·.id)))

theorem fuse_best (k : Nat) (answers : List (List Hit)) :
    BestOf k (once (answers.flatten.map (·.id))) (earned answers) (fuse k answers) :=
  pick_best k _ (nodup_once _)

#guard (fuse 3 [[⟨4, 10⟩, ⟨7, 5⟩], [⟨7, 1⟩, ⟨2, 0⟩]]).map (·.id) == [7, 4, 2]

end Nearest
end Ele

/-- info: 'Ele.Nearest.best_unique' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Nearest.best_unique

/-- info: 'Ele.Nearest.merge_scan' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Nearest.merge_scan
