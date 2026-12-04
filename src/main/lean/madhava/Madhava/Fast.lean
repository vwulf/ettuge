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

/-! ### The half-last-term series, with its own end correction

The verse *dvyādi-yujāṃ kṛtayo vyekā hārāḥ …* ends: *ante 'ntyordhva-gataujakṛtir
dvi-sahitā harasyārdham*, "at the end, the square of the odd number above
the last, plus two, is half the divisor". Stopping after `n` terms, the odd
number above the last even `2n` is `2n + 1`. So the correction, for `π/4`,
is `1/(2((2n+1)² + 2))`.

This is again a corrected sum, one term further on, with the correction
`FH k = (2k² − 3k + 2)/((2k − 1)(4k² − 4k + 3))`: `halfC_eq`. Its mismatch is
exactly `−12/((4k² − 1)(16k⁴ + 8k² + 9))`, so the telescoping proof gives an
error below `1/(n+1)⁵` for π (`halfC_bound`). The true error is smaller
still, about `1/(10n⁶)`, as good as `F₃`.
-/

/-- The correction hidden in the half-last-term rule with its end term. -/
noncomputable def FH (n : ℕ) : ℝ :=
  (2 * n ^ 2 - 3 * n + 2) / ((2 * n - 1) * (4 * n ^ 2 - 4 * n + 3))

theorem FH_succ (m : ℕ) :
    FH (m + 1) = (2 * (m : ℝ) ^ 2 + m + 1) / ((2 * m + 1) * (4 * m ^ 2 + 4 * m + 3)) := by
  unfold FH
  push_cast
  congr 1 <;> ring

theorem FH_tendsto : Tendsto FH atTop (𝓝 0) := by
  refine tendsto_zero_of_le_inv FH fun m => ⟨?_, ?_⟩
  · rw [FH_succ]; positivity
  · rw [FH_succ, div_le_div_iff₀ (by positivity) (by positivity)]
    have hm : (0 : ℝ) ≤ m := Nat.cast_nonneg m
    nlinarith [mul_nonneg hm hm, mul_nonneg (mul_nonneg hm hm) hm]

/-- The mismatch for `FH`, exactly. -/
theorem FH_mismatch (m : ℕ) :
    1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - FH (m + 1) - FH (m + 1 + 1) =
      -(12 / ((2 * (m : ℝ) + 1) * (2 * m + 3) * (4 * m ^ 2 + 4 * m + 3) *
        (4 * m ^ 2 + 12 * m + 11))) := by
  rw [FH_succ, FH_succ]
  push_cast
  field_simp
  ring

/-- The mismatch is at most `g k - g (k+1)` with `g k = 1/(4 k^5)`. -/
theorem FH_mismatch_le (m : ℕ) :
    |1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - FH (m + 1) - FH (m + 1 + 1)| ≤
      1 / (4 * ((m + 1 : ℕ) : ℝ) ^ 5) - 1 / (4 * ((m + 1 + 1 : ℕ) : ℝ) ^ 5) := by
  have e := FH_mismatch m
  have p : 1 / (4 * ((m + 1 : ℕ) : ℝ) ^ 5) - 1 / (4 * ((m + 1 + 1 : ℕ) : ℝ) ^ 5) -
      12 / ((2 * (m : ℝ) + 1) * (2 * m + 3) * (4 * m ^ 2 + 4 * m + 3) * (4 * m ^ 2 + 12 * m + 11)) =
      (1533 + 11529 * m + 39934 * m ^ 2 + 86334 * m ^ 3 + 127991 * m ^ 4 + 133440 * m ^ 5 +
        97564 * m ^ 6 + 48960 * m ^ 7 + 16080 * m ^ 8 + 3120 * m ^ 9 + 272 * m ^ 10) /
      ((4 * ((m : ℝ) + 1) ^ 5 * ((m : ℝ) + 1 + 1) ^ 5) *
        ((2 * (m : ℝ) + 1) * (2 * m + 3) * (4 * m ^ 2 + 4 * m + 3) * (4 * m ^ 2 + 12 * m + 11))) := by
    push_cast
    field_simp
    ring
  have hp : 0 ≤ (1533 + 11529 * m + 39934 * m ^ 2 + 86334 * m ^ 3 + 127991 * m ^ 4 + 133440 * m ^ 5 +
        97564 * m ^ 6 + 48960 * m ^ 7 + 16080 * m ^ 8 + 3120 * m ^ 9 + 272 * m ^ 10) /
      ((4 * ((m : ℝ) + 1) ^ 5 * ((m : ℝ) + 1 + 1) ^ 5) *
        ((2 * (m : ℝ) + 1) * (2 * m + 3) * (4 * m ^ 2 + 4 * m + 3) * (4 * m ^ 2 + 12 * m + 11))) := by
    positivity
  rw [e, abs_neg, abs_of_pos (by positivity)]
  linarith

