import Mathlib

/-!
# Mādhava's value of π

Śaṅkara Vāriyar's *Kriyākramakarī* quotes Mādhava: when the diameter of a
circle is nine *nikharva* (`9 · 10^11`), the circumference is
`2,827,433,388,233`. So `π ≈ 2827433388233 / 900000000000 = 3.14159265359…`.

The number itself is encoded in the verse as word-numerals (*bhūtasaṅkhyā*),
which are still to be added to the article. Here we check the claim usually
made for it: it is π correct to 11 decimal places, that is, within half a
unit in the eleventh place. Mathlib's 20-digit bounds on π settle it.
-/

open Real

namespace Madhava

/-- Mādhava's circumference for a diameter of nine *nikharva*, as a ratio. -/
noncomputable def madhavaPi : ℝ := 2827433388233 / 900000000000

/-- **Correct to 11 decimal places**: within `0.5 · 10⁻¹¹` of π. -/
theorem madhavaPi_eleven_places : |π - madhavaPi| < 1 / (2 * 10 ^ 11) := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  unfold madhavaPi
  rw [abs_sub_lt_iff]
  constructor <;> norm_num at h1 h2 ⊢ <;> linarith

/-- …but not to 12: it is off by more than `10⁻¹²`. -/
theorem madhavaPi_not_twelve : 1 / 10 ^ 12 < |π - madhavaPi| := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  unfold madhavaPi
  rw [lt_abs]
  right
  norm_num at h1 h2 ⊢
  linarith

end Madhava
