import Madhava.Correction

/-!
# Powell's π paradox

Add up a million terms of Mādhava's series and multiply by 4:

    π       = 3.14159 2 65358979323 846 2643383279 5028 84197169399 3751 0582097494…
    4·L 10⁶ = 3.14159 1 65358979323 871 2643383279 1903 84197170352 5001 0581556478…

The sum is wrong in the 6th decimal place, as expected for a series whose
error is about the size of the next term, but then it agrees with π again for
long runs of digits, disagreeing only in short bursts. Martin Powell noticed
this in 1983. The explanation is the expansion of the error in powers of
`1/n`, whose coefficients are the Euler numbers 1, 1, 5, 61, 1385, …:

    π - 4·L n = (-1)^n (1/n - 1/(4n³) + 5/(16n⁵) - 61/(64n⁷) + ⋯)

For `n = 10⁶` the terms are `10⁻⁶`, `2.5·10⁻¹⁹`, `3.125·10⁻³¹`,
`9.53125·10⁻⁴³`: each one disturbs only the few digits where it sits, and
the digits between are untouched. (Borwein, Borwein and Dilcher, *Pi, Euler
numbers, and asymptotic expansions*, 1989.)

Read as π/4, the first term is exactly Mādhava's first end correction
`F₁(n) = 1/(4n)`. Here the four-term expansion is used as an end correction
in its own right, `FE`, and `correction_bound` (from `Madhava.Correction`)
gives an error of at most `1/(2n⁸)`. For a million terms that is `2·10⁻⁴⁸`
in π: every digit of the paradox up to the 47th decimal place is accounted
for (`powell_million`).

As in `Madhava.Correction`, each inequality between rational functions comes
with a polynomial certificate (computed outside Lean, checked inside with
`ring`) whose coefficients are all positive, so `positivity` finishes it.
-/

open Real Finset Filter
open scoped Topology

namespace Madhava

/-- Four terms of the Euler-number expansion, as one fraction:
`1/(4n) - 1/(16n³) + 5/(64n⁵) - 61/(256n⁷)`. -/
noncomputable def FE (n : ℕ) : ℝ :=
  (64 * (n : ℝ) ^ 6 - 16 * (n : ℝ) ^ 4 + 20 * (n : ℝ) ^ 2 - 61) / (256 * (n : ℝ) ^ 7)

theorem FE_eq (n : ℕ) (hn : 1 ≤ n) :
    FE n = 1 / (4 * n) - 1 / (16 * (n : ℝ) ^ 3) + 5 / (64 * (n : ℝ) ^ 5) -
      61 / (256 * (n : ℝ) ^ 7) := by
  have : (n : ℝ) ≠ 0 := by positivity
  unfold FE
  field_simp
  ring

theorem FE_tendsto : Tendsto FE atTop (𝓝 0) := by
  refine tendsto_zero_of_le_inv FE fun m => ⟨?_, ?_⟩
  · unfold FE
    push_cast
    rw [show 64 * ((m : ℝ) + 1) ^ 6 - 16 * ((m : ℝ) + 1) ^ 4 + 20 * ((m : ℝ) + 1) ^ 2 - 61 =
      7 + 360 * m + 884 * m ^ 2 + 1216 * m ^ 3 + 944 * m ^ 4 + 384 * m ^ 5 + 64 * m ^ 6 by ring]
    positivity
  · unfold FE
    push_cast
    rw [div_le_div_iff₀ (by positivity) (by positivity)]
    have h : 1 * (256 * ((m : ℝ) + 1) ^ 7) - (64 * ((m : ℝ) + 1) ^ 6 - 16 * ((m : ℝ) + 1) ^ 4 + 20 * ((m : ℝ) + 1) ^ 2 - 61) * ((m : ℝ) + 1) =
        ((m : ℝ) + 1) * (249 + 1176 * m + 2956 * m ^ 2 + 3904 * m ^ 3 + 2896 * m ^ 4 + 1152 * m ^ 5 + 192 * m ^ 6) := by ring
    have hr : 0 ≤ ((m : ℝ) + 1) * (249 + 1176 * m + 2956 * m ^ 2 + 3904 * m ^ 3 + 2896 * m ^ 4 + 1152 * m ^ 5 + 192 * m ^ 6) := by positivity
    linarith

/-- The mismatch of the four-term correction, exactly: positive, about `2.7/k⁹`. -/
theorem FE_mismatch (m : ℕ) :
    1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - FE (m + 1) - FE (m + 1 + 1) =
      (15616 + 140544 * ((m : ℝ) + 1) + 541440 * ((m : ℝ) + 1) ^ 2 + 1156352 * ((m : ℝ) + 1) ^ 3 + 1464576 * ((m : ℝ) + 1) ^ 4 + 1063680 * ((m : ℝ) + 1) ^ 5 + 354560 * ((m : ℝ) + 1) ^ 6) / ((2 * ((m : ℝ) + 1) + 1) * (256 * ((m : ℝ) + 1) ^ 7) * (256 * ((m : ℝ) + 1 + 1) ^ 7)) := by
  unfold FE
  push_cast
  field_simp
  ring

