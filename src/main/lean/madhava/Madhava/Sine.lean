import Mathlib

/-!
# The sine series, by Stillwell's argument (*The Story of Proof*, §6.2)

Stillwell explains Mādhava's series

    sin x = x - x³/3! + x⁵/5! - ⋯

like this. Divide the angle `x` into `n` equal parts `θ = x/n`. The
multiple-angle formula writes `sin nθ = sin x` as a polynomial in `sin θ` and
`cos θ`:

    sin x = Σ_j  C(n, j) · s_j · sin^j θ · cos^(n-j) θ,

where `s_j` is `0, 1, 0, -1, 0, 1, …` (only odd `j` contribute, with
alternating signs). Now let `n` grow. For each fixed `j`,
`C(n, j)/n^j → 1/j!`, `n · sin(x/n) → x` and `cos^n(x/n) → 1`, so the `j`-th
term tends to `s_j · x^j / j!`.

Stillwell says this shows *why* the series is right rather than exactly
*how*: passing the limit through a sum whose number of terms grows with `n`
needs a reason. The reason is **Tannery's theorem** (dominated convergence for
series, Mathlib's `tendsto_tsum_of_dominated_convergence`): every term is
bounded by `|x|^j / j!`, for every `n`, and those bounds have a finite sum.

The result is stated exactly as Mathlib's `Real.sin_eq_tsum`, and proved from
de Moivre's formula and the limits above; it does not use the power series
that Mathlib takes as the definition of `sin`.
-/

open Real Finset Filter
open scoped Topology Nat

namespace Madhava

/-- The sign pattern `0, 1, 0, -1, 0, 1, …`: the imaginary part of `i^j`. -/
noncomputable def sgn (j : ℕ) : ℝ := (Complex.I ^ j).im

theorem sgn_even (k : ℕ) : sgn (2 * k) = 0 := by
  rcases Nat.even_or_odd k with h | h <;> simp [sgn, pow_mul, h.neg_one_pow]

theorem sgn_odd (k : ℕ) : sgn (2 * k + 1) = (-1) ^ k := by
  rcases Nat.even_or_odd k with h | h <;> simp [sgn, pow_succ, pow_mul, h.neg_one_pow]

theorem abs_sgn_le (j : ℕ) : |sgn j| ≤ 1 :=
  (Complex.abs_im_le_norm _).trans (by simp)

/-! ## The multiple-angle formula -/

/-- **de Moivre**: `sin nθ = Σ_j C(n,j) · s_j · sin^j θ · cos^(n-j) θ`. -/
theorem sin_nat_mul (n : ℕ) (θ : ℝ) :
    sin (n * θ) = ∑ j ∈ range (n + 1), (n.choose j : ℝ) * sgn j * sin θ ^ j * cos θ ^ (n - j) := by
  have h := congrArg Complex.im (Complex.cos_add_sin_mul_I_pow n (θ : ℂ))
  rw [← Complex.ofReal_cos, ← Complex.ofReal_sin, ← Complex.ofReal_natCast, ← Complex.ofReal_mul,
    ← Complex.ofReal_cos, ← Complex.ofReal_sin, add_comm ((Real.cos θ : ℝ) : ℂ), add_pow,
    Complex.im_sum, Complex.add_im, Complex.ofReal_im, Complex.im_ofReal_mul, Complex.I_im,
    mul_one, zero_add] at h
  rw [← h]
  refine sum_congr rfl fun j _ => ?_
  have e : ((Real.sin θ : ℂ) * Complex.I) ^ j * (Real.cos θ : ℂ) ^ (n - j) * (n.choose j : ℂ) =
      ((Real.sin θ ^ j * Real.cos θ ^ (n - j) * (n.choose j : ℝ) : ℝ) : ℂ) * Complex.I ^ j := by
    push_cast
    ring
  rw [e, Complex.im_ofReal_mul]
  unfold sgn
  ring

/-- The `j`-th term of the sum for `sin x`, with the angle in `n` parts. -/
noncomputable def term (x : ℝ) (n j : ℕ) : ℝ :=
  (n.choose j : ℝ) * sgn j * sin (x / n) ^ j * cos (x / n) ^ (n - j)

