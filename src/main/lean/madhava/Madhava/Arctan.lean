import Madhava.Pi
import Madhava.Value

/-!
# The arc for any tangent, and the √12 series

The series for `π/4` is the case `x = 1` of a rule for any arc. If the
tangent of an arc is `x`, the arc is

    x − x³/3 + x⁵/5 − x⁷/7 + ⋯

the rule now called the Mādhava–Gregory series for `arctan x`. The proof in
`Pi` divides the tangent segment `[0, 1]` into `n` bits. Dividing `[0, x]`
instead proves the general rule, and almost every step carries over: the
power sums (`S_bounds`, `A_bounds`) and the geometric series with its
remainder (`geom_bounds`) are used unchanged. What changes is that each bit
now has width `x/n`, so the `p`-th power sum comes with a factor `x^(2p+1)`.

The proof gives the remainder too: after `N` terms the error is at most
`|x|^(2N+1)/(2N+1)`, the size of the first term left out
(`madhava_arctan_bound`). This holds for every `x`. The series converges
when `|x| ≤ 1` (`madhava_arctan`).

At `x = 1/√3` the arc is `π/6`, and six times the series is

    π = √12 · (1 − 1/(3·3) + 1/(5·3²) − 1/(7·3³) + ⋯)

(`madhava_sqrt12`). Each term is about a third of the one before, so this
series gains half a decimal place per term, where `1 − 1/3 + 1/5 − ⋯` needs
ten times as many terms for each new place. The Kerala texts give it as
Mādhava's. Twenty-three terms are enough to confirm his 11-digit value of π
without any other knowledge of π (`madhavaPi_by_series`).
-/

open Real Finset Filter
open scoped Topology

namespace Madhava

/-! ## The arc over `[0, x]`, divided into `n` bits -/

/-- The arc bits over `[0, x]` add up to the arc, `arctan x`. -/
theorem arc_split_x (x : ℝ) (n : ℕ) (hn : 0 < n) :
    ∑ i ∈ range n, (arctan (((i : ℝ) + 1) * x / n) - arctan ((i : ℝ) * x / n)) = arctan x := by
  have h := sum_range_sub (fun i : ℕ => arctan ((i : ℝ) * x / n)) n
  simp only [Nat.cast_add, Nat.cast_one] at h
  have hn0 : (n : ℝ) ≠ 0 := Nat.cast_ne_zero.2 hn.ne'
  have e : (n : ℝ) * x / n = x := by field_simp
  rw [h, e]
  simp

/-- The sum of the larger bounds over `[0, x]`: `Σ_{i<n} (x/n) · 1/(1 + (ix/n)²)`. -/
noncomputable def Rx (x : ℝ) (n : ℕ) : ℝ :=
  ∑ i ∈ range n, (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2))

/-- **The arc is pinned down to within `x/n`**: `Rx x n − x/n ≤ arctan x ≤ Rx x n`. -/
theorem Rx_bounds (x : ℝ) (hx : 0 ≤ x) (n : ℕ) (hn : 0 < n) :
    Rx x n - x / n ≤ arctan x ∧ arctan x ≤ Rx x n := by
  have hn' : (0 : ℝ) < n := Nat.cast_pos.2 hn
  have bit : ∀ i : ℕ, (x / n) * (1 / (1 + (((i : ℝ) + 1) * x / n) ^ 2)) ≤
        arctan (((i : ℝ) + 1) * x / n) - arctan ((i : ℝ) * x / n) ∧
      arctan (((i : ℝ) + 1) * x / n) - arctan ((i : ℝ) * x / n) ≤
        (x / n) * (1 / (1 + ((i : ℝ) * x / n) ^ 2)) := by
    intro i
    have hi : (0 : ℝ) ≤ i := i.cast_nonneg
    have h := arctan_sub_bounds (a := (i : ℝ) * x / n) (b := ((i : ℝ) + 1) * x / n)
      (div_nonneg (mul_nonneg hi hx) hn'.le) (div_le_div_of_nonneg_right (by nlinarith) hn'.le)
    rwa [show ((i : ℝ) + 1) * x / n - (i : ℝ) * x / n = x / n by ring] at h
  rw [← arc_split_x x n hn]
  constructor
  · have hlow := sum_le_sum fun i (_ : i ∈ range n) => (bit i).1
    have h1 := sum_range_succ (fun i : ℕ => (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2))) n
    have h2 := sum_range_succ' (fun i : ℕ => (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2))) n
    simp only [Nat.cast_add, Nat.cast_one, Nat.cast_zero] at h1 h2
    have hg0 : (x / (n : ℝ)) * (1 / (1 + ((0 : ℝ) * x / n) ^ 2)) = x / n := by simp
    have hgn : 0 ≤ (x / (n : ℝ)) * (1 / (1 + ((n : ℝ) * x / n) ^ 2)) :=
      mul_nonneg (div_nonneg hx hn'.le) (by positivity)
    unfold Rx
    linarith
  · unfold Rx
    exact sum_le_sum fun i _ => (bit i).2

/-! ## The series of results, with a factor `x^(2p+1)` -/

/-- Swapping the two sums: the expanded sum is `Σ_p (-1)^p · x^(2p+1) · A (2p) n`. -/
theorem sum_split_x (x : ℝ) (n N : ℕ) :
    ∑ i ∈ range n, (x / (n : ℝ)) * ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) * x / n) ^ (2 * p) =
      ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) * A (2 * p) n := by
  simp_rw [mul_sum]
  rw [sum_comm]
  refine sum_congr rfl fun p _ => ?_
  unfold A S
  rw [sum_div, mul_sum]
  refine sum_congr rfl fun i _ => ?_
  ring

