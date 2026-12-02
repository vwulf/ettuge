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

/-! ## Back to Piṅgala's meru

A pattern with `k` syllables, `r` of them guru, lasts `k + r` mātrās. So the
patterns of `n` mātrās with `r` gurus are the `(n - r)`-syllable patterns with
`n - 2r` laghus, and there are `meru (n - r) (n - 2r)` of them. Adding over
`r` gives the Fibonacci numbers as sums along the shallow diagonals of the
meru. Below this is only *checked* for `n ≤ 20`, not proved for all `n`. -/

/-- Shallow-diagonal sum of the meru: `Σ_{2r ≤ n} meru (n - r) (n - 2r)`. -/
def diag (n : Nat) : Nat :=
  ((List.range (n / 2 + 1)).map fun r => meru (n - r) (n - 2 * r)).foldl (· + ·) 0

#guard (List.range 21).all fun n => diag n == fib (n + 1)

end Pingala
