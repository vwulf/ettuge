import Madhava.Sine

/-!
# The sine series, by the *Yuktibhāṣā*'s route: second differences and repeated sums

`Sine` follows Stillwell and divides the *angle*, using de Moivre's formula.
The *Yuktibhāṣā* (ch. 7) divides the *arc* into `m` equal bits of size `h` and
looks at the sines `B_i = sin(i h)` at the division points. Its key
observation is about second differences: the change in the change of the
sine is proportional to the sine itself,

    B_(i+1) − 2 B_i + B_(i−1) = −c · B_i,     c = (2 sin(h/2))²,

where `2 sin(h/2)` is the chord of one bit (`sin_step`, `two_cos`). Summing
twice, starting from `B_0 = 0`, gives (`sin_sank`)

    B_m = m · sin h − c · Σ_(j<m) Σ_(i≤j) B_i.

So the sine is the arc minus a repeated sum (*saṅkalita*) of sines. The text
now substitutes this into itself again and again. Each pass adds one more
double sum, and the coefficients that appear are the repeated sums of
repeated sums of `1, 2, 3, …`. They are binomial coefficients (`sank_succ`):

    sank m k = C(m + k, 2k + 1),   sank m (k+1) = Σ_(j<m) Σ_(i≤j) sank i k.

The substitution terminates after `m` passes, and gives an exact formula
(`sin_eq_Q`):

    sin(m h) = sin h · Σ_k (−c)^k · C(m + k, 2k + 1).

The *Yuktibhāṣā* then uses the leading term of the repeated sums, the same
fact as the power sums of `Pi`: `C(m + k, 2k+1) ≈ m^(2k+1)/(2k+1)!`. With
`h = x/m`, `m · sin h → x` and `m² c → x²`, so the `k`-th term tends to
`(−1)^k x^(2k+1)/(2k+1)!`. As in `Sine`, Tannery's theorem justifies passing
the limit through the sum: every term is bounded by `(2|x|)^(2k+1)/(2k+1)!`.

The result (`yukti_sine`) is the sine series, by a second, independent
proof: no de Moivre, only the addition formula, repeated sums and limits.
-/

open Real Finset Filter
open scoped Topology Nat

namespace Madhava

/-! ## Repeated sums are binomial coefficients -/

