import Madhava.Pi

/-!
# Mādhava's correction terms

Stopping the series after `n` terms leaves an error of up to `1/(2n+1)`
(`pi_near_L`). Mādhava's remedy (*antya-saṃskāra*, the end correction) is to
add one more carefully chosen term, `(-1)^n · F(n)`, instead of the rest of
the series. Three successively better choices are known. The *Kriyākramakarī*
(Sarma's edition, pp. 379 and 390) and the *Yuktidīpikā* state `F₂` and
`F₃`; `F₁` is the natural first guess, included for the pattern:

    F₁(n) = 1/(4n),   F₂(n) = n/(4n² + 1),   F₃(n) = (n² + 1)/(4n³ + 5n).

The idea behind all three: the corrected sums `L n + (-1)^n F n` would be
*exactly* constant if `F k + F (k+1) = 1/(2k+1)` for every `k`. No simple `F`
achieves that, but these come closer and closer. The mismatch
`1/(2k+1) - F k - F (k+1)` turns out to have a constant numerator:

    F₁: −4 / ((2k+1)(4k)(4(k+1)))              ~ 1/k³
    F₂: +4 / ((2k+1)(4k²+1)(4(k+1)²+1))        ~ 1/k⁵
    F₃: −9 / ((2k+1)·k(4k²+5)·(k+1)(4(k+1)²+5)) ~ 1/k⁷

and the total error is at most the sum of the mismatches from `n` on.
`correction_bound` is that argument, for any `F`; the three instances give

    |π/4 − corrected F₁ n| ≤ 1/(16n²),
    |π/4 − corrected F₂ n| ≤ 1/(16n⁴),
    |π/4 − corrected F₃ n| ≤ 1/(16n⁶).

Each inequality between rational functions is reduced, with `k = m + 1`, to a
polynomial in `m` whose coefficients are all positive, which `positivity`
checks. (The polynomials were computed separately; Lean re-checks each one
with `ring`.)
-/

open Real Finset Filter
open scoped Topology

namespace Madhava

/-- The partial sum with Mādhava's end correction `F`. -/
noncomputable def corrected (F : ℕ → ℝ) (n : ℕ) : ℝ := L n + (-1) ^ n * F n

/-- One step of the corrected sums is the mismatch, with a sign. -/
theorem corrected_succ (F : ℕ → ℝ) (k : ℕ) :
    corrected F (k + 1) - corrected F k =
      (-1) ^ k * (1 / (2 * (k : ℝ) + 1) - F k - F (k + 1)) := by
  unfold corrected L
  rw [sum_range_succ]
  ring

/-- **The end-correction principle.** If the corrections tend to zero, and
from `n` on each mismatch is at most `g k - g (k+1)` for some nonnegative
`g`, then the corrected sum at `n` is within `g n` of `π/4`. -/
theorem correction_bound (F g : ℕ → ℝ) (n : ℕ) (hF : Tendsto F atTop (𝓝 0))
    (hg : ∀ k, 0 ≤ g k)
    (he : ∀ k, n ≤ k → |1 / (2 * (k : ℝ) + 1) - F k - F (k + 1)| ≤ g k - g (k + 1)) :
    |π / 4 - corrected F n| ≤ g n := by
  have tele : ∀ j : ℕ, |corrected F (n + j) - corrected F n| ≤ g n - g (n + j) := by
    intro j
    induction j with
    | zero => simp
    | succ j ih =>
      have step := corrected_succ F (n + j)
      have hb := he (n + j) (by omega)
      have habs : |(-1 : ℝ) ^ (n + j) *
            (1 / (2 * ((n + j : ℕ) : ℝ) + 1) - F (n + j) - F (n + j + 1))| =
          |1 / (2 * ((n + j : ℕ) : ℝ) + 1) - F (n + j) - F (n + j + 1)| := by
        rw [abs_mul, abs_pow, abs_neg, abs_one, one_pow, one_mul]
      have tri := abs_sub_le (corrected F (n + j + 1)) (corrected F (n + j)) (corrected F n)
      rw [step, habs] at tri
      rw [show n + (j + 1) = n + j + 1 by omega]
      linarith
  have hn : Tendsto (fun m => ‖F m‖) atTop (𝓝 0) := by simpa using hF.norm
  have h1 : Tendsto (fun m => (-1 : ℝ) ^ m * F m) atTop (𝓝 0) :=
    squeeze_zero_norm (fun m => by simp) hn
  have hC : Tendsto (fun m => corrected F m) atTop (𝓝 (π / 4)) := by
    have := madhava_pi.add h1
    rw [add_zero] at this
    exact this
  have hlim : Tendsto (fun m => |corrected F m - corrected F n|) atTop
      (𝓝 |π / 4 - corrected F n|) := (hC.sub_const _).abs
  refine le_of_tendsto hlim (eventually_atTop.2 ⟨n, fun m hm => ?_⟩)
  obtain ⟨j, rfl⟩ := Nat.exists_eq_add_of_le hm
  have := tele j
  have := hg (n + j)
  linarith

/-- A correction that is eventually between `0` and `1/k` tends to zero. -/
theorem tendsto_zero_of_le_inv (F : ℕ → ℝ)
    (h : ∀ m : ℕ, 0 ≤ F (m + 1) ∧ F (m + 1) ≤ 1 / ((m : ℝ) + 1)) :
    Tendsto F atTop (𝓝 0) := by
  refine squeeze_zero' (eventually_atTop.2 ⟨1, fun k hk => ?_⟩)
    (eventually_atTop.2 ⟨1, fun k hk => ?_⟩) tendsto_one_div_atTop_nhds_zero_nat
  · obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
    exact (h m).1
  · obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
    push_cast
    exact (h m).2

/-! ## F1(n) = 1/(4n) -/

noncomputable def F1 (n : ℕ) : ℝ := 1 / (4 * n)

theorem F1_tendsto : Tendsto F1 atTop (𝓝 0) := by
  refine tendsto_zero_of_le_inv F1 fun m => ⟨?_, ?_⟩
  · unfold F1; push_cast; positivity
  · unfold F1; push_cast
    rw [div_le_div_iff₀ (by positivity) (by positivity)]
    nlinarith

/-- The mismatch for `F1`, exactly. -/
theorem F1_mismatch (m : ℕ) :
    1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F1 (m + 1) - F1 (m + 1 + 1) = -(4 / ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1)) * (4 * ((m : ℝ) + 1 + 1)))) := by
  unfold F1
  push_cast
  field_simp
  ring