theorem FE_mismatch_le (m : ℕ) :
    |1 / (2 * ((m + 1 : ℕ) : ℝ) + 1) - FE (m + 1) - FE (m + 1 + 1)| ≤
      1 / (2 * ((m + 1 : ℕ) : ℝ) ^ 8) - 1 / (2 * ((m + 1 + 1 : ℕ) : ℝ) ^ 8) := by
  have e := FE_mismatch m
  have p : 1 / (2 * ((m + 1 : ℕ) : ℝ) ^ 8) - 1 / (2 * ((m + 1 + 1 : ℕ) : ℝ) ^ 8) -
      (15616 + 140544 * ((m : ℝ) + 1) + 541440 * ((m : ℝ) + 1) ^ 2 + 1156352 * ((m : ℝ) + 1) ^ 3 + 1464576 * ((m : ℝ) + 1) ^ 4 + 1063680 * ((m : ℝ) + 1) ^ 5 + 354560 * ((m : ℝ) + 1) ^ 6) / ((2 * ((m : ℝ) + 1) + 1) * (256 * ((m : ℝ) + 1) ^ 7) * (256 * ((m : ℝ) + 1 + 1) ^ 7)) =
      (3992059904 + 58911227904 * m + 412722921472 * m ^ 2 + 1826380185600 * m ^ 3 + 5729775828992 * m ^ 4 + 13558683746304 * m ^ 5 + 25138253307904 * m ^ 6 + 37442358263808 * m ^ 7 + 45575375811072 * m ^ 8 + 45872048921088 * m ^ 9 + 38479960428032 * m ^ 10 + 27030970851840 * m ^ 11 + 15934319707648 * m ^ 12 + 7878448931328 * m ^ 13 + 3256878445056 * m ^ 14 + 1118606416896 * m ^ 15 + 315946393088 * m ^ 16 + 72243906048 * m ^ 17 + 13059600896 * m ^ 18 + 1798771200 * m ^ 19 + 177580544 * m ^ 20 + 11202048 * m ^ 21 + 339456 * m ^ 22) / ((2 * ((m : ℝ) + 1) ^ 8 * ((m : ℝ) + 1 + 1) ^ 8) * ((2 * ((m : ℝ) + 1) + 1) * (256 * ((m : ℝ) + 1) ^ 7) * (256 * ((m : ℝ) + 1 + 1) ^ 7))) := by
    push_cast
    field_simp
    ring
  have hp : 0 ≤ (3992059904 + 58911227904 * m + 412722921472 * m ^ 2 + 1826380185600 * m ^ 3 + 5729775828992 * m ^ 4 + 13558683746304 * m ^ 5 + 25138253307904 * m ^ 6 + 37442358263808 * m ^ 7 + 45575375811072 * m ^ 8 + 45872048921088 * m ^ 9 + 38479960428032 * m ^ 10 + 27030970851840 * m ^ 11 + 15934319707648 * m ^ 12 + 7878448931328 * m ^ 13 + 3256878445056 * m ^ 14 + 1118606416896 * m ^ 15 + 315946393088 * m ^ 16 + 72243906048 * m ^ 17 + 13059600896 * m ^ 18 + 1798771200 * m ^ 19 + 177580544 * m ^ 20 + 11202048 * m ^ 21 + 339456 * m ^ 22) / ((2 * ((m : ℝ) + 1) ^ 8 * ((m : ℝ) + 1 + 1) ^ 8) * ((2 * ((m : ℝ) + 1) + 1) * (256 * ((m : ℝ) + 1) ^ 7) * (256 * ((m : ℝ) + 1 + 1) ^ 7))) := by positivity
  rw [e, abs_of_pos (by positivity)]
  linarith

/-- **Four Euler terms as an end correction**: within `1/(2n⁸)` of `π/4`. -/
theorem powell_bound (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected FE n| ≤ 1 / (2 * (n : ℝ) ^ 8) := by
  refine correction_bound FE (fun k => 1 / (2 * (k : ℝ) ^ 8)) n FE_tendsto
    (fun k => by positivity) fun k hk => ?_
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  exact FE_mismatch_le m

/-- **Powell's paradox, explained.** After a million terms,
`4·L = π - 10⁻⁶ + 2.5·10⁻¹⁹ - 3.125·10⁻³¹ + 9.53125·10⁻⁴³`, to within
`2·10⁻⁴⁸`. -/
theorem powell_million :
    |π - 4 * L 1000000 -
        (1 / 10 ^ 6 - 1 / (4 * 10 ^ 18) + 5 / (16 * 10 ^ 30) - 61 / (64 * 10 ^ 42))| ≤
      2 / 10 ^ 48 := by
  have h := powell_bound 1000000 (by norm_num)
  unfold corrected at h
  rw [Even.neg_one_pow ⟨500000, by norm_num⟩, one_mul] at h
  have e : 4 * FE 1000000 =
      1 / 10 ^ 6 - 1 / (4 * 10 ^ 18) + 5 / (16 * 10 ^ 30) - 61 / (64 * 10 ^ 42) := by
    unfold FE
    norm_num
  rw [← e]
  have r : π - 4 * L 1000000 - 4 * FE 1000000 = 4 * (π / 4 - (L 1000000 + FE 1000000)) := by
    ring
  rw [r, abs_mul, abs_of_pos (by norm_num : (0 : ℝ) < 4)]
  have b : 4 * (1 / (2 * ((1000000 : ℕ) : ℝ) ^ 8)) = 2 / 10 ^ 48 := by norm_num
  rw [← b]
  exact mul_le_mul_of_nonneg_left h (by norm_num)

end Madhava
