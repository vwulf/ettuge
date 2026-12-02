import Pingala.Meru

/-!
# mātrā-meru: patterns of a given duration (the so-called Fibonacci numbers)

In a *mātrā* (duration) metre, what is fixed is not the number of syllables
but the total length: a laghu lasts one *mātrā* (mora), a guru two. How many
patterns of `l` and `g` last exactly `n` mātrās?

* **Virahāṅka** (between 600 and 800 CE, *Vṛttajātisamuccaya*, in Prakrit),
  in Velankar's Sanskrit rendering as translated by Singh: the variations of
  two earlier metres, mixed, give the number for the next.
* **Gopāla** (commentary, manuscript of 1133–35) works it out: four mātrās
  and five mātrās mixed give thirteen for six.
* **Hemacandra** (c. 1150): the sum of the last and the last-but-one is the
  count for the next, and lists 1, 2, 3, 5, 8, 13, 21, 34.

"Mixed" means: every pattern of `n + 2` mātrās starts with a guru (followed
by a pattern of `n`) or with a laghu (followed by a pattern of `n + 1`). We
build the list that way, then prove, independently of how it was built, that
it contains every pattern of duration `n` exactly once, and that there are
`fib (n + 1)` of them.
-/

namespace Pingala

/-- Duration in mātrās: laghu 1, guru 2. -/
def dur : List Syl → Nat
  | [] => 0
  | .G :: r => dur r + 2
  | .L :: r => dur r + 1

/-- The mātrā-prastāra: Virahāṅka's mixing of the two previous lists. -/
def matra : Nat → List (List Syl)
  | 0 => [[]]
  | 1 => [[.L]]
  | n + 2 => (matra n).map (.G :: ·) ++ (matra (n + 1)).map (.L :: ·)