/-- The mismatch is at most `g k - g (k+1)` with `g k = 1/(16 k^2)`. -/
theorem F1_mismatch_le (m : ℕ) :
    |1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F1 (m + 1) - F1 (m + 1 + 1)| ≤
      1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 2) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 2) := by
  have e := F1_mismatch m
  have p : 1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 2) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 2) - 4 / ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1)) * (4 * ((m : ℝ) + 1 + 1))) =
      (32 + 48 * m + 16 * m ^ 2) / ((16 * ((m : ℝ) + 1) ^ 2 * ((m : ℝ) + 1 + 1) ^ 2) * ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1)) * (4 * ((m : ℝ) + 1 + 1)))) := by
    push_cast
    field_simp
    ring
  have hp : 0 ≤ (32 + 48 * m + 16 * m ^ 2) / ((16 * ((m : ℝ) + 1) ^ 2 * ((m : ℝ) + 1 + 1) ^ 2) * ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1)) * (4 * ((m : ℝ) + 1 + 1)))) := by positivity
  rw [e, abs_neg, abs_of_pos (by positivity)]
  linarith

/-- **Mādhava's correction `F1`**: the corrected sum is within `1/(16 n^2)` of `π/4`. -/
theorem madhava_f1 (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected F1 n| ≤ 1 / (16 * (n : ℝ) ^ 2) := by
  refine correction_bound F1 (fun k => 1 / (16 * (k : ℝ) ^ 2)) n F1_tendsto
    (fun k => by positivity) fun k hk => ?_
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  exact F1_mismatch_le m

/-! ## F2(n) = n/(4n² + 1) -/

noncomputable def F2 (n : ℕ) : ℝ := n / (4 * n ^ 2 + 1)

theorem F2_tendsto : Tendsto F2 atTop (𝓝 0) := by
  refine tendsto_zero_of_le_inv F2 fun m => ⟨?_, ?_⟩
  · unfold F2; push_cast; positivity
  · unfold F2; push_cast
    rw [div_le_div_iff₀ (by positivity) (by positivity)]
    nlinarith [sq_nonneg ((m : ℝ) + 1)]

/-- The mismatch for `F2`, exactly. -/
theorem F2_mismatch (m : ℕ) :
    1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F2 (m + 1) - F2 (m + 1 + 1) = 4 / ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 1)) := by
  unfold F2
  push_cast
  field_simp
  ring

/-- The mismatch is at most `g k - g (k+1)` with `g k = 1/(16 k^4)`. -/
theorem F2_mismatch_le (m : ℕ) :
    |1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F2 (m + 1) - F2 (m + 1 + 1)| ≤
      1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 4) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 4) := by
  have e := F2_mismatch m
  have p : 1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 4) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 4) - 4 / ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 1)) =
      (2801 + 13266 * m + 27822 * m ^ 2 + 33744 * m ^ 3 + 25928 * m ^ 4 + 12960 * m ^ 5 + 4128 * m ^ 6 + 768 * m ^ 7 + 64 * m ^ 8) / ((16 * ((m : ℝ) + 1) ^ 4 * ((m : ℝ) + 1 + 1) ^ 4) * ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 1))) := by
    push_cast
    field_simp
    ring
  have hp : 0 ≤ (2801 + 13266 * m + 27822 * m ^ 2 + 33744 * m ^ 3 + 25928 * m ^ 4 + 12960 * m ^ 5 + 4128 * m ^ 6 + 768 * m ^ 7 + 64 * m ^ 8) / ((16 * ((m : ℝ) + 1) ^ 4 * ((m : ℝ) + 1 + 1) ^ 4) * ((2 * ((m : ℝ) + 1) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 1))) := by positivity
  rw [e, abs_of_pos (by positivity)]
  linarith