/-- For every `n ≥ 1` the terms add up to `sin x` (all but finitely many are zero). -/
theorem sum_term (x : ℝ) (n : ℕ) (hn : 0 < n) : ∑' j, term x n j = sin x := by
  have hz : ∀ j ∉ range (n + 1), term x n j = 0 := by
    intro j hj
    simp only [mem_range, not_lt] at hj
    simp [term, Nat.choose_eq_zero_of_lt (by omega : n < j)]
  rw [tsum_eq_sum hz]
  have := sin_nat_mul n (x / n)
  have e : (n : ℝ) * (x / n) = x := by
    field_simp
  rw [e] at this
  rw [this]
  rfl

/-! ## The three limits -/

/-- `C(n, j) · j! / n^j → 1`. -/
theorem tendsto_choose (j : ℕ) :
    Tendsto (fun n : ℕ => (n.choose j : ℝ) * j ! / (n : ℝ) ^ j) atTop (𝓝 1) := by
  have hlow : Tendsto (fun n : ℕ => (1 + (1 - (j : ℝ)) / n) ^ j) atTop (𝓝 1) := by
    have : Tendsto (fun n : ℕ => 1 + (1 - (j : ℝ)) / n) atTop (𝓝 1) := by
      simpa using tendsto_const_nhds.add (tendsto_const_div_atTop_nhds_zero_nat (1 - (j : ℝ)))
    simpa using this.pow j
  refine tendsto_of_tendsto_of_tendsto_of_le_of_le' hlow tendsto_const_nhds ?_ ?_
  · filter_upwards [eventually_ge_atTop (max j 1)] with n hn
    have hn1 : (0 : ℝ) < n := by exact_mod_cast (show 0 < n by omega)
    have hd := Nat.pow_sub_le_descFactorial n j
    rw [Nat.descFactorial_eq_factorial_mul_choose] at hd
    have h' : (((n + 1 - j) ^ j : ℕ) : ℝ) ≤ ((j ! * n.choose j : ℕ) : ℝ) := by exact_mod_cast hd
    have hc : ((n + 1 - j : ℕ) : ℝ) = (n : ℝ) + 1 - j := by
      rw [Nat.cast_sub (by omega)]
      push_cast
      ring
    push_cast at h'
    rw [hc] at h'
    rw [show 1 + (1 - (j : ℝ)) / n = ((n : ℝ) + 1 - j) / n by field_simp; ring, div_pow]
    apply div_le_div_of_nonneg_right _ (pow_pos hn1 j).le
    linarith
  · filter_upwards [eventually_ge_atTop 1] with n hn
    have hn1 : (0 : ℝ) < n := by exact_mod_cast (show 0 < n by omega)
    have hd := Nat.descFactorial_le_pow n j
    rw [Nat.descFactorial_eq_factorial_mul_choose] at hd
    have h' : ((j ! * n.choose j : ℕ) : ℝ) ≤ ((n ^ j : ℕ) : ℝ) := by exact_mod_cast hd
    push_cast at h'
    rw [div_le_one (pow_pos hn1 j)]
    linarith

/-- `|sin t - t| ≤ |t|³` for `|t| ≤ 1`. -/
theorem abs_sin_sub_le {t : ℝ} (ht : |t| ≤ 1) : |sin t - t| ≤ |t| ^ 3 := by
  have hb := abs_le.mp (Real.sin_bound ht)
  have h5 : |t| ^ 5 ≤ |t| ^ 3 := pow_le_pow_of_le_one (abs_nonneg _) ht (by norm_num)
  have h3 := abs_le.mp (show |t ^ 3| ≤ |t| ^ 3 from (abs_pow t 3).le)
  have h0 : 0 ≤ |t| ^ 3 := by positivity
  exact abs_le.mpr ⟨by linarith [hb.1, h3.2], by linarith [hb.2, h3.1]⟩