/-- The partial sums `x − x³/3 + x⁵/5 − ⋯`, `N` terms. -/
noncomputable def T (x : ℝ) (N : ℕ) : ℝ :=
  ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) / (2 * p + 1)

/-- At `x = 1` these are the partial sums of `1 − 1/3 + 1/5 − ⋯`. -/
theorem T_one (N : ℕ) : T 1 N = L N := by
  simp [T, L]

/-- The series is odd: `T (−x) N = −T x N`. -/
theorem T_neg (x : ℝ) (N : ℕ) : T (-x) N = -T x N := by
  unfold T
  rw [← sum_neg_distrib]
  refine sum_congr rfl fun p _ => ?_
  rw [Odd.neg_pow ⟨p, rfl⟩]
  ring

/-- `x + x³ + ⋯ + x^(2N−1)`, the constant in the `1/n` error. -/
noncomputable def Cx (x : ℝ) (N : ℕ) : ℝ := ∑ p ∈ range N, x ^ (2 * p + 1)

/-- The Riemann sum is within `Cx/n + x^(2N+1)/(2N+1)` of the `N`-th partial sum. -/
theorem Rx_near_T (x : ℝ) (hx : 0 ≤ x) (n N : ℕ) (hn : 0 < n) :
    T x N - Cx x N / n - x ^ (2 * N + 1) / (2 * N + 1) ≤ Rx x n ∧
      Rx x n ≤ T x N + Cx x N / n + x ^ (2 * N + 1) / (2 * N + 1) := by
  have hn' : (0 : ℝ) < n := Nat.cast_pos.2 hn
  have h0 : (0 : ℝ) ≤ x / n := div_nonneg hx hn'.le
  have hE : Rx x n - ∑ i ∈ range n, (x / (n : ℝ)) *
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) * x / n) ^ (2 * p) =
      ∑ i ∈ range n, (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) * x / n) ^ (2 * p)) := by
    unfold Rx
    rw [← sum_sub_distrib]
    refine sum_congr rfl fun i _ => ?_
    ring
  have hA : ∑ i ∈ range n, (x / (n : ℝ)) * ((i : ℝ) * x / n) ^ (2 * N) =
      x ^ (2 * N + 1) * A (2 * N) n := by
    unfold A S
    rw [sum_div, mul_sum]
    refine sum_congr rfl fun i _ => ?_
    ring
  have hlo : -(x ^ (2 * N + 1) * A (2 * N) n) ≤
      ∑ i ∈ range n, (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) * x / n) ^ (2 * p)) := by
    rw [← hA, ← sum_neg_distrib]
    exact sum_le_sum fun i _ => by
      have := mul_le_mul_of_nonneg_left (geom_bounds ((i : ℝ) * x / n) N).1 h0
      linarith
  have hhi : ∑ i ∈ range n, (x / (n : ℝ)) * (1 / (1 + ((i : ℝ) * x / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) * x / n) ^ (2 * p)) ≤
      x ^ (2 * N + 1) * A (2 * N) n := by
    rw [← hA]
    exact sum_le_sum fun i _ => mul_le_mul_of_nonneg_left (geom_bounds ((i : ℝ) * x / n) N).2 h0
  have hP := sum_split_x x n N
  have hPT : -(Cx x N / n) ≤ ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) * A (2 * p) n - T x N ∧
      ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) * A (2 * p) n - T x N ≤ Cx x N / n := by
    have hd : ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) * A (2 * p) n - T x N =
        ∑ p ∈ range N, (-1 : ℝ) ^ p * (x ^ (2 * p + 1) * (A (2 * p) n - 1 / (2 * p + 1))) := by
      unfold T
      rw [← sum_sub_distrib]
      refine sum_congr rfl fun p _ => ?_
      ring
    have hc : Cx x N / n = ∑ p ∈ range N, x ^ (2 * p + 1) * (1 / (n : ℝ)) := by
      unfold Cx
      rw [sum_div]
      exact sum_congr rfl fun p _ => by ring
    have term : ∀ p : ℕ,
        -(x ^ (2 * p + 1) * (1 / (n : ℝ))) ≤
          (-1 : ℝ) ^ p * (x ^ (2 * p + 1) * (A (2 * p) n - 1 / (2 * p + 1))) ∧
        (-1 : ℝ) ^ p * (x ^ (2 * p + 1) * (A (2 * p) n - 1 / (2 * p + 1))) ≤
          x ^ (2 * p + 1) * (1 / n) := by
      intro p
      obtain ⟨a1, a2⟩ := A_bounds (2 * p) n hn
      push_cast at a1 a2
      have hxp : 0 ≤ x ^ (2 * p + 1) := pow_nonneg hx _
      have m1 := mul_le_mul_of_nonneg_left a1 hxp
      have m2 := mul_le_mul_of_nonneg_left a2 hxp
      rcases neg_one_pow_eq_or ℝ p with h | h <;> rw [h] <;> constructor <;> nlinarith
    rw [hd]
    constructor
    · rw [hc, ← sum_neg_distrib]
      exact sum_le_sum fun p _ => (term p).1
    · rw [hc]
      exact sum_le_sum fun p _ => (term p).2
  obtain ⟨-, aN⟩ := A_bounds (2 * N) n hn
  push_cast at aN
  have mN : x ^ (2 * N + 1) * A (2 * N) n ≤ x ^ (2 * N + 1) / (2 * N + 1) := by
    have := mul_le_mul_of_nonneg_left aN (pow_nonneg hx (2 * N + 1))
    rwa [mul_one_div] at this
  constructor <;> linarith [hE, hlo, hhi, hP, hPT.1, hPT.2, mN]

