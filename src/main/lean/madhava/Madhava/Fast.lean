import Madhava.Correction

/-!
# The faster series on the same page

After the end corrections, the *Kriyākramakarī* (Sarma's edition, p. 390)
gives three more rules. Each one is an end correction in disguise.

* **The half-last-term rule.** `1/2 + 1/(2²−1) − 1/(4²−1) + 1/(6²−1) − ⋯`.
  After `n` terms it is the average of two consecutive partial sums of
  Mādhava's series: `half_eq`. That is the same as stopping after `n` terms
  and adding half of the next one.

* ***vyāsād vāridhi-nihatāt … tryādy-ayug-vimūla-ghanaiḥ … triguṇa-vyāse*.**
  `π = 3 + 4/(3³−3) − 4/(5³−5) + 4/(7³−7) − ⋯`, the series usually credited
  to Nīlakaṇṭha. After `N` terms it is *exactly* four times Mādhava's sum
  over `N + 1` terms, corrected with `F₁ = 1/(4n)`: `nila_eq`. The
  commentary introduces it as what one gets when "a plain doubled number is
  taken as the correction's divisor". The bound for `F₁` bounds it.

* ***sama-pañcāhatayo … catur-ghna-mūla-yutāḥ … ṣoḍaśa-guṇitād vyāsāt*.**
  `π = 16/(1⁵+4) − 16/(3⁵+12) + 16/(5⁵+20) − ⋯`. After `N` terms it is
  exactly four times Mādhava's sum over `N` terms corrected with
  `F₂ = n/(4n²+1)`: `fast_eq`. So it has the `F₂` error bound, `1/(4N⁴)`.

The proofs are one induction each. `corrected_succ` says that one step of a
corrected sum is the mismatch of the correction, with a sign. For `F₁` and
`F₂` that mismatch *is* the new series' term, after factoring:
`p³ − p = (p−1)p(p+1)` and `p⁵ + 4p = p(p² − 2p + 2)(p² + 2p + 2)`.

So the commentary's faster series are not new discoveries alongside the
corrections. They are the corrections, telescoped into series of their own.
That is also how the *Yuktibhāṣā* derives them.
-/

open Real Finset Filter
open scoped Topology

namespace Madhava

/-! ## Half the last term -/

/-- `1/2 + 1/(2²−1) − 1/(4²−1) + ⋯`, `n` terms after the `1/2`. -/
noncomputable def half (n : ℕ) : ℝ :=
  1 / 2 + ∑ k ∈ range n, (-1 : ℝ) ^ k / ((2 * k + 2) ^ 2 - 1)

theorem L_succ (n : ℕ) : L (n + 1) = L n + (-1) ^ n / (2 * ((n : ℕ) : ℝ) + 1) := by
  unfold L
  rw [sum_range_succ]

/-- The half-last-term series is the average of two consecutive partial sums. -/
theorem half_eq (n : ℕ) : half n = (L n + L (n + 1)) / 2 := by
  induction n with
  | zero => norm_num [half, L]
  | succ n ih =>
    have hd : (2 * (n : ℝ) + 2) ^ 2 - 1 = (2 * n + 1) * (2 * n + 3) := by ring
    have hh : half (n + 1) = half n + (-1) ^ n / ((2 * (n : ℝ) + 1) * (2 * n + 3)) := by
      unfold half
      rw [sum_range_succ, hd]
      ring
    rw [hh, ih, L_succ (n + 1), L_succ n]
    push_cast
    rw [pow_succ]
    field_simp
    ring

/-! ## `3 + 4/(3³−3) − 4/(5³−5) + ⋯` -/

/-- `3 + 4/(3³−3) − 4/(5³−5) + ⋯`, `N` terms after the 3. -/
noncomputable def nila (N : ℕ) : ℝ :=
  3 + ∑ k ∈ range N, (-1 : ℝ) ^ k * 4 / ((2 * k + 3) ^ 3 - (2 * k + 3))

/-- The series is Mādhava's, corrected with `F₁`, one term further on. -/
theorem nila_eq (N : ℕ) : nila N = 4 * corrected F1 (N + 1) := by
  induction N with
  | zero => norm_num [nila, corrected, L, F1]
  | succ N ih =>
    have h := corrected_succ F1 (N + 1)
    simp only [F1] at h
    push_cast at h
    have hd : (2 * (N : ℝ) + 3) ^ 3 - (2 * N + 3) = (2 * N + 2) * (2 * N + 3) * (2 * N + 4) := by
      ring
    have key : (-1 : ℝ) ^ N * 4 / ((2 * (N : ℝ) + 3) ^ 3 - (2 * N + 3)) =
        4 * ((-1) ^ (N + 1) * (1 / (2 * ((N : ℝ) + 1) + 1) - 1 / (4 * ((N : ℝ) + 1)) -
          1 / (4 * ((N : ℝ) + 1 + 1)))) := by
      rw [hd, pow_succ]
      field_simp
      ring
    unfold nila at ih ⊢
    rw [sum_range_succ]
    linear_combination ih + key - 4 * h

theorem nila_bound (N : ℕ) : |π - nila N| ≤ 1 / (4 * ((N : ℝ) + 1) ^ 2) := by
  have h := madhava_f1 (N + 1) (by omega)
  push_cast at h
  rw [nila_eq]
  have e : π - 4 * corrected F1 (N + 1) = 4 * (π / 4 - corrected F1 (N + 1)) := by ring
  have b : 1 / (4 * ((N : ℝ) + 1) ^ 2) = 4 * (1 / (16 * ((N : ℝ) + 1) ^ 2)) := by
    field_simp <;> ring
  rw [e, abs_mul, abs_of_pos (by norm_num : (0 : ℝ) < 4), b]
  linarith

theorem nila_tendsto : Tendsto nila atTop (𝓝 π) := by
  refine tendsto_iff_dist_tendsto_zero.2 (squeeze_zero (fun _ => dist_nonneg) (fun N => ?_)
    (tendsto_one_div_add_atTop_nhds_zero_nat (𝕜 := ℝ)))
  rw [Real.dist_eq, abs_sub_comm]
  refine (nila_bound N).trans ?_
  have hx : (1 : ℝ) ≤ (N : ℝ) + 1 := by
    have := (Nat.cast_nonneg N : (0 : ℝ) ≤ N)
    linarith
  apply one_div_le_one_div_of_le (by linarith)
  nlinarith

/-! ## `16/(1⁵+4) − 16/(3⁵+12) + ⋯` -/

/-- `16/(1⁵+4·1) − 16/(3⁵+4·3) + 16/(5⁵+4·5) − ⋯`, `N` terms. -/
noncomputable def fast (N : ℕ) : ℝ :=
  ∑ k ∈ range N, (-1 : ℝ) ^ k * 16 / ((2 * k + 1) ^ 5 + 4 * (2 * k + 1))

/-- The series is Mādhava's, corrected with `F₂`. -/
theorem fast_eq (N : ℕ) : fast N = 4 * corrected F2 N := by
  induction N with
  | zero => norm_num [fast, corrected, L, F2]
  | succ N ih =>
    have h := corrected_succ F2 N
    simp only [F2] at h
    push_cast at h
    have hd : (2 * (N : ℝ) + 1) ^ 5 + 4 * (2 * N + 1) =
        (2 * N + 1) * (4 * N ^ 2 + 1) * (4 * ((N : ℝ) + 1) ^ 2 + 1) := by
      ring
    have key : (-1 : ℝ) ^ N * 16 / ((2 * (N : ℝ) + 1) ^ 5 + 4 * (2 * N + 1)) =
        4 * ((-1) ^ N * (1 / (2 * (N : ℝ) + 1) - N / (4 * (N : ℝ) ^ 2 + 1) -
          ((N : ℝ) + 1) / (4 * ((N : ℝ) + 1) ^ 2 + 1))) := by
      rw [hd]
      field_simp
      ring
    unfold fast at ih ⊢
    rw [sum_range_succ]
    linear_combination ih + key - 4 * h

theorem fast_bound (N : ℕ) (hN : 1 ≤ N) : |π - fast N| ≤ 1 / (4 * (N : ℝ) ^ 4) := by
  have h := madhava_f2 N hN
  rw [fast_eq]
  have e : π - 4 * corrected F2 N = 4 * (π / 4 - corrected F2 N) := by ring
  have b : 1 / (4 * (N : ℝ) ^ 4) = 4 * (1 / (16 * (N : ℝ) ^ 4)) := by ring
  rw [e, abs_mul, abs_of_pos (by norm_num : (0 : ℝ) < 4), b]
  linarith

theorem fast_tendsto : Tendsto fast atTop (𝓝 π) := by
  refine tendsto_iff_dist_tendsto_zero.2 (squeeze_zero' (Eventually.of_forall fun _ => dist_nonneg)
    (eventually_atTop.2 ⟨1, fun N hN => ?_⟩) (tendsto_one_div_atTop_nhds_zero_nat (𝕜 := ℝ)))
  rw [Real.dist_eq, abs_sub_comm]
  refine (fast_bound N hN).trans ?_
  have hx : (1 : ℝ) ≤ N := by exact_mod_cast hN
  have h2 : (1 : ℝ) ≤ (N : ℝ) ^ 2 := by nlinarith
  have h4 : (N : ℝ) ^ 2 ≤ (N : ℝ) ^ 4 := by
    nlinarith [mul_le_mul_of_nonneg_left h2 (sq_nonneg (N : ℝ))]
  apply one_div_le_one_div_of_le (by linarith)
  nlinarith

end Madhava