/-- `n · sin(x/n) → x`. -/
theorem tendsto_n_sin (x : ℝ) : Tendsto (fun n : ℕ => (n : ℝ) * sin (x / n)) atTop (𝓝 x) := by
  have h0 : Tendsto (fun n : ℕ => (n : ℝ) * sin (x / n) - x) atTop (𝓝 0) := by
    apply squeeze_zero_norm' _ (tendsto_const_div_atTop_nhds_zero_nat (|x| ^ 3))
    obtain ⟨N, hN⟩ := exists_nat_ge |x|
    filter_upwards [eventually_ge_atTop (max N 1)] with n hn
    have hn1 : (1 : ℝ) ≤ n := by exact_mod_cast le_of_max_le_right hn
    have hnx : |x| ≤ n := hN.trans (by exact_mod_cast le_of_max_le_left hn)
    have hpos : (0 : ℝ) < n := by linarith
    have ht : |x / n| ≤ 1 := by
      rw [abs_div, abs_of_pos hpos, div_le_one hpos]
      exact hnx
    have hst := abs_sin_sub_le ht
    have e : (n : ℝ) * sin (x / n) - x = n * (sin (x / n) - x / n) := by
      field_simp
    have e3 : |x / n| ^ 3 = |x| ^ 3 / (n : ℝ) ^ 3 := by
      rw [abs_div, abs_of_pos hpos, div_pow]
    rw [Real.norm_eq_abs, e, abs_mul, abs_of_pos hpos]
    have ha : 0 ≤ |x| ^ 3 := by positivity
    calc (n : ℝ) * |sin (x / n) - x / n| ≤ n * (|x| ^ 3 / (n : ℝ) ^ 3) := by
          rw [← e3]
          exact mul_le_mul_of_nonneg_left hst hpos.le
      _ = |x| ^ 3 / n / n := by
          field_simp
      _ ≤ |x| ^ 3 / n := div_le_self (div_nonneg ha hpos.le) hn1
  simpa using h0.add_const x

/-- `cos^(n-j)(x/n) → 1`. -/
theorem tendsto_cos_pow (x : ℝ) (j : ℕ) :
    Tendsto (fun n : ℕ => cos (x / n) ^ (n - j)) atTop (𝓝 1) := by
  have hlow : Tendsto (fun n : ℕ => 1 - (x ^ 2 / 2) / n) atTop (𝓝 1) := by
    have h1 : Tendsto (fun _ : ℕ => (1 : ℝ)) atTop (𝓝 1) := tendsto_const_nhds
    simpa using h1.sub (tendsto_const_div_atTop_nhds_zero_nat (x ^ 2 / 2))
  obtain ⟨N, hN⟩ := exists_nat_ge |x|
  have key : ∀ n : ℕ, max N 1 ≤ n →
      1 - (x ^ 2 / 2) / n ≤ cos (x / n) ^ (n - j) ∧ cos (x / n) ^ (n - j) ≤ 1 := by
    intro n hn
    have hn1 : (1 : ℝ) ≤ n := by exact_mod_cast le_of_max_le_right hn
    have hnx : |x| ≤ n := hN.trans (by exact_mod_cast le_of_max_le_left hn)
    have hpos : (0 : ℝ) < n := by linarith
    have ht : (x / n) ^ 2 ≤ 1 := by
      rw [div_pow, div_le_one (by positivity)]
      nlinarith [abs_nonneg x, sq_abs x]
    have hc : 1 - (x / n) ^ 2 / 2 ≤ cos (x / n) := Real.one_sub_sq_div_two_le_cos
    have hnn : 0 ≤ 1 - (x / n) ^ 2 / 2 := by linarith
    have bern := one_add_mul_le_pow (a := -((x / n) ^ 2 / 2)) (by nlinarith [sq_nonneg (x / n)]) (n - j)
    simp only [← sub_eq_add_neg] at bern
    have mono : (1 - (x / n) ^ 2 / 2) ^ (n - j) ≤ cos (x / n) ^ (n - j) :=
      pow_le_pow_left₀ hnn hc _
    have hcast : ((n - j : ℕ) : ℝ) ≤ n := by exact_mod_cast Nat.sub_le n j
    have hq : ((n - j : ℕ) : ℝ) * ((x / n) ^ 2 / 2) ≤ (x ^ 2 / 2) / n := by
      calc ((n - j : ℕ) : ℝ) * ((x / n) ^ 2 / 2) ≤ n * ((x / n) ^ 2 / 2) :=
            mul_le_mul_of_nonneg_right hcast (by positivity)
        _ = (x ^ 2 / 2) / n := by
            field_simp
    refine ⟨by linarith, pow_le_one₀ (by linarith) (cos_le_one _)⟩
  refine tendsto_of_tendsto_of_tendsto_of_le_of_le' hlow tendsto_const_nhds ?_ ?_
  · filter_upwards [eventually_ge_atTop (max N 1)] with n hn
    exact (key n hn).1
  · filter_upwards [eventually_ge_atTop (max N 1)] with n hn
    exact (key n hn).2

