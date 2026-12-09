import Madhava.Arctan

/-!
# The arc from its sine

The arctangent rule of `Arctan` is stated in the *Kriyākramakarī* (Sarma's
edition, pp. 385–386) with the sine and cosine of the arc, not its tangent:

    iṣṭa-jyā-tri-jyayor ghātāt koṭy-āptaṃ prathamaṃ phalam /
    jyā-vargaṃ guṇakaṃ kṛtvā koṭi-vargaṃ ca hārakam // 1 //

"the desired sine times the radius, divided by the cosine, is the first
result; make the square of the sine the multiplier and the square of the
cosine the divisor". The results are divided by `1, 3, 5, …` and added and
subtracted in turn. In modern terms, with radius 1, sine `s` and cosine
`√(1 − s²)`:

    arc = t − t³/3 + t⁵/5 − ⋯,     t = s/√(1 − s²).

So the rule gives the arc from its sine, `arcsin s`, through `arctan` of the
tangent `s/√(1 − s²)` (`madhava_arcsin`). The series converges when that
tangent is at most 1, that is, when the sine is at most the cosine, `s² ≤ 1/2`:
arcs up to an eighth of the circle. Verse 3 says as much: *doḥ-koṭyor alpam
eveṣṭaṃ kalpanīyam*, "take the smaller of the sine and the cosine as the
desired one", for otherwise (verse 4) the results never come to an end. For a
larger arc, the rule applied to the complementary arc, with sine and cosine
exchanged, gives the rest (`madhava_arcsin_swap`).

At `s = 1/2` the tangent is `1/√3` (`tanOf_half`), and the rule becomes the
√12 series for π of `Arctan`.
-/

open Real Filter
open scoped Topology

namespace Madhava

/-- The tangent from the sine: sine over cosine, `s/√(1 − s²)`. -/
noncomputable def tanOf (s : ℝ) : ℝ := s / √(1 - s ^ 2)

/-- The cotangent from the sine: cosine over sine, `√(1 − s²)/s`. -/
noncomputable def cotOf (s : ℝ) : ℝ := √(1 - s ^ 2) / s

/-- The arc whose sine is `s` is the arc whose tangent is `tanOf s`. -/
theorem arcsin_eq_arctan_tanOf {s : ℝ} (h : s ^ 2 ≤ 1 / 2) : arcsin s = arctan (tanOf s) := by
  apply arcsin_eq_arctan
  constructor <;> nlinarith

/-- When the sine is at most the cosine, the tangent is at most 1. -/
theorem abs_tanOf_le {s : ℝ} (h : s ^ 2 ≤ 1 / 2) : |tanOf s| ≤ 1 := by
  have hc : 0 < √(1 - s ^ 2) := Real.sqrt_pos.2 (by linarith)
  unfold tanOf
  rw [abs_div, abs_of_pos hc, div_le_one hc]
  exact Real.abs_le_sqrt (by linarith)

/-- **The arc from its sine, with the remainder**: for `s² ≤ 1/2`,
`|arcsin s − T_N(t)| ≤ |t|^(2N+1)/(2N+1)` with `t = s/√(1 − s²)`. -/
theorem madhava_arcsin_bound (s : ℝ) (h : s ^ 2 ≤ 1 / 2) (N : ℕ) :
    |arcsin s - T (tanOf s) N| ≤ |tanOf s| ^ (2 * N + 1) / (2 * N + 1) := by
  rw [arcsin_eq_arctan_tanOf h]
  exact madhava_arctan_bound (tanOf s) N

/-- **The arc from its sine**: for `s² ≤ 1/2`, `T_N(s/√(1 − s²)) → arcsin s`. -/
theorem madhava_arcsin (s : ℝ) (h : s ^ 2 ≤ 1 / 2) :
    Tendsto (fun N => T (tanOf s) N) atTop (𝓝 (arcsin s)) := by
  rw [arcsin_eq_arctan_tanOf h]
  exact madhava_arctan _ (abs_tanOf_le h)

/-- **Past an eighth of the circle**: for `0 < s` and `s² ≥ 1/2`, the rule
with sine and cosine exchanged gives the complementary arc, so
`π/2 − T_N(√(1 − s²)/s) → arcsin s`. -/
theorem madhava_arcsin_swap (s : ℝ) (h0 : 0 < s) (h : 1 / 2 ≤ s ^ 2) :
    Tendsto (fun N => π / 2 - T (cotOf s) N) atTop (𝓝 (arcsin s)) := by
  have hc : |cotOf s| ≤ 1 := by
    unfold cotOf
    rw [abs_div, abs_of_pos h0, div_le_one h0, abs_of_nonneg (Real.sqrt_nonneg _)]
    calc √(1 - s ^ 2) ≤ √(s ^ 2) := Real.sqrt_le_sqrt (by linarith)
      _ = s := Real.sqrt_sq h0.le
  rw [arcsin_eq_pi_div_two_sub_arccos, arccos_eq_arctan h0]
  exact tendsto_const_nhds.sub (madhava_arctan _ hc)

/-- At `s = 1/2` the tangent is `1/√3`: the rule becomes the √12 series. -/
theorem tanOf_half : tanOf (1 / 2) = 1 / √3 := by
  have h : √(1 - (1 / 2 : ℝ) ^ 2) = √3 / 2 := by
    rw [← Real.sqrt_sq (show (0 : ℝ) ≤ √3 / 2 by positivity)]
    congr 1
    linear_combination (-1 / 4 : ℝ) * Real.sq_sqrt (show (0 : ℝ) ≤ 3 by norm_num)
  have hs : √3 ≠ 0 := by positivity
  unfold tanOf
  rw [h]
  first
    | (field_simp; done)
    | (field_simp; ring)

end Madhava