/-- The hockey stick: `Σ_(i<n) C(i+t, p) + C(t, p+1) = C(n+t, p+1)`. -/
theorem hockey (t p : ℕ) : ∀ n : ℕ,
    ∑ i ∈ range n, (i + t).choose p + t.choose (p + 1) = (n + t).choose (p + 1)
  | 0 => by simp
  | n + 1 => by
    have ih := hockey t p n
    have e : (n + 1 + t).choose (p + 1) = (n + t).choose p + (n + t).choose (p + 1) := by
      rw [show n + 1 + t = (n + t) + 1 by omega, Nat.choose_succ_succ']
    rw [sum_range_succ, e]
    omega

/-- The `k`-th repeated sum: `sank m k = C(m + k, 2k + 1)`. -/
def sank (m k : ℕ) : ℕ := (m + k).choose (2 * k + 1)

theorem sank_zero (m : ℕ) : sank m 0 = m := by
  simp [sank]

/-- **saṅkalita**: each repeated sum is the double sum of the one before. -/
theorem sank_succ (m k : ℕ) :
    sank m (k + 1) = ∑ j ∈ range m, ∑ i ∈ range (j + 1), sank i k := by
  have inner : ∀ j, ∑ i ∈ range (j + 1), sank i k = (j + (k + 1)).choose (2 * k + 2) := by
    intro j
    have h := hockey k (2 * k + 1) (j + 1)
    rw [Nat.choose_eq_zero_of_lt (show k < 2 * k + 1 + 1 by omega), add_zero,
      show j + 1 + k = j + (k + 1) by omega] at h
    exact h
  rw [sum_congr rfl fun j _ => inner j]
  have h := hockey (k + 1) (2 * k + 2) m
  rw [Nat.choose_eq_zero_of_lt (show k + 1 < 2 * k + 2 + 1 by omega), add_zero] at h
  rw [h]
  unfold sank
  congr 1 <;> omega

theorem sank_eq_zero {m k : ℕ} (h : m ≤ k) : sank m k = 0 := by
  unfold sank
  exact Nat.choose_eq_zero_of_lt (by omega)

/-! ## Second differences of the sine -/

/-- `2 cos h = 2 − c`, with `c = (2 sin(h/2))²` the square of the chord. -/
theorem two_cos (h : ℝ) : 2 * cos h = 2 - (2 * sin (h / 2)) ^ 2 := by
  rw [show cos h = cos (2 * (h / 2)) by ring_nf, cos_two_mul]
  linear_combination 4 * sin_sq_add_cos_sq (h / 2)

/-- The sines at three consecutive points: `B_(j+2) + B_j = 2 cos h · B_(j+1)`. -/
theorem sin_step (h : ℝ) (j : ℕ) :
    sin (((j : ℝ) + 1 + 1) * h) + sin ((j : ℝ) * h) = 2 * cos h * sin (((j : ℝ) + 1) * h) := by
  have e1 : ((j : ℝ) + 1 + 1) * h = ((j : ℝ) + 1) * h + h := by ring
  have e2 : (j : ℝ) * h = ((j : ℝ) + 1) * h - h := by ring
  rw [e1, e2, sin_add, sin_sub]
  ring

/-- **First differences**: `B_(j+1) − B_j = sin h − c · Σ_(i≤j) B_i`. -/
theorem sin_diff (h : ℝ) : ∀ j : ℕ,
    sin (((j : ℝ) + 1) * h) - sin ((j : ℝ) * h) =
      sin h - (2 * sin (h / 2)) ^ 2 * ∑ i ∈ range (j + 1), sin ((i : ℝ) * h)
  | 0 => by simp
  | j + 1 => by
    have ih := sin_diff h j
    have st := sin_step h j
    have tc := two_cos h
    rw [sum_range_succ]
    push_cast
    linear_combination ih + st + sin (((j : ℝ) + 1) * h) * tc

/-- **The sine as arc minus a repeated sum of sines**:
`B_m = m · sin h − c · Σ_(j<m) Σ_(i≤j) B_i`. -/
theorem sin_sank (h : ℝ) (m : ℕ) :
    sin ((m : ℝ) * h) = m * sin h - (2 * sin (h / 2)) ^ 2 *
      ∑ j ∈ range m, ∑ i ∈ range (j + 1), sin ((i : ℝ) * h) := by
  have t := sum_range_sub (fun j : ℕ => sin ((j : ℝ) * h)) m
  simp only [Nat.cast_add, Nat.cast_one, Nat.cast_zero, zero_mul, sin_zero, sub_zero] at t
  rw [← t, sum_congr rfl fun j _ => sin_diff h j, sum_sub_distrib, sum_const, card_range,
    nsmul_eq_mul]
  simp only [mul_sum]

/-! ## Substituting again and again: the exact formula -/

/-- `Σ_(k<N) (−c)^k · C(m + k, 2k + 1)`. -/
noncomputable def Q (N : ℕ) (c : ℝ) (m : ℕ) : ℝ := ∑ k ∈ range N, (-c) ^ k * (sank m k : ℝ)

/-- The polynomial obeys the same repeated-sum law as the sine, for `m ≤ N`. -/
theorem Q_sank (N : ℕ) (c : ℝ) (m : ℕ) (hm : m ≤ N) :
    Q N c m = m - c * ∑ j ∈ range m, ∑ i ∈ range (j + 1), Q N c i := by
  have swap : ∑ j ∈ range m, ∑ i ∈ range (j + 1), Q N c i =
      ∑ k ∈ range N, (-c) ^ k * (sank m (k + 1) : ℝ) := by
    unfold Q
    calc ∑ j ∈ range m, ∑ i ∈ range (j + 1), ∑ k ∈ range N, (-c) ^ k * (sank i k : ℝ)
        = ∑ j ∈ range m, ∑ k ∈ range N, ∑ i ∈ range (j + 1), (-c) ^ k * (sank i k : ℝ) :=
          sum_congr rfl fun j _ => sum_comm
      _ = ∑ k ∈ range N, ∑ j ∈ range m, ∑ i ∈ range (j + 1), (-c) ^ k * (sank i k : ℝ) :=
          sum_comm
      _ = ∑ k ∈ range N, (-c) ^ k * (sank m (k + 1) : ℝ) := by
          refine sum_congr rfl fun k _ => ?_
          rw [sank_succ]
          push_cast
          simp only [mul_sum]
  have h1 := sum_range_succ (fun k => (-c) ^ k * (sank m k : ℝ)) N
  have h2 := sum_range_succ' (fun k => (-c) ^ k * (sank m k : ℝ)) N
  have hz : sank m N = 0 := sank_eq_zero hm
  simp only [hz, sank_zero, Nat.cast_zero, mul_zero, add_zero, pow_zero, one_mul] at h1 h2
  have e : ∀ k : ℕ, (-c) ^ (k + 1) * (sank m (k + 1) : ℝ) =
      -(c * ((-c) ^ k * (sank m (k + 1) : ℝ))) := fun k => by ring
  simp only [e, sum_neg_distrib] at h2
  rw [swap, mul_sum]
  unfold Q
  linarith

/-- **The exact formula**: for `m ≤ N`,
`sin(m h) = sin h · Σ_(k<N) (−c)^k · C(m + k, 2k + 1)`, `c = (2 sin(h/2))²`. -/
theorem sin_eq_Q (h : ℝ) (N : ℕ) : ∀ m : ℕ, m ≤ N →
    sin ((m : ℝ) * h) = sin h * Q N ((2 * sin (h / 2)) ^ 2) m := by
  intro m
  induction m using Nat.strong_induction_on with
  | _ m ih =>
    intro hm
    rw [sin_sank h m, Q_sank N _ m hm]
    have e : ∑ j ∈ range m, ∑ i ∈ range (j + 1), sin ((i : ℝ) * h) =
        ∑ j ∈ range m, ∑ i ∈ range (j + 1), sin h * Q N ((2 * sin (h / 2)) ^ 2) i := by
      refine sum_congr rfl fun j hj => sum_congr rfl fun i hi => ?_
      rw [mem_range] at hj hi
      exact ih i (by omega) (by omega)
    rw [e]
    simp_rw [← mul_sum]
    ring

/-! ## The limit -/

/-- The `k`-th term, with the arc `x` in `m` bits. -/
noncomputable def yterm (x : ℝ) (m k : ℕ) : ℝ :=
  (-1) ^ k * (sank m k : ℝ) * (2 * sin (x / 2 / m)) ^ (2 * k) * sin (x / m)

/-- For every `m ≥ 1` the terms add up to `sin x`. -/
theorem sum_yterm (x : ℝ) (m : ℕ) (hm : 0 < m) : ∑' k, yterm x m k = sin x := by
  have hz : ∀ k ∉ range m, yterm x m k = 0 := by
    intro k hk
    simp only [mem_range, not_lt] at hk
    simp [yterm, sank_eq_zero hk]
  rw [tsum_eq_sum hz]
  have hm0 : (m : ℝ) ≠ 0 := by exact_mod_cast hm.ne'
  have := sin_eq_Q (x / m) m m le_rfl
  rw [show (m : ℝ) * (x / m) = x by field_simp, show x / m / 2 = x / 2 / m by ring] at this
  rw [this]
  unfold Q yterm
  rw [mul_sum]
  refine sum_congr rfl fun k _ => ?_
  have e : (-(2 * sin (x / 2 / (m : ℝ))) ^ 2) ^ k =
      (-1) ^ k * (2 * sin (x / 2 / (m : ℝ))) ^ (2 * k) := by
    rw [neg_pow ((2 * sin (x / 2 / (m : ℝ))) ^ 2) k, ← pow_mul]
  rw [e]
  ring

/-- **The leading term of the repeated sums**: `C(m + k, 2k+1) · (2k+1)! / m^(2k+1) → 1`. -/
theorem tendsto_sank (k : ℕ) :
    Tendsto (fun m : ℕ => (sank m k : ℝ) * ((2 * k + 1)! : ℝ) / (m : ℝ) ^ (2 * k + 1))
      atTop (𝓝 1) := by
  have h1 := (tendsto_choose (2 * k + 1)).comp (tendsto_add_atTop_nat k)
  have h2 : Tendsto (fun m : ℕ => (((m : ℝ) + k) / m) ^ (2 * k + 1)) atTop (𝓝 1) := by
    have h0 : Tendsto (fun m : ℕ => 1 + (k : ℝ) / m) atTop (𝓝 1) := by
      simpa using tendsto_const_nhds.add (tendsto_const_div_atTop_nhds_zero_nat (k : ℝ))
    have h3 := h0.pow (2 * k + 1)
    rw [one_pow] at h3
    refine h3.congr' (eventually_atTop.2 ⟨1, fun m hm => ?_⟩)
    have hm0 : (m : ℝ) ≠ 0 := by exact_mod_cast (show m ≠ 0 by omega)
    show (1 + (k : ℝ) / m) ^ (2 * k + 1) = (((m : ℝ) + k) / m) ^ (2 * k + 1)
    rw [add_div, div_self hm0]
  have h := h1.mul h2
  rw [mul_one] at h
  refine h.congr' (eventually_atTop.2 ⟨1, fun m hm => ?_⟩)
  have hm0 : (m : ℝ) ≠ 0 := by exact_mod_cast (show m ≠ 0 by omega)
  have hmk : (m : ℝ) + k ≠ 0 := by positivity
  simp only [Function.comp_apply, sank]
  push_cast
  rw [div_pow]
  field_simp

/-- **Each term converges**: the `k`-th term tends to `(−1)^k x^(2k+1)/(2k+1)!`. -/
theorem tendsto_yterm (x : ℝ) (k : ℕ) :
    Tendsto (fun m : ℕ => yterm x m k) atTop
      (𝓝 ((-1) ^ k * x ^ (2 * k + 1) / ((2 * k + 1)! : ℝ))) := by
  have hc : Tendsto (fun m : ℕ => (m : ℝ) * (2 * sin (x / 2 / m))) atTop (𝓝 x) := by
    have h := (tendsto_n_sin (x / 2)).const_mul 2
    rw [show 2 * (x / 2) = x by ring] at h
    exact h.congr fun m => by ring
  have key := ((((tendsto_sank k).const_mul ((-1 : ℝ) ^ k)).mul (hc.pow (2 * k))).mul
    (tendsto_n_sin x)).div_const ((2 * k + 1)! : ℝ)
  rw [show (-1 : ℝ) ^ k * 1 * x ^ (2 * k) * x / ((2 * k + 1)! : ℝ) =
    (-1) ^ k * x ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) by ring] at key
  refine key.congr' (eventually_atTop.2 ⟨1, fun m hm => ?_⟩)
  have hm0 : (m : ℝ) ≠ 0 := by exact_mod_cast (show m ≠ 0 by omega)
  have hf : ((2 * k + 1)! : ℝ) ≠ 0 := by positivity
  simp only [yterm]
  field_simp
  ring