/-- The Fibonacci numbers, defined here because core Lean does not have them
(Mathlib's `Nat.fib` is the same function). -/
def fib : Nat → Nat
  | 0 => 0
  | 1 => 1
  | n + 2 => fib n + fib (n + 1)

#guard (matra 4).map showP = ["gg", "gll", "lgl", "llg", "llll"]
-- Hemacandra's list, for 1 to 8 mātrās:
#guard (List.range 8).map (fun n => (matra (n + 1)).length) = [1, 2, 3, 5, 8, 13, 21, 34]
-- Gopāla's example: four and five mātrās, mixed, give thirteen for six.
#guard (matra 4).length + (matra 5).length = 13 && (matra 6).length = 13

theorem dur_eq_zero : ∀ p, dur p = 0 ↔ p = []
  | [] => by simp [dur]
  | .G :: _ => by simp [dur]
  | .L :: _ => by simp [dur]

/-- **Every pattern of duration `n`, and only those.** -/
theorem mem_matra : ∀ n p, p ∈ matra n ↔ dur p = n
  | 0, p => by
    cases p with
    | nil => simp [matra, dur]
    | cons s r => cases s <;> simp [matra, dur]
  | 1, p => by
    cases p with
    | nil => simp [matra, dur]
    | cons s r => cases s <;> simp [matra, dur, dur_eq_zero]
  | n + 2, p => by
    cases p with
    | nil => simp [matra, dur]
    | cons s r => cases s <;> simp [matra, dur, mem_matra n r, mem_matra (n + 1) r]

/-- **Each one exactly once**: no pattern is listed twice. (`List.Nodup` is
by definition `Pairwise (· ≠ ·)`.) -/
theorem nodup_matra : ∀ n, (matra n).Pairwise (· ≠ ·)
  | 0 => by simp [matra]
  | 1 => by simp [matra]
  | n + 2 => by
    show ((matra n).map (.G :: ·) ++ (matra (n + 1)).map (.L :: ·)).Pairwise (· ≠ ·)
    rw [List.pairwise_append, List.pairwise_map, List.pairwise_map]
    refine ⟨(nodup_matra n).imp fun h e => h (List.cons.inj e).2,
      (nodup_matra (n + 1)).imp fun h e => h (List.cons.inj e).2, ?_⟩
    intro a ha b hb e
    rw [List.mem_map] at ha hb
    obtain ⟨x, -, rfl⟩ := ha
    obtain ⟨y, -, rfl⟩ := hb
    simp at e

/-- **Virahāṅka's count**: there are `fib (n + 1)` patterns of `n` mātrās. -/
theorem length_matra : ∀ n, (matra n).length = fib (n + 1)
  | 0 => rfl
  | 1 => rfl
  | n + 2 => by
    show ((matra n).map (.G :: ·) ++ (matra (n + 1)).map (.L :: ·)).length = _
    rw [List.length_append, List.length_map, List.length_map, length_matra n,
      length_matra (n + 1)]
    all_goals rfl

/-- Hemacandra's rule, as he states it: the count for the next duration is the
sum of the last two. -/
theorem hemacandra (n : Nat) :
    (matra (n + 2)).length = (matra n).length + (matra (n + 1)).length := by
  rw [length_matra, length_matra, length_matra]
  rfl

/-! ## Back to Piṅgala's meru: the shallow diagonals

A pattern of `k` syllables with `r` gurus lasts `k + r` mātrās, so the
patterns of `n` mātrās with `r` gurus are the `(n - r)`-syllable patterns
with `r` gurus. Summing the meru along these "shallow diagonals" gives the
Fibonacci numbers:

    fib (n + 1) = Σ_{r ≤ n} meru (n - r) r

(terms with `2r > n` are zero). We prove this on the triangle itself, from
its addition rule alone. -/

/-- `f 0 + f 1 + … + f (m - 1)`. -/
def sumTo (f : Nat → Nat) : Nat → Nat
  | 0 => 0
  | m + 1 => sumTo f m + f m

theorem sumTo_succ' (f : Nat → Nat) : ∀ m, sumTo f (m + 1) = f 0 + sumTo (fun i => f (i + 1)) m
  | 0 => by simp [sumTo]
  | m + 1 => by
    show sumTo f (m + 1) + f (m + 1) = f 0 + (sumTo (fun i => f (i + 1)) m + f (m + 1))
    rw [sumTo_succ' f m]
    all_goals omega

theorem sumTo_add (f g : Nat → Nat) : ∀ m,
    sumTo (fun i => f i + g i) m = sumTo f m + sumTo g m
  | 0 => rfl
  | m + 1 => by
    show sumTo (fun i => f i + g i) m + (f m + g m) = sumTo f m + f m + (sumTo g m + g m)
    rw [sumTo_add f g m]
    all_goals omega

theorem sumTo_congr (f g : Nat → Nat) : ∀ m, (∀ i, i < m → f i = g i) → sumTo f m = sumTo g m
  | 0, _ => rfl
  | m + 1, h => by
    show sumTo f m + f m = sumTo g m + g m
    rw [sumTo_congr f g m (fun i hi => h i (by omega)), h m (by omega)]

theorem meru_zero (k : Nat) : meru k 0 = 1 := by cases k <;> rfl

/-- Cells to the right of the triangle are empty. -/
theorem meru_eq_zero : ∀ k r, k < r → meru k r = 0
  | 0, 0, h => by omega
  | 0, _ + 1, _ => rfl
  | _ + 1, 0, h => by omega
  | k + 1, r + 1, h => by
    show meru k r + meru k (r + 1) = 0
    rw [meru_eq_zero k r (by omega), meru_eq_zero k (r + 1) (by omega)]

/-- Sum along the `n`-th shallow diagonal of the meru. -/
def fibDiag (n : Nat) : Nat := sumTo (fun r => meru (n - r) r) (n + 1)

theorem fibDiag_succ_succ (n : Nat) : fibDiag (n + 2) = fibDiag n + fibDiag (n + 1) := by
  -- the diagonal for n + 2: peel off r = 0, then split each cell by the meru's rule
  have a : fibDiag (n + 2) =
      meru (n + 2 - 0) 0 + sumTo (fun s => meru (n + 2 - (s + 1)) (s + 1)) (n + 2) :=
    sumTo_succ' _ _
  have b : sumTo (fun s => meru (n + 2 - (s + 1)) (s + 1)) (n + 2) =
      sumTo (fun s => meru (n + 2 - (s + 1)) (s + 1)) (n + 1) +
        meru (n + 2 - (n + 1 + 1)) (n + 1 + 1) := rfl
  have c : meru (n + 2 - (n + 1 + 1)) (n + 1 + 1) = 0 := meru_eq_zero _ _ (by omega)
  have d : sumTo (fun s => meru (n + 2 - (s + 1)) (s + 1)) (n + 1) =
      sumTo (fun s => meru (n - s) s + meru (n - s) (s + 1)) (n + 1) :=
    sumTo_congr _ _ _ fun s _ => by
      show meru (n + 2 - (s + 1)) (s + 1) = meru (n - s) s + meru (n - s) (s + 1)
      rw [show n + 2 - (s + 1) = (n - s) + 1 by omega]
      all_goals rfl
  have e : sumTo (fun s => meru (n - s) s + meru (n - s) (s + 1)) (n + 1) =
      fibDiag n + sumTo (fun s => meru (n - s) (s + 1)) (n + 1) :=
    sumTo_add (fun s => meru (n - s) s) (fun s => meru (n - s) (s + 1)) (n + 1)
  -- the diagonal for n + 1: peel off r = 0
  have f1 : fibDiag (n + 1) =
      meru (n + 1 - 0) 0 + sumTo (fun s => meru (n + 1 - (s + 1)) (s + 1)) (n + 1) :=
    sumTo_succ' _ _
  have f2 : sumTo (fun s => meru (n + 1 - (s + 1)) (s + 1)) (n + 1) =
      sumTo (fun s => meru (n - s) (s + 1)) (n + 1) :=
    sumTo_congr _ _ _ fun s _ => by
      show meru (n + 1 - (s + 1)) (s + 1) = meru (n - s) (s + 1)
      rw [show n + 1 - (s + 1) = n - s by omega]
  have z1 : meru (n + 2 - 0) 0 = 1 := meru_zero _
  have z2 : meru (n + 1 - 0) 0 = 1 := meru_zero _
  omega

/-- **The shallow diagonals of the meru sum to the Fibonacci numbers.** -/
theorem fibDiag_eq_fib : ∀ n, fibDiag n = fib (n + 1)
  | 0 => rfl
  | 1 => rfl
  | n + 2 => by
    rw [fibDiag_succ_succ, fibDiag_eq_fib n, fibDiag_eq_fib (n + 1)]
    all_goals rfl

#guard (List.range 8).map fibDiag = [1, 1, 2, 3, 5, 8, 13, 21]

/-! ## naṣṭa and uddiṣṭa for duration metres

The *Prākṛta Paiṅgala* (as Singh describes it) finds the pattern in a given
row of the mātrā table by subtracting Fibonacci numbers. For the table built
above, row `i` of the `n + 2` table is in the guru half when `i ≤ fib (n + 1)`
(the size of that half); otherwise subtract `fib (n + 1)` and look in the
laghu half. Going back, a laghu followed by a rest of duration `d` adds
`fib d` to the row number. So a row number is one plus a sum of Fibonacci
numbers, one for each laghu: in effect a Zeckendorf-style representation. -/

/-- naṣṭa for duration `n`: the pattern in row `i` (rows from 1). -/
def nashtaM : Nat → Nat → List Syl
  | 0, _ => []
  | 1, _ => [.L]
  | n + 2, i => if i ≤ fib (n + 1) then .G :: nashtaM n i else .L :: nashtaM (n + 1) (i - fib (n + 1))

/-- uddiṣṭa: the row of a pattern in the table for its duration. -/
def rankM : List Syl → Nat
  | [] => 1
  | .G :: r => rankM r
  | .L :: r => fib (dur r) + rankM r

#guard (List.range 5).map (fun i => showP (nashtaM 4 (i + 1))) = ["gg", "gll", "lgl", "llg", "llll"]
#guard (List.range 13).all fun n =>
  (List.range (fib (n + 1))).map (fun i => nashtaM n (i + 1)) == matra n

theorem nashtaM_G {n i : Nat} (h : i ≤ fib (n + 1)) : nashtaM (n + 2) i = .G :: nashtaM n i := by
  simp only [nashtaM, h, ↓reduceIte]

theorem nashtaM_L {n i : Nat} (h : ¬ i ≤ fib (n + 1)) :
    nashtaM (n + 2) i = .L :: nashtaM (n + 1) (i - fib (n + 1)) := by
  simp only [nashtaM, h, ↓reduceIte]

theorem rankM_G (r : List Syl) : rankM (.G :: r) = rankM r := rfl
theorem rankM_L (r : List Syl) : rankM (.L :: r) = fib (dur r) + rankM r := rfl
theorem dur_G (r : List Syl) : dur (.G :: r) = dur r + 2 := rfl
theorem dur_L (r : List Syl) : dur (.L :: r) = dur r + 1 := rfl
theorem fib_add_two (n : Nat) : fib (n + 2) = fib n + fib (n + 1) := rfl

/-- naṣṭa always lands in the table it was asked about. -/
theorem dur_nashtaM : ∀ n i, dur (nashtaM n i) = n
  | 0, _ => rfl
  | 1, _ => rfl
  | n + 2, i => by
    by_cases h : i ≤ fib (n + 1)
    · rw [nashtaM_G h, dur_G, dur_nashtaM n i]
    · rw [nashtaM_L h, dur_L, dur_nashtaM (n + 1)]

theorem rankM_pos : ∀ p, 1 ≤ rankM p
  | [] => Nat.le_refl 1
  | .G :: r => by rw [rankM_G]; exact rankM_pos r
  | .L :: r => by rw [rankM_L]; have := rankM_pos r; omega

/-- Row numbers run from 1 to the size of the table. -/
theorem rankM_le : ∀ p, rankM p ≤ fib (dur p + 1)
  | [] => Nat.le_refl 1
  | .G :: r => by
    have := rankM_le r
    have e : fib (dur r + 2 + 1) = fib (dur r + 1) + fib (dur r + 2) := rfl
    rw [rankM_G, dur_G, e]
    omega
  | .L :: r => by
    have := rankM_le r
    have e : fib (dur r + 1 + 1) = fib (dur r) + fib (dur r + 1) := rfl
    rw [rankM_L, dur_L, e]
    omega

/-- **uddiṣṭa undoes naṣṭa.** -/
theorem rankM_nashtaM : ∀ n i, 1 ≤ i → i ≤ fib (n + 1) → rankM (nashtaM n i) = i
  | 0, i, h1, h2 => by
    have : i = 1 := by
      have : fib (0 + 1) = 1 := rfl
      omega
    subst this; rfl
  | 1, i, h1, h2 => by
    have : i = 1 := by
      have : fib (1 + 1) = 1 := rfl
      omega
    subst this; rfl
  | n + 2, i, h1, h2 => by
    have e : fib (n + 2 + 1) = fib (n + 1) + fib (n + 2) := rfl
    have e' : fib (n + 1 + 1) = fib (n + 2) := rfl
    by_cases h : i ≤ fib (n + 1)
    · rw [nashtaM_G h, rankM_G, rankM_nashtaM n i h1 h]
    · rw [nashtaM_L h, rankM_L, dur_nashtaM,
        rankM_nashtaM (n + 1) (i - fib (n + 1)) (by omega) (by omega)]
      all_goals omega

/-- **naṣṭa undoes uddiṣṭa.** -/
theorem nashtaM_rankM : ∀ p, nashtaM (dur p) (rankM p) = p
  | [] => rfl
  | .G :: r => by
    rw [dur_G, rankM_G, nashtaM_G (rankM_le r), nashtaM_rankM r]
  | .L :: r => by
    rw [dur_L, rankM_L]
    cases hd : dur r with
    | zero =>
      have : r = [] := (dur_eq_zero r).1 hd
      subst this; rfl
    | succ m =>
      have hpos := rankM_pos r
      have hn : ¬ fib (m + 1) + rankM r ≤ fib (m + 1) := by omega
      show nashtaM (m + 2) (fib (m + 1) + rankM r) = .L :: r
      rw [nashtaM_L hn, show fib (m + 1) + rankM r - fib (m + 1) = rankM r by omega,
        ← hd, nashtaM_rankM r]

end Pingala