/-- **Each term converges**: the `j`-th term tends to `s_j · x^j / j!`. -/
theorem tendsto_term (x : ℝ) (j : ℕ) :
    Tendsto (fun n : ℕ => term x n j) atTop (𝓝 (sgn j * x ^ j / j !)) := by
  have key := (((tendsto_choose j).mul_const (sgn j)).mul
    (((tendsto_n_sin x).pow j).div_const (j ! : ℝ))).mul (tendsto_cos_pow x j)
  rw [show (1 : ℝ) * sgn j * (x ^ j / (j ! : ℝ)) * 1 = sgn j * x ^ j / (j ! : ℝ) by ring] at key
  refine key.congr' (eventually_atTop.2 ⟨1, fun n hn => ?_⟩)
  have hn0 : (n : ℝ) ≠ 0 := by exact_mod_cast (show n ≠ 0 by omega)
  have hf : (j ! : ℝ) ≠ 0 := by positivity
  dsimp only
  unfold term
  field_simp
  ring

/-- **Domination**: every term is at most `|x|^j / j!`, whatever `n` is. -/
theorem term_bound (x : ℝ) : ∀ᶠ n in atTop, ∀ j, ‖term x n j‖ ≤ |x| ^ j / j ! := by
  filter_upwards [eventually_ge_atTop 1] with n hn j
  have hpos : (0 : ℝ) < n := by exact_mod_cast (show 0 < n by omega)
  have h1 := abs_sgn_le j
  have hs : |sin (x / n)| ≤ |x| / n := by
    have := abs_sin_le_abs (x := x / n)
    rwa [abs_div, abs_of_pos hpos] at this
  have h3 : |cos (x / n)| ^ (n - j) ≤ 1 := pow_le_one₀ (abs_nonneg _) (abs_cos_le_one _)
  have h4 : (n.choose j : ℝ) ≤ (n : ℝ) ^ j / j ! := Nat.choose_le_pow_div j n
  rw [Real.norm_eq_abs]
  unfold term
  rw [abs_mul, abs_mul, abs_mul, abs_pow, abs_pow, Nat.abs_cast]
  calc (n.choose j : ℝ) * |sgn j| * |sin (x / n)| ^ j * |cos (x / n)| ^ (n - j)
      ≤ ((n : ℝ) ^ j / j !) * 1 * (|x| / n) ^ j * 1 := by
        gcongr
    _ = |x| ^ j / j ! := by
        have hn0 : (n : ℝ) ≠ 0 := hpos.ne'
        rw [div_pow]
        field_simp

/-! ## Passing to the limit -/

/-- **Stillwell's argument, completed by Tannery's theorem**:
`sin x = Σ_j s_j · x^j / j!`. -/
theorem stillwell_sine (x : ℝ) : sin x = ∑' j, sgn j * x ^ j / j ! := by
  have hT := tendsto_tsum_of_dominated_convergence (Real.summable_pow_div_factorial |x|)
    (tendsto_term x) (term_bound x)
  have hconst : Tendsto (fun n : ℕ => ∑' j, term x n j) atTop (𝓝 (sin x)) :=
    tendsto_const_nhds.congr' (eventually_atTop.2 ⟨1, fun n hn => (sum_term x n hn).symm⟩)
  exact tendsto_nhds_unique hconst hT

/-- **Mādhava's sine series**, stated exactly as Mathlib's `Real.sin_eq_tsum`. -/
theorem madhava_sin (x : ℝ) :
    sin x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k + 1) / ↑(2 * k + 1)! := by
  rw [stillwell_sine]
  have hs : Summable (fun j => sgn j * x ^ j / j !) :=
    Summable.of_norm_bounded (Real.summable_pow_div_factorial |x|) fun j => by
      rw [Real.norm_eq_abs, abs_div, abs_mul, abs_pow, Nat.abs_cast]
      have := abs_sgn_le j
      have : 0 ≤ |x| ^ j := by positivity
      gcongr
      nlinarith
  have he : Summable (fun k => sgn (2 * k) * x ^ (2 * k) / ((2 * k) ! : ℝ)) :=
    hs.comp_injective (i := fun k : ℕ => 2 * k) fun a b h => by
      have : 2 * a = 2 * b := h
      omega
  have ho : Summable (fun k => sgn (2 * k + 1) * x ^ (2 * k + 1) / ((2 * k + 1) ! : ℝ)) :=
    hs.comp_injective (i := fun k : ℕ => 2 * k + 1) fun a b h => by
      have : 2 * a + 1 = 2 * b + 1 := h
      omega
  refine (tsum_even_add_odd (f := fun j => sgn j * x ^ j / (j ! : ℝ)) he ho).symm.trans ?_
  simp only [sgn_even, sgn_odd, zero_mul, zero_div, tsum_zero, zero_add]

end Madhava