/-- **Domination**: every term is at most `(2|x|)^(2k+1)/(2k+1)!`, whatever `m` is. -/
theorem yterm_bound (x : ℝ) :
    ∀ᶠ m in atTop, ∀ k, ‖yterm x m k‖ ≤ (2 * |x|) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by
  filter_upwards [eventually_ge_atTop 1] with m hm k
  have hpos : (0 : ℝ) < m := by exact_mod_cast (show 0 < m by omega)
  have hb : 0 ≤ (2 * |x|) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by positivity
  rw [Real.norm_eq_abs]
  rcases lt_or_ge k m with hk | hk
  · have hs : |sin (x / m)| ≤ |x| / m := by
      have := abs_sin_le_abs (x := x / m)
      rwa [abs_div, abs_of_pos hpos] at this
    have hs2 : |2 * sin (x / 2 / m)| ≤ |x| / m := by
      have := abs_sin_le_abs (x := x / 2 / m)
      rw [abs_div, abs_div, abs_of_pos hpos, abs_two] at this
      rw [abs_mul, abs_two]
      calc 2 * |sin (x / 2 / m)| ≤ 2 * (|x| / 2 / m) := by linarith
        _ = |x| / m := by ring
    have hC : (sank m k : ℝ) ≤ (2 * (m : ℝ)) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by
      have h1 : (sank m k : ℝ) ≤ ((m + k : ℕ) : ℝ) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) :=
        Nat.choose_le_pow_div _ _
      have h2 : ((m + k : ℕ) : ℝ) ≤ 2 * m := by
        have : (k : ℝ) ≤ m := by exact_mod_cast hk.le
        push_cast
        linarith
      calc (sank m k : ℝ) ≤ ((m + k : ℕ) : ℝ) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := h1
        _ ≤ (2 * (m : ℝ)) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by gcongr
    unfold yterm
    rw [abs_mul, abs_mul, abs_mul, abs_pow, abs_pow, abs_neg, abs_one, one_pow, one_mul,
      Nat.abs_cast]
    calc (sank m k : ℝ) * |2 * sin (x / 2 / m)| ^ (2 * k) * |sin (x / m)|
        ≤ ((2 * (m : ℝ)) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ)) * (|x| / m) ^ (2 * k) *
            (|x| / m) := by
          gcongr
      _ = (2 * |x|) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by
          have hm0 : (m : ℝ) ≠ 0 := hpos.ne'
          have e : 2 * (m : ℝ) * (|x| / m) = 2 * |x| := by field_simp
          rw [← e, mul_pow (2 * (m : ℝ)) (|x| / m) (2 * k + 1), pow_succ (|x| / (m : ℝ)) (2 * k)]
          ring
  · unfold yterm
    rw [sank_eq_zero hk]
    simp only [Nat.cast_zero, mul_zero, zero_mul, abs_zero]
    exact hb

/-- **Mādhava's sine series, by the *Yuktibhāṣā*'s route**: second
differences, repeated sums, and one limit. -/
theorem yukti_sine (x : ℝ) :
    sin x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k + 1) / ((2 * k + 1)! : ℝ) := by
  have hg : Summable (fun k : ℕ => (2 * |x|) ^ (2 * k + 1) / ((2 * k + 1)! : ℝ)) :=
    (Real.summable_pow_div_factorial (2 * |x|)).comp_injective (i := fun k : ℕ => 2 * k + 1)
      fun a b h => by
        have : 2 * a + 1 = 2 * b + 1 := h
        omega
  have hT := tendsto_tsum_of_dominated_convergence hg (tendsto_yterm x) (yterm_bound x)
  have hconst : Tendsto (fun m : ℕ => ∑' k, yterm x m k) atTop (𝓝 (sin x)) :=
    tendsto_const_nhds.congr' (eventually_atTop.2 ⟨1, fun m hm => (sum_yterm x m hm).symm⟩)
  exact tendsto_nhds_unique hconst hT

end Madhava
