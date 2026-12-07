import Madhava.Sine

/-!
# The cosine series, by the same argument

    cos x = 1 - x²/2! + x⁴/4! - ⋯

Mādhava's cosine series comes out of the argument of `Sine` with one change:
take the real part of de Moivre's formula instead of the imaginary part.
Dividing the angle `x` into `n` parts `θ = x/n`,

    cos x = Σ_j  C(n, j) · c_j · sin^j θ · cos^(n-j) θ,

where `c_j` is `1, 0, -1, 0, 1, …`, the real part of `i^j`. The three limits
(`tendsto_choose`, `tendsto_n_sin`, `tendsto_cos_pow`) and the domination by
`|x|^j / j!` are the same as for the sine, since `|c_j| ≤ 1` as `|s_j| ≤ 1`.
Tannery's theorem passes the limit through the sum.

The result is stated exactly as Mathlib's `Real.cos_eq_tsum`, and proved
without the power series that Mathlib takes as the definition of `cos`.
-/

open Real Finset Filter
open scoped Topology Nat

namespace Madhava

/-- The sign pattern `1, 0, -1, 0, 1, …`: the real part of `i^j`. -/
noncomputable def cgn (j : ℕ) : ℝ := (Complex.I ^ j).re

theorem cgn_even (k : ℕ) : cgn (2 * k) = (-1) ^ k := by
  rcases Nat.even_or_odd k with h | h <;> simp [cgn, pow_mul, h.neg_one_pow]

theorem cgn_odd (k : ℕ) : cgn (2 * k + 1) = 0 := by
  rcases Nat.even_or_odd k with h | h <;> simp [cgn, pow_succ, pow_mul, h.neg_one_pow]

theorem abs_cgn_le (j : ℕ) : |cgn j| ≤ 1 :=
  (Complex.abs_re_le_norm _).trans (by simp)

/-- **de Moivre**, real part: `cos nθ = Σ_j C(n,j) · c_j · sin^j θ · cos^(n-j) θ`. -/
theorem cos_nat_mul (n : ℕ) (θ : ℝ) :
    cos (n * θ) = ∑ j ∈ range (n + 1), (n.choose j : ℝ) * cgn j * sin θ ^ j * cos θ ^ (n - j) := by
  have h := congrArg Complex.re (Complex.cos_add_sin_mul_I_pow n (θ : ℂ))
  rw [← Complex.ofReal_cos, ← Complex.ofReal_sin, ← Complex.ofReal_natCast, ← Complex.ofReal_mul,
    ← Complex.ofReal_cos, ← Complex.ofReal_sin, add_comm ((Real.cos θ : ℝ) : ℂ), add_pow,
    Complex.re_sum, Complex.add_re, Complex.ofReal_re, Complex.re_ofReal_mul, Complex.I_re,
    mul_zero, add_zero] at h
  rw [← h]
  refine sum_congr rfl fun j _ => ?_
  have e : ((Real.sin θ : ℂ) * Complex.I) ^ j * (Real.cos θ : ℂ) ^ (n - j) * (n.choose j : ℂ) =
      ((Real.sin θ ^ j * Real.cos θ ^ (n - j) * (n.choose j : ℝ) : ℝ) : ℂ) * Complex.I ^ j := by
    push_cast
    ring
  rw [e, Complex.re_ofReal_mul]
  unfold cgn
  ring

/-- The `j`-th term of the sum for `cos x`, with the angle in `n` parts. -/
noncomputable def cterm (x : ℝ) (n j : ℕ) : ℝ :=
  (n.choose j : ℝ) * cgn j * sin (x / n) ^ j * cos (x / n) ^ (n - j)

theorem sum_cterm (x : ℝ) (n : ℕ) (hn : 0 < n) : ∑' j, cterm x n j = cos x := by
  have hz : ∀ j ∉ range (n + 1), cterm x n j = 0 := by
    intro j hj
    simp only [mem_range, not_lt] at hj
    simp [cterm, Nat.choose_eq_zero_of_lt (by omega : n < j)]
  rw [tsum_eq_sum hz]
  have := cos_nat_mul n (x / n)
  have e : (n : ℝ) * (x / n) = x := by
    field_simp
  rw [e] at this
  rw [this]
  rfl