/-- **Mādhava's correction `F2`**: the corrected sum is within `1/(16 n^4)` of `π/4`. -/
theorem madhava_f2 (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected F2 n| ≤ 1 / (16 * (n : ℝ) ^ 4) := by
  refine correction_bound F2 (fun k => 1 / (16 * (k : ℝ) ^ 4)) n F2_tendsto
    (fun k => by positivity) fun k hk => ?_
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  exact F2_mismatch_le m

/-! ## F3(n) = (n² + 1)/(4n³ + 5n) -/

noncomputable def F3 (n : ℕ) : ℝ := (n ^ 2 + 1) / (4 * n ^ 3 + 5 * n)

theorem F3_tendsto : Tendsto F3 atTop (𝓝 0) := by
  refine tendsto_zero_of_le_inv F3 fun m => ⟨?_, ?_⟩
  · unfold F3; push_cast; positivity
  · unfold F3; push_cast
    rw [div_le_div_iff₀ (by positivity) (by positivity)]
    nlinarith [pow_pos (show (0 : ℝ) < (m : ℝ) + 1 by positivity) 3]

/-- The mismatch for `F3`, exactly. -/
theorem F3_mismatch (m : ℕ) :
    1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F3 (m + 1) - F3 (m + 1 + 1) = -(9 / ((2 * ((m : ℝ) + 1) + 1) * (((m : ℝ) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 5)) * (((m : ℝ) + 1 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 5)))) := by
  unfold F3
  push_cast
  field_simp
  ring

/-- The mismatch is at most `g k - g (k+1)` with `g k = 1/(16 k^6)`. -/
theorem F3_mismatch_le (m : ℕ) :
    |1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - F3 (m + 1) - F3 (m + 1 + 1)| ≤
      1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 6) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 6) := by
  have e := F3_mismatch m
  have p : 1 / (16 * ((m + 1 : ℕ) : ℝ) ^ 6) - 1 / (16 * ((m + 1 + 1 : ℕ) : ℝ) ^ 6) - 9 / ((2 * ((m : ℝ) + 1) + 1) * (((m : ℝ) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 5)) * (((m : ℝ) + 1 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 5))) =
      (62226 + 400707 * m + 1178091 * m ^ 2 + 2091033 * m ^ 3 + 2494731 * m ^ 4 + 2107359 * m ^ 5 + 1293439 * m ^ 6 + 582960 * m ^ 7 + 192868 * m ^ 8 + 46320 * m ^ 9 + 7840 * m ^ 10 + 864 * m ^ 11 + 48 * m ^ 12) / ((16 * ((m : ℝ) + 1) ^ 6 * ((m : ℝ) + 1 + 1) ^ 6) * ((2 * ((m : ℝ) + 1) + 1) * (((m : ℝ) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 5)) * (((m : ℝ) + 1 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 5)))) := by
    push_cast
    field_simp
    ring
  have hp : 0 ≤ (62226 + 400707 * m + 1178091 * m ^ 2 + 2091033 * m ^ 3 + 2494731 * m ^ 4 + 2107359 * m ^ 5 + 1293439 * m ^ 6 + 582960 * m ^ 7 + 192868 * m ^ 8 + 46320 * m ^ 9 + 7840 * m ^ 10 + 864 * m ^ 11 + 48 * m ^ 12) / ((16 * ((m : ℝ) + 1) ^ 6 * ((m : ℝ) + 1 + 1) ^ 6) * ((2 * ((m : ℝ) + 1) + 1) * (((m : ℝ) + 1) * (4 * ((m : ℝ) + 1) ^ 2 + 5)) * (((m : ℝ) + 1 + 1) * (4 * ((m : ℝ) + 1 + 1) ^ 2 + 5)))) := by positivity
  rw [e, abs_neg, abs_of_pos (by positivity)]
  linarith

/-- **Mādhava's correction `F3`**: the corrected sum is within `1/(16 n^6)` of `π/4`. -/
theorem madhava_f3 (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected F3 n| ≤ 1 / (16 * (n : ℝ) ^ 6) := by
  refine correction_bound F3 (fun k => 1 / (16 * (k : ℝ) ^ 6)) n F3_tendsto
    (fun k => by positivity) fun k hk => ?_
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  exact F3_mismatch_le m

end Madhava
