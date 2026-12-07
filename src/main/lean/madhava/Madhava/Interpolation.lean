import Mathlib

/-!
# Between the table entries: second-order interpolation

A sine table gives `sin x` only at multiples of a fixed step (for Mādhava's
table, 3°45′). For an arc `x + h` between the entries, the Kerala texts
correct the tabulated sine with the cosine and a second-order term:

    sin(x + h) ≈ sin x + h cos x − (h²/2) sin x
    cos(x + h) ≈ cos x − h sin x − (h²/2) cos x

These are the first three terms of what is now Taylor's series. The error
is at most `|h|³/4` when `|h| ≤ 1` (`sin_interp`, `cos_interp`): the addition
formula splits it into `sin x · (cos h − (1 − h²/2))` and
`cos x · (sin h − h)`, and Mathlib's bounds on `cos h` and `sin h` near `0`
bound both.

For the table, `h` is at most half a step, `π/96`, from the nearest entry.
Then the error is below `10⁻⁵` of the radius (`sin_interp_table`). With
Mādhava's radius of 3438 minutes, that is under 0.035 minutes of arc, about
two seconds.
-/

open Real

namespace Madhava

/-- **Second-order interpolation for the sine**, with its error. -/
theorem sin_interp (x h : ℝ) (hh : |h| ≤ 1) :
    |sin (x + h) - (sin x + h * cos x - h ^ 2 / 2 * sin x)| ≤ |h| ^ 3 / 4 := by
  have e : sin (x + h) - (sin x + h * cos x - h ^ 2 / 2 * sin x) =
      sin x * (cos h - (1 - h ^ 2 / 2)) + cos x * (sin h - (h - h ^ 3 / 6)) -
        cos x * h ^ 3 / 6 := by
    rw [sin_add]
    ring
  have b1 : |sin x * (cos h - (1 - h ^ 2 / 2))| ≤ |h| ^ 4 * (5 / 96) := by
    rw [abs_mul]
    exact (mul_le_of_le_one_left (abs_nonneg _) (abs_sin_le_one x)).trans (Real.cos_bound hh)
  have b2 : |cos x * (sin h - (h - h ^ 3 / 6))| ≤ |h| ^ 5 / 100 := by
    rw [abs_mul]
    exact (mul_le_of_le_one_left (abs_nonneg _) (abs_cos_le_one x)).trans (Real.sin_bound hh)
  have b3 : |cos x * h ^ 3 / 6| ≤ |h| ^ 3 / 6 := by
    rw [abs_div, abs_mul, abs_pow, abs_of_pos (by norm_num : (0 : ℝ) < 6)]
    exact div_le_div_of_nonneg_right
      (mul_le_of_le_one_left (by positivity) (abs_cos_le_one x)) (by norm_num)
  have h4 : |h| ^ 4 ≤ |h| ^ 3 := pow_le_pow_of_le_one (abs_nonneg _) hh (by norm_num)
  have h5 : |h| ^ 5 ≤ |h| ^ 3 := pow_le_pow_of_le_one (abs_nonneg _) hh (by norm_num)
  have h0 : 0 ≤ |h| ^ 3 := by positivity
  have c1 := abs_le.mp b1
  have c2 := abs_le.mp b2
  have c3 := abs_le.mp b3
  rw [e, abs_le]
  constructor <;> linarith [c1.1, c1.2, c2.1, c2.2, c3.1, c3.2]

/-- **Second-order interpolation for the cosine**, with its error. -/
theorem cos_interp (x h : ℝ) (hh : |h| ≤ 1) :
    |cos (x + h) - (cos x - h * sin x - h ^ 2 / 2 * cos x)| ≤ |h| ^ 3 / 4 := by
  have e : cos (x + h) - (cos x - h * sin x - h ^ 2 / 2 * cos x) =
      cos x * (cos h - (1 - h ^ 2 / 2)) - sin x * (sin h - (h - h ^ 3 / 6)) +
        sin x * h ^ 3 / 6 := by
    rw [cos_add]
    ring
  have b1 : |cos x * (cos h - (1 - h ^ 2 / 2))| ≤ |h| ^ 4 * (5 / 96) := by
    rw [abs_mul]
    exact (mul_le_of_le_one_left (abs_nonneg _) (abs_cos_le_one x)).trans (Real.cos_bound hh)
  have b2 : |sin x * (sin h - (h - h ^ 3 / 6))| ≤ |h| ^ 5 / 100 := by
    rw [abs_mul]
    exact (mul_le_of_le_one_left (abs_nonneg _) (abs_sin_le_one x)).trans (Real.sin_bound hh)
  have b3 : |sin x * h ^ 3 / 6| ≤ |h| ^ 3 / 6 := by
    rw [abs_div, abs_mul, abs_pow, abs_of_pos (by norm_num : (0 : ℝ) < 6)]
    exact div_le_div_of_nonneg_right
      (mul_le_of_le_one_left (by positivity) (abs_sin_le_one x)) (by norm_num)
  have h4 : |h| ^ 4 ≤ |h| ^ 3 := pow_le_pow_of_le_one (abs_nonneg _) hh (by norm_num)
  have h5 : |h| ^ 5 ≤ |h| ^ 3 := pow_le_pow_of_le_one (abs_nonneg _) hh (by norm_num)
  have h0 : 0 ≤ |h| ^ 3 := by positivity
  have c1 := abs_le.mp b1
  have c2 := abs_le.mp b2
  have c3 := abs_le.mp b3
  rw [e, abs_le]
  constructor <;> linarith [c1.1, c1.2, c2.1, c2.2, c3.1, c3.2]

/-- **Good enough for the table**: within half a step of 3°45′ (`|h| ≤ π/96`)
the error is below `10⁻⁵` of the radius. -/
theorem sin_interp_table (x h : ℝ) (hh : |h| ≤ π / 96) :
    |sin (x + h) - (sin x + h * cos x - h ^ 2 / 2 * sin x)| < 1 / 10 ^ 5 := by
  have hp : π / 96 < 315 / 9600 := by
    have h := pi_lt_d2
    have e : (3.15 : ℝ) = 315 / 100 := by norm_num
    rw [e] at h
    linarith
  have hh' : |h| ≤ 315 / 9600 := by linarith
  have h1 : |h| ≤ 1 := by linarith
  have h3 : |h| ^ 3 ≤ (315 / 9600 : ℝ) ^ 3 := pow_le_pow_left₀ (abs_nonneg _) hh' 3
  have := sin_interp x h h1
  have : (315 / 9600 : ℝ) ^ 3 / 4 < 1 / 10 ^ 5 := by norm_num
  linarith

end Madhava
