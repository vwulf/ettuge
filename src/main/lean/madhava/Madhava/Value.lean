import Mathlib

/-!
# Mādhava's value of π

Śaṅkara Vāriyar's *Kriyākramakarī* quotes Mādhava: when the diameter of a
circle is nine *nikharva* (`9 · 10^11`), the circumference is
`2,827,433,388,233`. So `π ≈ 2827433388233 / 900000000000 = 3.14159265359…`.

The verse (Sarma's edition, 1975, p. 377) writes the number in word-numerals
(*bhūtasaṅkhyā*): *vibudha-netra-gajāhi-hutāśana-tri-guṇa-veda-bha-vāraṇa-
bāhavaḥ*, that is 33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2, read from the units
place up. `bhuta` decodes such a list and `madhava_words` checks it.

Then we check the claim usually made for the value: it is π correct to 11
decimal places, that is, within half a unit in the eleventh place. The same
page quotes 355/113 and 104348/33215; they are checked too, for comparison.
Mathlib's 20-digit bounds on π settle all of it.
-/

open Real

namespace Madhava

/-- Decode word-numerals: the first word is the lowest place. A word may
stand for a number of several digits (*vibudha*, the gods, is 33). -/
def bhuta : List ℕ → ℕ
  | [] => 0
  | w :: ws => w + 10 ^ (Nat.toDigits 10 w).length * bhuta ws

/-- *vibudha netra gaja ahi hutāśana tri guṇa veda bha vāraṇa bāhu*. -/
theorem madhava_words :
    bhuta [33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2] = 2827433388233 := by decide

/-- *śara iṣu agni* / *rāma indu rūpa*: 355 / 113. -/
theorem words_355 : bhuta [5, 5, 3] = 355 ∧ bhuta [3, 1, 1] = 113 := by decide

/-- *nāga veda vahni abdhi kha indu* / *tithi aśvi vibudha*: 104348 / 33215. -/
theorem words_104348 :
    bhuta [8, 4, 3, 4, 0, 1] = 104348 ∧ bhuta [15, 2, 33] = 33215 := by decide

/-- Mādhava's circumference for a diameter of nine *nikharva*, as a ratio. -/
noncomputable def madhavaPi : ℝ := 2827433388233 / 900000000000

/-- **Correct to 11 decimal places**: within `0.5 · 10⁻¹¹` of π. -/
theorem madhavaPi_eleven_places : |π - madhavaPi| < 1 / (2 * 10 ^ 11) := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  unfold madhavaPi
  rw [abs_sub_lt_iff]
  constructor <;> norm_num at h1 h2 ⊢ <;> linarith

/-- The verse's number, divided by nine *nikharva*, is `madhavaPi`. -/
theorem madhavaPi_words :
    madhavaPi = (bhuta [33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2] : ℝ) / (9 * 10 ^ 11) := by
  rw [madhava_words, madhavaPi]
  norm_num

/-- …but not to 12: it is off by more than `10⁻¹²`. -/
theorem madhavaPi_not_twelve : 1 / 10 ^ 12 < |π - madhavaPi| := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  unfold madhavaPi
  rw [lt_abs]
  right
  norm_num at h1 h2 ⊢
  linarith

/-- The variant of *Līlāvatī* 199 quoted on the same page: 355/113. -/
theorem pi_355 : |π - 355 / 113| < 3 / 10 ^ 7 := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  rw [abs_sub_lt_iff]
  constructor <;> norm_num at h1 h2 ⊢ <;> linarith

/-- The value "others" recite as finer still: 104348/33215. It is good to ten
places, but Mādhava's is better. -/
theorem pi_104348 : |π - 104348 / 33215| < 4 / 10 ^ 10 := by
  have h1 := pi_gt_d20
  have h2 := pi_lt_d20
  rw [abs_sub_lt_iff]
  constructor <;> norm_num at h1 h2 ⊢ <;> linarith

end Madhava