/-- **The error bound for `x ≥ 0`**: `|arctan x − T x N| ≤ x^(2N+1)/(2N+1)`. -/
theorem arctan_near_T (x : ℝ) (hx : 0 ≤ x) (N : ℕ) :
    |arctan x - T x N| ≤ x ^ (2 * N + 1) / (2 * N + 1) := by
  have key : ∀ n : ℕ, 0 < n →
      T x N - x ^ (2 * N + 1) / (2 * N + 1) ≤ arctan x + (Cx x N + x) / n ∧
        arctan x ≤ T x N + x ^ (2 * N + 1) / (2 * N + 1) + Cx x N / n := by
    intro n hn
    obtain ⟨r1, r2⟩ := Rx_near_T x hx n N hn
    obtain ⟨b1, b2⟩ := Rx_bounds x hx n hn
    have e : (Cx x N + x) / n = Cx x N / n + x / n := add_div _ _ _
    constructor <;> linarith
  have lim : ∀ c d : ℝ, Tendsto (fun n : ℕ => c + d / n) atTop (𝓝 c) := fun c d => by
    simpa using tendsto_const_nhds.add (tendsto_const_div_atTop_nhds_zero_nat d)
  have lo : T x N - x ^ (2 * N + 1) / (2 * N + 1) ≤ arctan x :=
    ge_of_tendsto (lim (arctan x) (Cx x N + x))
      (eventually_atTop.2 ⟨1, fun n hn => (key n (by omega)).1⟩)
  have hi : arctan x ≤ T x N + x ^ (2 * N + 1) / (2 * N + 1) :=
    ge_of_tendsto (lim _ (Cx x N)) (eventually_atTop.2 ⟨1, fun n hn => (key n (by omega)).2⟩)
  rw [abs_sub_le_iff]
  constructor <;> linarith

/-- **Mādhava's rule for any arc, with its remainder**:
`|arctan x − (x − x³/3 + ⋯ ± x^(2N−1)/(2N−1))| ≤ |x|^(2N+1)/(2N+1)`. -/
theorem madhava_arctan_bound (x : ℝ) (N : ℕ) :
    |arctan x - T x N| ≤ |x| ^ (2 * N + 1) / (2 * N + 1) := by
  rcases le_total 0 x with hx | hx
  · rw [abs_of_nonneg hx]
    exact arctan_near_T x hx N
  · have h := arctan_near_T (-x) (neg_nonneg.2 hx) N
    rw [arctan_neg, T_neg, show -arctan x - -T x N = -(arctan x - T x N) by ring, abs_neg] at h
    rwa [abs_of_nonpos hx]