theorem madhava_fh (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected FH n| ≤ 1 / (4 * (n : ℝ) ^ 5) := by
  refine correction_bound FH (fun k => 1 / (4 * (k : ℝ) ^ 5)) n FH_tendsto
    (fun k => by positivity) fun k hk => ?_
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  exact FH_mismatch_le m

/-- The half-last-term series after `n` terms, with the verse's end term. -/
noncomputable def halfC (n : ℕ) : ℝ :=
  half n + (-1) ^ n / (2 * ((2 * (n : ℝ) + 1) ^ 2 + 2))

theorem halfC_eq (n : ℕ) : halfC n = corrected FH (n + 1) := by
  unfold halfC corrected
  rw [half_eq, L_succ, FH_succ, pow_succ (-1 : ℝ) n]
  field_simp
  ring

/-- Four times it is within `1/(n+1)⁵` of π. -/
theorem halfC_bound (n : ℕ) : |π - 4 * halfC n| ≤ 1 / ((n : ℝ) + 1) ^ 5 := by
  have h := madhava_fh (n + 1) (by omega)
  push_cast at h
  rw [halfC_eq]
  have e : π - 4 * corrected FH (n + 1) = 4 * (π / 4 - corrected FH (n + 1)) := by ring
  have b : 1 / ((n : ℝ) + 1) ^ 5 = 4 * (1 / (4 * ((n : ℝ) + 1) ^ 5)) := by
    field_simp <;> ring
  rw [e, abs_mul, abs_of_pos (by norm_num : (0 : ℝ) < 4), b]
  linarith

/-! ### *athavā*: eight times the diameter

> *dvyādeś caturādeś vā catur-adhikānāṃ nireka-vargāś cet /*
> *hāraḥ kuñjara-guṇito viṣkambhaḥ sva-mati-kalpito bhājyaḥ /*
> *phala-yutir ekatra vṛtir bhājya-dalaṃ phala-vihīnam anyatra //*

"If the divisors are the squares, less one, of the numbers going up by four
from two, or from four, the dividend is the diameter of one's choice times
the elephant (*kuñjara*, 8). In one case the sum of the results is the
circumference; in the other, half the dividend less the results."

Both pair up consecutive terms of Mādhava's series:
`1/(4j+1) − 1/(4j+3) = 2/((4j+2)² − 1)` and
`1/(4j+3) − 1/(4j+5) = 2/((4j+4)² − 1)`. All terms are positive.
-/

/-- `8/(2²−1) + 8/(6²−1) + 8/(10²−1) + ⋯`, `N` terms. -/
noncomputable def kunjaraA (N : ℕ) : ℝ := ∑ j ∈ range N, 8 / ((4 * (j : ℝ) + 2) ^ 2 - 1)

/-- `4 − 8/(4²−1) − 8/(8²−1) − ⋯`, `N` terms: half of 8 less the results. -/
noncomputable def kunjaraB (N : ℕ) : ℝ := 4 - ∑ j ∈ range N, 8 / ((4 * (j : ℝ) + 4) ^ 2 - 1)

theorem neg_one_pow_two_mul (N : ℕ) : (-1 : ℝ) ^ (2 * N) = 1 := by
  rw [pow_mul]; norm_num

theorem kunjaraA_eq (N : ℕ) : kunjaraA N = 4 * L (2 * N) := by
  induction N with
  | zero => norm_num [kunjaraA, L]
  | succ N ih =>
    have key : 8 / ((4 * (N : ℝ) + 2) ^ 2 - 1) =
        4 * ((-1) ^ (2 * N) / (2 * ((2 * N : ℕ) : ℝ) + 1) +
          (-1) ^ (2 * N + 1) / (2 * ((2 * N + 1 : ℕ) : ℝ) + 1)) := by
      have hd : (4 * (N : ℝ) + 2) ^ 2 - 1 = (4 * N + 1) * (4 * N + 3) := by ring
      rw [hd, pow_succ (-1 : ℝ) (2 * N), neg_one_pow_two_mul]
      push_cast
      field_simp
      ring
    unfold kunjaraA at ih ⊢
    rw [sum_range_succ, show 2 * (N + 1) = 2 * N + 1 + 1 by ring, L_succ (2 * N + 1),
      L_succ (2 * N)]
    linear_combination ih + key

theorem kunjaraB_eq (N : ℕ) : kunjaraB N = 4 * L (2 * N + 1) := by
  induction N with
  | zero => norm_num [kunjaraB, L]
  | succ N ih =>
    have key : 8 / ((4 * (N : ℝ) + 4) ^ 2 - 1) =
        -4 * ((-1) ^ (2 * N + 1) / (2 * ((2 * N + 1 : ℕ) : ℝ) + 1) +
          (-1) ^ (2 * N + 1 + 1) / (2 * ((2 * N + 1 + 1 : ℕ) : ℝ) + 1)) := by
      have hd : (4 * (N : ℝ) + 4) ^ 2 - 1 = (4 * N + 3) * (4 * N + 5) := by ring
      rw [hd, pow_succ (-1 : ℝ) (2 * N + 1), pow_succ (-1 : ℝ) (2 * N), neg_one_pow_two_mul]
      push_cast
      field_simp
      ring
    unfold kunjaraB at ih ⊢
    rw [sum_range_succ, show 2 * (N + 1) + 1 = 2 * N + 1 + 1 + 1 by ring,
      L_succ (2 * N + 1 + 1), L_succ (2 * N + 1)]
    linear_combination ih - key

theorem kunjaraA_bound (N : ℕ) : |π - kunjaraA N| ≤ 4 / (4 * (N : ℝ) + 1) := by
  have h := pi_near_L (2 * N)
  push_cast at h
  have e : 4 / (4 * (N : ℝ) + 1) = 4 * (1 / (2 * (2 * (N : ℝ)) + 1)) := by
    field_simp <;> ring
  rw [kunjaraA_eq, e, abs_le]
  constructor <;> linarith [h.1, h.2]

theorem kunjaraB_bound (N : ℕ) : |π - kunjaraB N| ≤ 4 / (4 * (N : ℝ) + 3) := by
  have h := pi_near_L (2 * N + 1)
  push_cast at h
  have e : 4 / (4 * (N : ℝ) + 3) = 4 * (1 / (2 * (2 * (N : ℝ) + 1) + 1)) := by
    field_simp <;> ring
  rw [kunjaraB_eq, e, abs_le]
  constructor <;> linarith [h.1, h.2]

/-- The bound `c/(4N + c')` is below `4/(N+1)`, which tends to zero. -/
theorem tendsto_of_bound (f : ℕ → ℝ) (c : ℝ) (hc : 1 ≤ c)
    (h : ∀ N, |π - f N| ≤ 4 / (4 * (N : ℝ) + c)) : Tendsto f atTop (𝓝 π) := by
  have h0 : Tendsto (fun N : ℕ => 4 * (1 / ((N : ℝ) + 1))) atTop (𝓝 0) := by
    simpa using (tendsto_one_div_add_atTop_nhds_zero_nat (𝕜 := ℝ)).const_mul 4
  refine tendsto_iff_dist_tendsto_zero.2 (squeeze_zero (fun _ => dist_nonneg) (fun N => ?_) h0)
  rw [Real.dist_eq, abs_sub_comm]
  refine (h N).trans ?_
  have hN : (0 : ℝ) ≤ N := Nat.cast_nonneg N
  rw [mul_one_div, div_le_div_iff₀ (by linarith) (by linarith)]
  nlinarith

theorem kunjaraA_tendsto : Tendsto kunjaraA atTop (𝓝 π) :=
  tendsto_of_bound kunjaraA 1 le_rfl kunjaraA_bound

theorem kunjaraB_tendsto : Tendsto kunjaraB atTop (𝓝 π) :=
  tendsto_of_bound kunjaraB 3 (by norm_num) kunjaraB_bound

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
