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

/-! ## The cosine, as a difference of sines

The *Yuktibhāṣā* gets the cosines from the sines: the difference of the sines
two steps apart is twice the cosine between them times the sine of one step,
`sin((m+2)h) − sin(mh) = 2 cos((m+1)h) · sin h`. Subtracting two exact sine
formulas gives an exact cosine formula. Its coefficients are sums of two
binomial coefficients, `C(m+k+1, 2k) + C(m+k, 2k)`, each with leading term
`m^(2k)/(2k)!`, and the same limit gives the cosine series. -/

/-- Twice the `k`-th cosine coefficient for `m + 1` bits. -/
def cco (m k : ℕ) : ℕ := (m + (k + 1)).choose (2 * k) + (m + k).choose (2 * k)

/-- The sine coefficients two steps apart differ by the cosine coefficients. -/
theorem sank_add_two (m k : ℕ) : sank (m + 2) k = sank m k + cco m k := by
  unfold sank cco
  rw [show m + 2 + k = (m + (k + 1)) + 1 by omega, Nat.choose_succ_succ',
    show m + (k + 1) = (m + k) + 1 by omega, Nat.choose_succ_succ']
  omega

/-- **The exact cosine formula**: if `sin h ≠ 0`,
`2 cos((m+1)h) = Σ_(k<m+2) (−c)^k · (C(m+k+1, 2k) + C(m+k, 2k))`. -/
theorem cos_eq_cco (h : ℝ) (hs : sin h ≠ 0) (m : ℕ) :
    2 * cos (((m : ℝ) + 1) * h) =
      ∑ k ∈ range (m + 2), (-(2 * sin (h / 2)) ^ 2) ^ k * (cco m k : ℝ) := by
  have h2 := sin_eq_Q h (m + 2) (m + 2) le_rfl
  have h0 := sin_eq_Q h (m + 2) m (by omega)
  have hd : sin (((m + 2 : ℕ) : ℝ) * h) - sin ((m : ℝ) * h) =
      2 * cos (((m : ℝ) + 1) * h) * sin h := by
    push_cast
    rw [show ((m : ℝ) + 2) * h = ((m : ℝ) + 1) * h + h by ring,
      show (m : ℝ) * h = ((m : ℝ) + 1) * h - h by ring, sin_add, sin_sub]
    ring
  have hQ : Q (m + 2) ((2 * sin (h / 2)) ^ 2) (m + 2) - Q (m + 2) ((2 * sin (h / 2)) ^ 2) m =
      ∑ k ∈ range (m + 2), (-(2 * sin (h / 2)) ^ 2) ^ k * (cco m k : ℝ) := by
    unfold Q
    rw [← sum_sub_distrib]
    refine sum_congr rfl fun k _ => ?_
    rw [sank_add_two]
    push_cast
    ring
  have e : sin h * (2 * cos (((m : ℝ) + 1) * h)) =
      sin h * ∑ k ∈ range (m + 2), (-(2 * sin (h / 2)) ^ 2) ^ k * (cco m k : ℝ) := by
    rw [← hQ, mul_sub, ← h2, ← h0, hd]
    ring
  exact mul_left_cancel₀ hs e

/-- `sin t ≠ 0` for `0 < |t| < 1`. -/
theorem sin_ne_zero_small {t : ℝ} (h0 : t ≠ 0) (h1 : |t| < 1) : sin t ≠ 0 := by
  have hp : 1 < π := by linarith [pi_gt_three]
  obtain ⟨h1a, h1b⟩ := abs_lt.mp h1
  rcases lt_or_gt_of_ne h0 with h | h
  · have := sin_pos_of_pos_of_lt_pi (neg_pos.2 h) (by linarith)
    rw [sin_neg] at this
    intro hs
    linarith
  · exact (sin_pos_of_pos_of_lt_pi h (by linarith)).ne'

/-- The `k`-th cosine term, with the arc `x` in `m + 1` bits. -/
noncomputable def ycterm (x : ℝ) (m k : ℕ) : ℝ :=
  (-1) ^ k * (cco m k : ℝ) / 2 * (2 * sin (x / 2 / ((m : ℝ) + 1))) ^ (2 * k)

theorem sum_ycterm (x : ℝ) (m : ℕ) (hs : sin (x / ((m : ℝ) + 1)) ≠ 0) :
    ∑' k, ycterm x m k = cos x := by
  have hz : ∀ k ∉ range (m + 2), ycterm x m k = 0 := by
    intro k hk
    simp only [mem_range, not_lt] at hk
    have h0 : cco m k = 0 := by
      unfold cco
      rw [Nat.choose_eq_zero_of_lt (by omega), Nat.choose_eq_zero_of_lt (by omega)]
    simp [ycterm, h0]
  rw [tsum_eq_sum hz]
  have hm1 : (m : ℝ) + 1 ≠ 0 := by positivity
  have := cos_eq_cco (x / ((m : ℝ) + 1)) hs m
  rw [show ((m : ℝ) + 1) * (x / ((m : ℝ) + 1)) = x by field_simp,
    show x / ((m : ℝ) + 1) / 2 = x / 2 / ((m : ℝ) + 1) by ring] at this
  have e : ∑ k ∈ range (m + 2), ycterm x m k =
      (∑ k ∈ range (m + 2), (-(2 * sin (x / 2 / ((m : ℝ) + 1))) ^ 2) ^ k * (cco m k : ℝ)) / 2 := by
    rw [sum_div]
    refine sum_congr rfl fun k _ => ?_
    have e2 : (-(2 * sin (x / 2 / ((m : ℝ) + 1))) ^ 2) ^ k =
        (-1) ^ k * (2 * sin (x / 2 / ((m : ℝ) + 1))) ^ (2 * k) := by
      rw [neg_pow ((2 * sin (x / 2 / ((m : ℝ) + 1))) ^ 2) k, ← pow_mul]
    rw [e2]
    unfold ycterm
    ring
  rw [e, ← this]
  ring

/-- `(m + a)/(m + 1) → 1`. -/
theorem tendsto_add_div_add_one (a : ℕ) :
    Tendsto (fun m : ℕ => ((m : ℝ) + a) / ((m : ℝ) + 1)) atTop (𝓝 1) := by
  have hd : Tendsto (fun m : ℕ => (m : ℝ) + 1) atTop atTop :=
    tendsto_atTop_add_const_right _ 1 tendsto_natCast_atTop_atTop
  have h0 := (tendsto_const_nhds :
    Tendsto (fun _ : ℕ => (a : ℝ) - 1) atTop (𝓝 ((a : ℝ) - 1))).div_atTop hd
  have h1 := (tendsto_const_nhds : Tendsto (fun _ : ℕ => (1 : ℝ)) atTop (𝓝 1)).add h0
  rw [add_zero] at h1
  refine h1.congr fun m => ?_
  have hm1 : (m : ℝ) + 1 ≠ 0 := by positivity
  show 1 + ((a : ℝ) - 1) / ((m : ℝ) + 1) = ((m : ℝ) + a) / ((m : ℝ) + 1)
  rw [eq_div_iff hm1, add_mul, div_mul_cancel₀ _ hm1]
  ring

/-- `C(m + a, j) · j! / (m+1)^j → 1`. -/
theorem tendsto_choose_add (a j : ℕ) :
    Tendsto (fun m : ℕ => ((m + a).choose j : ℝ) * (j ! : ℝ) / ((m : ℝ) + 1) ^ j)
      atTop (𝓝 1) := by
  have h1 := (tendsto_choose j).comp (tendsto_add_atTop_nat a)
  have h := h1.mul ((tendsto_add_div_add_one a).pow j)
  rw [one_pow, mul_one] at h
  refine h.congr' (eventually_atTop.2 ⟨1, fun m hm => ?_⟩)
  have hma : (m : ℝ) + a ≠ 0 := by
    have h1 : (0 : ℝ) < m := by exact_mod_cast (show 0 < m by omega)
    have h2 : (0 : ℝ) ≤ a := a.cast_nonneg
    exact (by linarith : (0 : ℝ) < m + a).ne'
  have hm1 : (m : ℝ) + 1 ≠ 0 := by positivity
  simp only [Function.comp_apply]
  push_cast
  rw [div_pow, div_mul_div_comm, mul_comm (((m : ℝ) + a) ^ j),
    mul_div_mul_right _ _ (pow_ne_zero j hma)]

/-- **Each cosine term converges**: to `(−1)^k x^(2k)/(2k)!`. -/
theorem tendsto_ycterm (x : ℝ) (k : ℕ) :
    Tendsto (fun m : ℕ => ycterm x m k) atTop (𝓝 ((-1) ^ k * x ^ (2 * k) / ((2 * k)! : ℝ))) := by
  have hc : Tendsto (fun m : ℕ => ((m : ℝ) + 1) * (2 * sin (x / 2 / ((m : ℝ) + 1))))
      atTop (𝓝 x) := by
    have h := (tendsto_n_sin (x / 2)).const_mul 2
    rw [show 2 * (x / 2) = x by ring] at h
    refine (h.comp (tendsto_add_atTop_nat 1)).congr fun m => ?_
    simp only [Function.comp_apply]
    push_cast
    ring
  have key := ((((tendsto_choose_add (k + 1) (2 * k)).add (tendsto_choose_add k (2 * k))).const_mul
    ((-1 : ℝ) ^ k)).mul (hc.pow (2 * k))).div_const (2 * ((2 * k)! : ℝ))
  rw [show (-1 : ℝ) ^ k * (1 + 1) * x ^ (2 * k) / (2 * ((2 * k)! : ℝ)) =
    (-1) ^ k * x ^ (2 * k) / ((2 * k)! : ℝ) by ring] at key
  refine key.congr' (eventually_atTop.2 ⟨0, fun m _ => ?_⟩)
  have hm1 : (m : ℝ) + 1 ≠ 0 := by positivity
  have hf : ((2 * k)! : ℝ) ≠ 0 := by positivity
  simp only [ycterm, cco]
  push_cast
  rw [mul_pow ((m : ℝ) + 1) (2 * sin (x / 2 / ((m : ℝ) + 1))) (2 * k)]
  first
    | (field_simp; done)
    | (field_simp; ring)

/-- **Domination**: every cosine term is at most `(2|x|)^(2k)/(2k)!`. -/
theorem ycterm_bound (x : ℝ) :
    ∀ᶠ m in atTop, ∀ k, ‖ycterm x m k‖ ≤ (2 * |x|) ^ (2 * k) / ((2 * k)! : ℝ) := by
  filter_upwards [eventually_ge_atTop 0] with m _ k
  have hpos : (0 : ℝ) < (m : ℝ) + 1 := by positivity
  have hm1 : (m : ℝ) + 1 ≠ 0 := hpos.ne'
  have hb : 0 ≤ (2 * |x|) ^ (2 * k) / ((2 * k)! : ℝ) := by positivity
  rw [Real.norm_eq_abs]
  rcases le_or_gt k (m + 1) with hk | hk
  · have hs2 : |2 * sin (x / 2 / ((m : ℝ) + 1))| ≤ |x| / ((m : ℝ) + 1) := by
      have := abs_sin_le_abs (x := x / 2 / ((m : ℝ) + 1))
      rw [abs_div, abs_div, abs_of_pos hpos, abs_two] at this
      rw [abs_mul, abs_two]
      calc 2 * |sin (x / 2 / ((m : ℝ) + 1))| ≤ 2 * (|x| / 2 / ((m : ℝ) + 1)) := by linarith
        _ = |x| / ((m : ℝ) + 1) := by ring
    have hk' : (k : ℝ) ≤ m + 1 := by exact_mod_cast hk
    have hA : ((m + (k + 1)).choose (2 * k) : ℝ) ≤
        ((m + (k + 1) : ℕ) : ℝ) ^ (2 * k) / ((2 * k)! : ℝ) := Nat.choose_le_pow_div _ _
    have hB : ((m + k).choose (2 * k) : ℝ) ≤
        ((m + k : ℕ) : ℝ) ^ (2 * k) / ((2 * k)! : ℝ) := Nat.choose_le_pow_div _ _
    have hA' : ((m + (k + 1) : ℕ) : ℝ) ≤ 2 * ((m : ℝ) + 1) := by
      push_cast
      linarith
    have hB' : ((m + k : ℕ) : ℝ) ≤ 2 * ((m : ℝ) + 1) := by
      push_cast
      linarith
    have hA2 : ((m + (k + 1) : ℕ) : ℝ) ^ (2 * k) / ((2 * k)! : ℝ) ≤
        (2 * ((m : ℝ) + 1)) ^ (2 * k) / ((2 * k)! : ℝ) := by gcongr
    have hB2 : ((m + k : ℕ) : ℝ) ^ (2 * k) / ((2 * k)! : ℝ) ≤
        (2 * ((m : ℝ) + 1)) ^ (2 * k) / ((2 * k)! : ℝ) := by gcongr
    have hC : (cco m k : ℝ) / 2 ≤ (2 * ((m : ℝ) + 1)) ^ (2 * k) / ((2 * k)! : ℝ) := by
      unfold cco
      push_cast
      linarith
    unfold ycterm
    rw [abs_mul, abs_div, abs_mul, abs_pow, abs_pow, abs_neg, abs_one, one_pow, one_mul,
      Nat.abs_cast, abs_two]
    have e : 2 * ((m : ℝ) + 1) * (|x| / ((m : ℝ) + 1)) = 2 * |x| := by
      rw [mul_assoc, mul_div_cancel₀ _ hm1]
    calc (cco m k : ℝ) / 2 * |2 * sin (x / 2 / ((m : ℝ) + 1))| ^ (2 * k)
        ≤ (2 * ((m : ℝ) + 1)) ^ (2 * k) / ((2 * k)! : ℝ) * (|x| / ((m : ℝ) + 1)) ^ (2 * k) := by
          gcongr
      _ = (2 * |x|) ^ (2 * k) / ((2 * k)! : ℝ) := by
          rw [div_mul_eq_mul_div, ← mul_pow, e]
  · have h0 : cco m k = 0 := by
      unfold cco
      rw [Nat.choose_eq_zero_of_lt (by omega), Nat.choose_eq_zero_of_lt (by omega)]
    unfold ycterm
    rw [h0]
    simp only [Nat.cast_zero, mul_zero, zero_div, zero_mul, abs_zero]
    exact hb

/-- **Mādhava's cosine series, by the *Yuktibhāṣā*'s route.** -/
theorem yukti_cos (x : ℝ) : cos x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k) / ((2 * k)! : ℝ) := by
  rcases eq_or_ne x 0 with rfl | hx
  · rw [cos_zero, tsum_eq_single 0 fun k hk => by simp [hk]]
    simp
  have hg : Summable (fun k : ℕ => (2 * |x|) ^ (2 * k) / ((2 * k)! : ℝ)) :=
    (Real.summable_pow_div_factorial (2 * |x|)).comp_injective (i := fun k : ℕ => 2 * k)
      fun a b h => by
        have : 2 * a = 2 * b := h
        omega
  have hT := tendsto_tsum_of_dominated_convergence hg (tendsto_ycterm x) (ycterm_bound x)
  obtain ⟨N, hN⟩ := exists_nat_gt |x|
  have hconst : Tendsto (fun m : ℕ => ∑' k, ycterm x m k) atTop (𝓝 (cos x)) := by
    refine tendsto_const_nhds.congr' ?_
    filter_upwards [eventually_ge_atTop N] with m hm
    have hpos : (0 : ℝ) < (m : ℝ) + 1 := by positivity
    have hNm : (N : ℝ) ≤ m := by exact_mod_cast hm
    have ht : |x / ((m : ℝ) + 1)| < 1 := by
      rw [abs_div, abs_of_pos hpos, div_lt_one hpos]
      linarith
    exact (sum_ycterm x m (sin_ne_zero_small (div_ne_zero hx hpos.ne') ht)).symm
  exact tendsto_nhds_unique hconst hT

end Madhava