/-- **Mādhava's series for the arc**: for `|x| ≤ 1`,
`x − x³/3 + x⁵/5 − ⋯ = arctan x`. -/
theorem madhava_arctan (x : ℝ) (hx : |x| ≤ 1) :
    Tendsto (fun N => T x N) atTop (𝓝 (arctan x)) := by
  have hlin : Tendsto (fun N : ℕ => 2 * (N : ℝ) + 1) atTop atTop := by
    apply tendsto_atTop_add_const_right
    exact tendsto_natCast_atTop_atTop.const_mul_atTop zero_lt_two
  have h0 : Tendsto (fun N : ℕ => (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 0) :=
    tendsto_inv_atTop_zero.comp hlin
  have lo : Tendsto (fun N : ℕ => arctan x - (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 (arctan x)) := by
    simpa using tendsto_const_nhds.sub h0
  have hi : Tendsto (fun N : ℕ => arctan x + (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 (arctan x)) := by
    simpa using tendsto_const_nhds.add h0
  have bound : ∀ N : ℕ, |arctan x - T x N| ≤ (2 * (N : ℝ) + 1)⁻¹ := fun N => by
    have h1 := madhava_arctan_bound x N
    have h2 : |x| ^ (2 * N + 1) / (2 * (N : ℝ) + 1) ≤ 1 / (2 * (N : ℝ) + 1) :=
      div_le_div_of_nonneg_right (pow_le_one₀ (abs_nonneg x) hx) (by positivity)
    rw [one_div] at h2
    exact h1.trans h2
  refine tendsto_of_tendsto_of_tendsto_of_le_of_le lo hi (fun N => ?_) (fun N => ?_)
  · have := (abs_sub_le_iff.1 (bound N)).1
    show arctan x - (2 * (N : ℝ) + 1)⁻¹ ≤ T x N
    linarith
  · have := (abs_sub_le_iff.1 (bound N)).2
    show T x N ≤ arctan x + (2 * (N : ℝ) + 1)⁻¹
    linarith

/-! ## The √12 series -/

/-- The arc whose tangent is `1/√3` is a twelfth of the circle: `π/6`. -/
theorem arctan_inv_sqrt3 : arctan (1 / √3) = π / 6 := by
  rw [← tan_pi_div_six, arctan_tan] <;> linarith [pi_pos]

/-- `√12 = 6/√3`. -/
theorem sqrt12_eq : √12 = 6 * (1 / √3) := by
  have h3 : √3 ^ 2 = 3 := Real.sq_sqrt (by norm_num)
  have hs : √3 ≠ 0 := by positivity
  have h12 : √12 = 2 * √3 := by
    rw [show (12 : ℝ) = 2 ^ 2 * 3 by norm_num, Real.sqrt_mul (show (0 : ℝ) ≤ 2 ^ 2 by norm_num),
      Real.sqrt_sq (show (0 : ℝ) ≤ 2 by norm_num)]
  rw [h12, mul_one_div, eq_div_iff hs]
  linear_combination 2 * h3

/-- `(1/√3)^(2p+1) = (1/√3)/3^p`. -/
theorem inv_sqrt3_pow (p : ℕ) : (1 / √3) ^ (2 * p + 1) = (1 / √3) / 3 ^ p := by
  have h3 : √3 ^ 2 = 3 := Real.sq_sqrt (by norm_num)
  induction p with
  | zero => simp
  | succ p ih =>
    have e : (1 / √3) ^ (2 * (p + 1) + 1) = (1 / √3) ^ (2 * p + 1) * (1 / √3) ^ 2 := by ring
    rw [e, ih, div_pow, one_pow, h3]
    ring

/-- The partial sums of `1 − 1/(3·3) + 1/(5·3²) − ⋯`, `N` terms. -/
noncomputable def M12 (N : ℕ) : ℝ := ∑ p ∈ range N, (-1 : ℝ) ^ p / ((2 * p + 1) * 3 ^ p)

/-- Six times the arctangent series at `1/√3` is `√12` times the new series. -/
theorem T_sqrt3 (N : ℕ) : 6 * T (1 / √3) N = √12 * M12 N := by
  unfold T M12
  rw [mul_sum, mul_sum]
  refine sum_congr rfl fun p _ => ?_
  rw [inv_sqrt3_pow, sqrt12_eq]
  simp only [div_eq_mul_inv, mul_inv]
  ring

/-- **The error bound**: after `N` terms, `|π − √12 · M12 N| ≤ √12/((2N+1)·3^N)`. -/
theorem pi_near_M12 (N : ℕ) : |π - √12 * M12 N| ≤ √12 / ((2 * N + 1) * 3 ^ N) := by
  have h := arctan_near_T (1 / √3) (by positivity) N
  rw [arctan_inv_sqrt3, inv_sqrt3_pow] at h
  have e1 : π - √12 * M12 N = 6 * (π / 6 - T (1 / √3) N) := by
    rw [← T_sqrt3]
    ring
  have e2 : √12 / ((2 * N + 1) * 3 ^ N) = 6 * ((1 / √3) / 3 ^ N / (2 * N + 1)) := by
    rw [sqrt12_eq]
    simp only [div_eq_mul_inv, mul_inv]
    ring
  rw [e1, e2, abs_mul, abs_of_pos (by norm_num : (0 : ℝ) < 6)]
  exact mul_le_mul_of_nonneg_left h (by norm_num)

/-- **The √12 series**: `√12 · (1 − 1/(3·3) + 1/(5·3²) − ⋯) = π`. -/
theorem madhava_sqrt12 : Tendsto (fun N => √12 * M12 N) atTop (𝓝 π) := by
  have h3 : √3 ^ 2 = 3 := Real.sq_sqrt (by norm_num)
  have hs : 0 < √3 := by positivity
  have hx : |1 / √3| ≤ 1 := by
    rw [abs_of_pos (show (0 : ℝ) < 1 / √3 by positivity), div_le_one hs]
    nlinarith
  have h := (madhava_arctan _ hx).const_mul 6
  rw [arctan_inv_sqrt3, show 6 * (π / 6) = π by ring] at h
  simpa only [T_sqrt3] using h

/-! ## How many terms for eleven places? -/

/-- Twenty-three terms leave an error below `8 · 10⁻¹³`. -/
theorem pi_near_M12_23 : |π - √12 * M12 23| < 8 / 10 ^ 13 := by
  have h := pi_near_M12 23
  have hs : √12 < 34642 / 10000 := (Real.sqrt_lt' (by norm_num)).2 (by norm_num)
  have hpos : (0 : ℝ) < (2 * ((23 : ℕ) : ℝ) + 1) * 3 ^ 23 := by positivity
  have hB : √12 / ((2 * ((23 : ℕ) : ℝ) + 1) * 3 ^ 23) < 8 / 10 ^ 13 := by
    rw [div_lt_iff₀ hpos]
    have : (34642 / 10000 : ℝ) < 8 / 10 ^ 13 * ((2 * ((23 : ℕ) : ℝ) + 1) * 3 ^ 23) := by norm_num
    linarith
  linarith

/-- **Mādhava's 11-digit value, from the series alone.** Twenty-three terms of
the √12 series, with nothing else known about π, show that
`2827433388233 / 900000000000` is π to 11 decimal places. (Compare
`madhavaPi_eleven_places`, which uses Mathlib's 20-digit bounds.) -/
theorem madhavaPi_by_series : |π - madhavaPi| < 1 / (2 * 10 ^ 11) := by
  have h := abs_sub_lt_iff.1 pi_near_M12_23
  have s1 : (34641016151377545 : ℝ) / 10 ^ 16 < √12 :=
    (Real.lt_sqrt (by norm_num)).2 (by norm_num)
  have s2 : √12 < (34641016151377546 : ℝ) / 10 ^ 16 := (Real.sqrt_lt' (by norm_num)).2 (by norm_num)
  have m1 : (9068996821172801 : ℝ) / 10 ^ 16 < M12 23 := by
    simp only [M12, sum_range_succ, sum_range_zero]
    norm_num
  have m2 : M12 23 < (9068996821172803 : ℝ) / 10 ^ 16 := by
    simp only [M12, sum_range_succ, sum_range_zero]
    norm_num
  have p1 := mul_lt_mul'' s1 m1 (by norm_num) (by norm_num)
  have p2 := mul_lt_mul'' s2 m2 (Real.sqrt_nonneg 12) (by linarith)
  unfold madhavaPi
  rw [abs_sub_lt_iff]
  have h1 := h.1
  have h2 := h.2
  constructor <;> norm_num at p1 p2 h1 h2 ⊢ <;> linarith

end Madhava