/-- **Each term converges**: the `j`-th term tends to `c_j · x^j / j!`. -/
theorem tendsto_cterm (x : ℝ) (j : ℕ) :
    Tendsto (fun n : ℕ => cterm x n j) atTop (𝓝 (cgn j * x ^ j / j !)) := by
  have key := (((tendsto_choose j).mul_const (cgn j)).mul
    (((tendsto_n_sin x).pow j).div_const (j ! : ℝ))).mul (tendsto_cos_pow x j)
  rw [show (1 : ℝ) * cgn j * (x ^ j / (j ! : ℝ)) * 1 = cgn j * x ^ j / (j ! : ℝ) by ring] at key
  refine key.congr' (eventually_atTop.2 ⟨1, fun n hn => ?_⟩)
  have hn0 : (n : ℝ) ≠ 0 := by exact_mod_cast (show n ≠ 0 by omega)
  have hf : (j ! : ℝ) ≠ 0 := by positivity
  dsimp only
  unfold cterm
  field_simp
  ring

/-- **Domination**: every term is at most `|x|^j / j!`, whatever `n` is. -/
theorem cterm_bound (x : ℝ) : ∀ᶠ n in atTop, ∀ j, ‖cterm x n j‖ ≤ |x| ^ j / j ! := by
  filter_upwards [eventually_ge_atTop 1] with n hn j
  have hpos : (0 : ℝ) < n := by exact_mod_cast (show 0 < n by omega)
  have h1 := abs_cgn_le j
  have hs : |sin (x / n)| ≤ |x| / n := by
    have := abs_sin_le_abs (x := x / n)
    rwa [abs_div, abs_of_pos hpos] at this
  have h3 : |cos (x / n)| ^ (n - j) ≤ 1 := pow_le_one₀ (abs_nonneg _) (abs_cos_le_one _)
  have h4 : (n.choose j : ℝ) ≤ (n : ℝ) ^ j / j ! := Nat.choose_le_pow_div j n
  rw [Real.norm_eq_abs]
  unfold cterm
  rw [abs_mul, abs_mul, abs_mul, abs_pow, abs_pow, Nat.abs_cast]
  calc (n.choose j : ℝ) * |cgn j| * |sin (x / n)| ^ j * |cos (x / n)| ^ (n - j)
      ≤ ((n : ℝ) ^ j / j !) * 1 * (|x| / n) ^ j * 1 := by
        gcongr
    _ = |x| ^ j / j ! := by
        have hn0 : (n : ℝ) ≠ 0 := hpos.ne'
        rw [div_pow]
        field_simp

/-- **The same argument for the cosine**: `cos x = Σ_j c_j · x^j / j!`. -/
theorem stillwell_cosine (x : ℝ) : cos x = ∑' j, cgn j * x ^ j / j ! := by
  have hT := tendsto_tsum_of_dominated_convergence (Real.summable_pow_div_factorial |x|)
    (tendsto_cterm x) (cterm_bound x)
  have hconst : Tendsto (fun n : ℕ => ∑' j, cterm x n j) atTop (𝓝 (cos x)) :=
    tendsto_const_nhds.congr' (eventually_atTop.2 ⟨1, fun n hn => (sum_cterm x n hn).symm⟩)
  exact tendsto_nhds_unique hconst hT

/-- **Mādhava's cosine series**, stated exactly as Mathlib's `Real.cos_eq_tsum`. -/
theorem madhava_cos (x : ℝ) :
    cos x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k) / ↑(2 * k)! := by
  rw [stillwell_cosine]
  have hs : Summable (fun j => cgn j * x ^ j / j !) :=
    Summable.of_norm_bounded (Real.summable_pow_div_factorial |x|) fun j => by
      rw [Real.norm_eq_abs, abs_div, abs_mul, abs_pow, Nat.abs_cast]
      have := abs_cgn_le j
      have : 0 ≤ |x| ^ j := by positivity
      gcongr
      nlinarith
  have he : Summable (fun k => cgn (2 * k) * x ^ (2 * k) / ((2 * k) ! : ℝ)) :=
    hs.comp_injective (i := fun k : ℕ => 2 * k) fun a b h => by
      have : 2 * a = 2 * b := h
      omega
  have ho : Summable (fun k => cgn (2 * k + 1) * x ^ (2 * k + 1) / ((2 * k + 1) ! : ℝ)) :=
    hs.comp_injective (i := fun k : ℕ => 2 * k + 1) fun a b h => by
      have : 2 * a + 1 = 2 * b + 1 := h
      omega
  refine (tsum_even_add_odd (f := fun j => cgn j * x ^ j / (j ! : ℝ)) he ho).symm.trans ?_
  simp only [cgn_even, cgn_odd, zero_mul, zero_div, tsum_zero, add_zero]

end Madhava
