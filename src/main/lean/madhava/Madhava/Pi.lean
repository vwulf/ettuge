import Mathlib

/-!
# Mādhava's series for π, by Mādhava's route

    π / 4 = 1 - 1/3 + 1/5 - 1/7 + ⋯

Mathlib proves this (`Real.tendsto_sum_pi_div_four`) the way Gregory and
Leibniz would: write arctan as an integral and use Abel's limit theorem. Here
we follow the argument in Jyeṣṭhadeva's *Yuktibhāṣā* (16th century), which
the Kerala school attributes to Mādhava (c. 1340–1425), and which John
Stillwell's *The Story of Proof* (§6.6) singles out by its key ingredient,
the leading term of the power sums.

The steps, each a theorem below:

1. **Power sums** (*samaghāta-saṅkalita*). `0^k + 1^k + ⋯ + (n-1)^k` lies
   between `n^(k+1)/(k+1) - n^k` and `n^(k+1)/(k+1)`. Proved, as in the
   Kerala texts, by iterating repeated summation (*saṅkalita*): the sum of
   the first `n` partial sums of `k`-th powers is
   `(n - 1)·(sum of k-th powers) - (sum of (k+1)-th powers)`.
2. **Dividing the arc.** The arc of the unit circle over the tangent segment
   `[0, 1]` is `π/4`. Divide the tangent into `n` equal parts; the arc splits
   into `n` bits, and each bit lies between `(1/n)/(1 + ((i+1)/n)²)` and
   `(1/n)/(1 + (i/n)²)`. As in the *Yuktibhāṣā*, each bit lies between its
   half-chord (its sine) and its tangent; the two bounds differ in total by
   `1/(2n)`.
3. **Series of results** (*phala-paramparā*). Expand
   `1/(1 + x²) = 1 - x² + x⁴ - ⋯`, keeping the remainder: after `N` terms it
   is at most `x^(2N)`.
4. **Putting it together.** With step 1 each `(1/n) Σ (i/n)^(2p)` is within
   `1/n` of `1/(2p+1)`, so letting `n` grow:
   `|π/4 - (1 - 1/3 + ⋯ ± 1/(2N-1))| ≤ 1/(2N+1)`, and the series converges
   to `π/4`.

No integrals, no derivatives, no Abel's theorem, no term-by-term
integration: only sums, inequalities and one limit at the end.
-/

open Real Finset Filter
open scoped Topology

namespace Madhava

/-! ## 1. Power sums, by repeated summation -/

/-- `0^k + 1^k + ⋯ + (n-1)^k`. -/
noncomputable def S (k n : ℕ) : ℝ := ∑ i ∈ range n, (i : ℝ) ^ k

theorem S_succ (k n : ℕ) : S k (n + 1) = S k n + (n : ℝ) ^ k := by
  simp only [S, sum_range_succ]

/-- **saṅkalita**: summing the partial sums of `k`-th powers.
`Σ_{j<n} S k j = (n - 1) · S k n - S (k+1) n`. -/
theorem sum_S (k : ℕ) : ∀ n : ℕ, ∑ j ∈ range n, S k j = ((n : ℝ) - 1) * S k n - S (k + 1) n
  | 0 => by simp [S]
  | n + 1 => by
    rw [sum_range_succ, sum_S k n, S_succ, S_succ]
    push_cast
    ring

/-- **samaghāta-saṅkalita**: `n^(k+1)/(k+1) - n^k ≤ S k n ≤ n^(k+1)/(k+1)`,
stated without division. Induction on `k`, the step being `sum_S`. -/
theorem S_bounds : ∀ k n : ℕ,
    (n : ℝ) ^ (k + 1) - ((k : ℝ) + 1) * (n : ℝ) ^ k ≤ ((k : ℝ) + 1) * S k n ∧
      ((k : ℝ) + 1) * S k n ≤ (n : ℝ) ^ (k + 1)
  | 0, n => by
    have h : S 0 n = n := by simp [S]
    rw [h]
    constructor <;> norm_num
  | k + 1, 0 => by simp [S]
  | k + 1, m + 1 => by
    obtain ⟨T1, T2⟩ := S_bounds k (m + 1)
    have hlo : S (k + 1) (m + 1) - ((k : ℝ) + 1) * S k (m + 1) ≤
        ((k : ℝ) + 1) * ∑ j ∈ range (m + 1), S k j := by
      have h1 := sum_le_sum fun j (_ : j ∈ range (m + 1)) => (S_bounds k j).1
      rw [sum_sub_distrib, ← mul_sum, ← mul_sum] at h1
      exact h1
    have hhi : ((k : ℝ) + 1) * ∑ j ∈ range (m + 1), S k j ≤ S (k + 1) (m + 1) := by
      have h1 := sum_le_sum fun j (_ : j ∈ range (m + 1)) => (S_bounds k j).2
      rw [← mul_sum] at h1
      exact h1
    have hid : ((k : ℝ) + 1) * ∑ j ∈ range (m + 1), S k j =
        ((k : ℝ) + 1) * ((((m + 1 : ℕ) : ℝ) - 1) * S k (m + 1) - S (k + 1) (m + 1)) := by
      rw [sum_S]
    push_cast at T1 T2 hid ⊢
    simp only [pow_succ] at T1 T2 ⊢
    have hm : (0 : ℝ) ≤ m := m.cast_nonneg
    have hx : (0 : ℝ) ≤ (m : ℝ) + 1 := by positivity
    have hk : (0 : ℝ) ≤ k := k.cast_nonneg
    have hA : (0 : ℝ) ≤ ((m : ℝ) + 1) ^ k := by positivity
    constructor
    · nlinarith [mul_le_mul_of_nonneg_left T1 hm, mul_nonneg (add_nonneg hk zero_le_one) hA]
    · nlinarith [mul_le_mul_of_nonneg_left T2 hx]

/-- The power sum scaled by `n^(k+1)`: `(0^k + ⋯ + (n-1)^k) / n^(k+1)`. -/
noncomputable def A (k n : ℕ) : ℝ := S k n / (n : ℝ) ^ (k + 1)

/-- The scaled power sum is within `1/n` of `1/(k+1)`. -/
theorem A_bounds (k n : ℕ) (hn : 0 < n) :
    1 / ((k : ℝ) + 1) - 1 / n ≤ A k n ∧ A k n ≤ 1 / ((k : ℝ) + 1) := by
  obtain ⟨h1, h2⟩ := S_bounds k n
  have hn' : (0 : ℝ) < n := Nat.cast_pos.2 hn
  have hc : (0 : ℝ) < (k : ℝ) + 1 := by positivity
  have hP : (0 : ℝ) < (n : ℝ) ^ (k + 1) := by positivity
  have hp : (n : ℝ) ^ (k + 1) = (n : ℝ) ^ k * n := pow_succ _ _
  unfold A
  constructor
  · rw [le_div_iff₀ hP, hp]
    have e : (1 / ((k : ℝ) + 1) - 1 / n) * ((n : ℝ) ^ k * n) =
        ((n : ℝ) ^ k * n - ((k : ℝ) + 1) * (n : ℝ) ^ k) / ((k : ℝ) + 1) := by
      field_simp
    rw [e, div_le_iff₀ hc]
    rw [hp] at h1
    linarith
  · rw [div_le_iff₀ hP, one_div, inv_mul_eq_div, le_div_iff₀ hc]
    linarith

/-! ## 2. Dividing the arc -/

/-- **The half-chord**: the sine of the arc bit between the tangent points
`a` and `b` is `(b − a)/(k_a k_b)`, where `k_x = √(1 + x²)` is the distance
from the centre to the point `x` on the tangent. This is the *Yuktibhāṣā*'s
half-chord, by similar triangles. -/
theorem sin_arc_bit (a b : ℝ) :
    sin (arctan b - arctan a) = (b - a) / (√(1 + a ^ 2) * √(1 + b ^ 2)) := by
  simp only [sin_sub, sin_arctan, cos_arctan]
  ring

/-- The cosine of the arc bit: `(1 + ab)/(k_a k_b)`. -/
theorem cos_arc_bit (a b : ℝ) :
    cos (arctan b - arctan a) = (1 + a * b) / (√(1 + a ^ 2) * √(1 + b ^ 2)) := by
  simp only [cos_sub, sin_arctan, cos_arctan]
  ring

/-- Each arc bit is squeezed between the two ends of the tangent segment:
for `0 ≤ a ≤ b`, `(b - a)/(1 + b²) ≤ arctan b - arctan a ≤ (b - a)/(1 + a²)`.

The proof is the *Yuktibhāṣā*'s: the arc lies between its half-chord (its
sine) and its tangent, `sin θ ≤ θ ≤ tan θ`. The half-chord is
`(b − a)/(k_a k_b) ≥ (b − a)/k_b²`, and the tangent is
`(b − a)/(1 + ab) ≤ (b − a)/(1 + a²)`. No derivative or mean value theorem is
needed. -/
theorem arctan_sub_bounds {a b : ℝ} (ha : 0 ≤ a) (hab : a ≤ b) :
    (b - a) * (1 / (1 + b ^ 2)) ≤ arctan b - arctan a ∧
      arctan b - arctan a ≤ (b - a) * (1 / (1 + a ^ 2)) := by
  have hb : 0 ≤ b := ha.trans hab
  have hka : 0 < √(1 + a ^ 2) := Real.sqrt_pos.2 (by positivity)
  have hkb : 0 < √(1 + b ^ 2) := Real.sqrt_pos.2 (by positivity)
  have hkb2 : √(1 + b ^ 2) ^ 2 = 1 + b ^ 2 := Real.sq_sqrt (by positivity)
  have hkab : √(1 + a ^ 2) ≤ √(1 + b ^ 2) := Real.sqrt_le_sqrt (by nlinarith)
  have hθ0 : 0 ≤ arctan b - arctan a := sub_nonneg.2 (arctan_strictMono.monotone hab)
  have hθ1 : arctan b - arctan a < π / 2 := by
    have h1 := arctan_lt_pi_div_two b
    have h2 := arctan_nonneg.2 ha
    linarith
  have htan : tan (arctan b - arctan a) = (b - a) / (1 + a * b) := by
    rw [tan_eq_sin_div_cos, sin_arc_bit, cos_arc_bit, div_div_div_cancel_right₀ (mul_pos hka hkb).ne']
  -- the arc is at least its half-chord, and at most its tangent
  have h1 := Real.sin_le hθ0
  have h2 := Real.le_tan hθ0 hθ1
  rw [sin_arc_bit] at h1
  rw [htan] at h2
  have hba : 0 ≤ b - a := by linarith
  constructor
  · calc (b - a) * (1 / (1 + b ^ 2)) = (b - a) / (√(1 + b ^ 2) * √(1 + b ^ 2)) := by
          rw [← sq, hkb2, mul_one_div]
      _ ≤ (b - a) / (√(1 + a ^ 2) * √(1 + b ^ 2)) :=
          div_le_div_of_nonneg_left hba (by positivity)
            (mul_le_mul_of_nonneg_right hkab hkb.le)
      _ ≤ arctan b - arctan a := h1
  · calc arctan b - arctan a ≤ (b - a) / (1 + a * b) := h2
      _ ≤ (b - a) / (1 + a ^ 2) := div_le_div_of_nonneg_left hba (by positivity) (by nlinarith)
      _ = (b - a) * (1 / (1 + a ^ 2)) := (mul_one_div _ _).symm

/-- The arc bits add up to the eighth of the circle: `π / 4`. -/
theorem arc_split (n : ℕ) (hn : 0 < n) :
    ∑ i ∈ range n, (arctan (((i : ℝ) + 1) / n) - arctan ((i : ℝ) / n)) = π / 4 := by
  have h := sum_range_sub (fun i : ℕ => arctan ((i : ℝ) / n)) n
  simp only [Nat.cast_add, Nat.cast_one] at h
  rw [h, div_self (Nat.cast_ne_zero.2 hn.ne'), Nat.cast_zero, zero_div, arctan_zero, sub_zero,
    arctan_one]

/-- The sum of the larger bounds: `Σ_{i<n} (1/n) · 1/(1 + (i/n)²)`. -/
noncomputable def R (n : ℕ) : ℝ := ∑ i ∈ range n, (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2))

/-- **The arc is pinned down to within `1/(2n)`**: `R n - 1/(2n) ≤ π/4 ≤ R n`. -/
theorem R_bounds (n : ℕ) (hn : 0 < n) : R n - 1 / (2 * n) ≤ π / 4 ∧ π / 4 ≤ R n := by
  have hn' : (0 : ℝ) < n := Nat.cast_pos.2 hn
  have bit : ∀ i : ℕ, (1 / (n : ℝ)) * (1 / (1 + (((i : ℝ) + 1) / n) ^ 2)) ≤
        arctan (((i : ℝ) + 1) / n) - arctan ((i : ℝ) / n) ∧
      arctan (((i : ℝ) + 1) / n) - arctan ((i : ℝ) / n) ≤
        (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2)) := by
    intro i
    have h := arctan_sub_bounds (a := (i : ℝ) / n) (b := ((i : ℝ) + 1) / n) (by positivity)
      (div_le_div_of_nonneg_right (by linarith) hn'.le)
    rwa [show ((i : ℝ) + 1) / n - (i : ℝ) / n = 1 / n by ring] at h
  rw [← arc_split n hn]
  constructor
  · have hlow := sum_le_sum fun i (_ : i ∈ range n) => (bit i).1
    have h1 := sum_range_succ (fun i : ℕ => (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2))) n
    have h2 := sum_range_succ' (fun i : ℕ => (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2))) n
    simp only [Nat.cast_add, Nat.cast_one, Nat.cast_zero] at h1 h2
    have hn1 : (1 / (n : ℝ)) * (1 / (1 + ((n : ℝ) / n) ^ 2)) = 1 / (2 * n) := by
      rw [div_self hn'.ne']
      ring
    have hn0 : (1 / (n : ℝ)) * (1 / (1 + ((0 : ℝ) / n) ^ 2)) = 1 / n := by
      simp
    have h2n : 1 / (2 * (n : ℝ)) = 1 / 2 * (1 / n) := by ring
    unfold R
    linarith
  · unfold R
    exact sum_le_sum fun i _ => (bit i).2

/-! ## 3. Series of results: the geometric series with its remainder -/

/-- `1/(1 + x²) = 1 - x² + x⁴ - ⋯ ± x^(2N-2)`, up to at most `x^(2N)`. -/
theorem geom_bounds (x : ℝ) (N : ℕ) :
    -x ^ (2 * N) ≤ 1 / (1 + x ^ 2) - ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p) ∧
      1 / (1 + x ^ 2) - ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p) ≤ x ^ (2 * N) := by
  have hx : 0 < 1 + x ^ 2 := by positivity
  have key : ∀ N : ℕ, 1 / (1 + x ^ 2) - ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p) =
      (-1) ^ N * (x ^ (2 * N) / (1 + x ^ 2)) := by
    intro N
    induction N with
    | zero => simp
    | succ N ih =>
      rw [sum_range_succ, ← sub_sub, ih]
      field_simp
      ring
  have hxN : 0 ≤ x ^ (2 * N) := by rw [pow_mul]; positivity
  have ht0 : 0 ≤ x ^ (2 * N) / (1 + x ^ 2) := div_nonneg hxN hx.le
  have ht1 : x ^ (2 * N) / (1 + x ^ 2) ≤ x ^ (2 * N) :=
    div_le_self hxN (by nlinarith [sq_nonneg x])
  rw [key N]
  rcases neg_one_pow_eq_or ℝ N with h | h <;> rw [h] <;> constructor <;> linarith

/-- Swapping the two sums: the expanded Riemann sum is `Σ_p (-1)^p · A (2p) n`. -/
theorem sum_split (n N : ℕ) :
    ∑ i ∈ range n, (1 / (n : ℝ)) * ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) / n) ^ (2 * p) =
      ∑ p ∈ range N, (-1 : ℝ) ^ p * A (2 * p) n := by
  simp_rw [mul_sum]
  rw [sum_comm]
  refine sum_congr rfl fun p _ => ?_
  unfold A S
  rw [sum_div, mul_sum]
  refine sum_congr rfl fun i _ => ?_
  ring

/-! ## 4. Putting it together -/

/-- The partial sums `1 - 1/3 + 1/5 - ⋯`, exactly as Mathlib states them. -/
noncomputable def L (N : ℕ) : ℝ := ∑ p ∈ range N, (-1 : ℝ) ^ p / (2 * p + 1)

/-- The Riemann sum is within `N/n + 1/(2N+1)` of the `N`-th partial sum. -/
theorem R_near_L (n N : ℕ) (hn : 0 < n) :
    L N - N / n - 1 / (2 * N + 1) ≤ R n ∧ R n ≤ L N + N / n + 1 / (2 * N + 1) := by
  have h0 : (0 : ℝ) ≤ 1 / n := by positivity
  have hE : R n - ∑ i ∈ range n, (1 / (n : ℝ)) * ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) / n) ^ (2 * p) =
      ∑ i ∈ range n, (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) / n) ^ (2 * p)) := by
    unfold R
    rw [← sum_sub_distrib]
    refine sum_congr rfl fun i _ => ?_
    ring
  have hA : ∑ i ∈ range n, (1 / (n : ℝ)) * ((i : ℝ) / n) ^ (2 * N) = A (2 * N) n := by
    unfold A S
    rw [sum_div]
    refine sum_congr rfl fun i _ => ?_
    ring
  have hlo : -A (2 * N) n ≤ ∑ i ∈ range n, (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) / n) ^ (2 * p)) := by
    rw [← hA, ← sum_neg_distrib]
    exact sum_le_sum fun i _ => by
      have := mul_le_mul_of_nonneg_left (geom_bounds ((i : ℝ) / n) N).1 h0
      linarith
  have hhi : ∑ i ∈ range n, (1 / (n : ℝ)) * (1 / (1 + ((i : ℝ) / n) ^ 2) -
        ∑ p ∈ range N, (-1 : ℝ) ^ p * ((i : ℝ) / n) ^ (2 * p)) ≤ A (2 * N) n := by
    rw [← hA]
    exact sum_le_sum fun i _ => mul_le_mul_of_nonneg_left (geom_bounds ((i : ℝ) / n) N).2 h0
  have hP := sum_split n N
  have hPL : -((N : ℝ) / n) ≤ ∑ p ∈ range N, (-1 : ℝ) ^ p * A (2 * p) n - L N ∧
      ∑ p ∈ range N, (-1 : ℝ) ^ p * A (2 * p) n - L N ≤ (N : ℝ) / n := by
    have hd : ∑ p ∈ range N, (-1 : ℝ) ^ p * A (2 * p) n - L N =
        ∑ p ∈ range N, (-1 : ℝ) ^ p * (A (2 * p) n - 1 / (2 * p + 1)) := by
      unfold L
      rw [← sum_sub_distrib]
      refine sum_congr rfl fun p _ => ?_
      ring
    have hc : ∑ _p ∈ range N, (1 / (n : ℝ)) = N / n := by
      rw [sum_const, card_range, nsmul_eq_mul, mul_one_div]
    have term : ∀ p : ℕ, -(1 / (n : ℝ)) ≤ (-1 : ℝ) ^ p * (A (2 * p) n - 1 / (2 * p + 1)) ∧
        (-1 : ℝ) ^ p * (A (2 * p) n - 1 / (2 * p + 1)) ≤ 1 / n := by
      intro p
      obtain ⟨a1, a2⟩ := A_bounds (2 * p) n hn
      push_cast at a1 a2
      rcases neg_one_pow_eq_or ℝ p with h | h <;> rw [h] <;> constructor <;> linarith
    rw [hd]
    constructor
    · rw [← hc, ← sum_neg_distrib]
      exact sum_le_sum fun p _ => (term p).1
    · rw [← hc]
      exact sum_le_sum fun p _ => (term p).2
  obtain ⟨-, aN⟩ := A_bounds (2 * N) n hn
  push_cast at aN
  constructor <;> linarith [hE, hlo, hhi, hP, hPL.1, hPL.2]

/-- **Mādhava's error bound**: the `N`-th partial sum is within `1/(2N+1)` of
`π/4`. -/
theorem pi_near_L (N : ℕ) : L N - 1 / (2 * N + 1) ≤ π / 4 ∧ π / 4 ≤ L N + 1 / (2 * N + 1) := by
  have key : ∀ n : ℕ, 0 < n →
      L N - 1 / (2 * N + 1) - ((N : ℝ) + 1 / 2) / n ≤ π / 4 ∧
        π / 4 ≤ L N + 1 / (2 * N + 1) + N / n := by
    intro n hn
    obtain ⟨r1, r2⟩ := R_near_L n N hn
    obtain ⟨b1, b2⟩ := R_bounds n hn
    have e : ((N : ℝ) + 1 / 2) / n = N / n + 1 / (2 * n) := by
      rw [add_div, div_div]
    constructor <;> linarith [e]
  have lim : ∀ c d : ℝ, Tendsto (fun n : ℕ => c + d / n) atTop (𝓝 c) := fun c d => by
    simpa using tendsto_const_nhds.add (tendsto_const_div_atTop_nhds_zero_nat d)
  constructor
  · refine ge_of_tendsto (lim (π / 4) ((N : ℝ) + 1 / 2)) (eventually_atTop.2 ⟨1, fun n hn => ?_⟩)
    have := (key n (by omega)).1
    linarith
  · refine ge_of_tendsto (lim (L N + 1 / (2 * N + 1)) N) (eventually_atTop.2 ⟨1, fun n hn => ?_⟩)
    exact (key n (by omega)).2

/-- **Mādhava's series**: `1 - 1/3 + 1/5 - 1/7 + ⋯ = π/4`, stated exactly as
Mathlib's `Real.tendsto_sum_pi_div_four`, but proved by Mādhava's route. -/
theorem madhava_pi :
    Tendsto (fun k => ∑ i ∈ range k, (-1 : ℝ) ^ i / (2 * i + 1)) atTop (𝓝 (π / 4)) := by
  have hlin : Tendsto (fun N : ℕ => 2 * (N : ℝ) + 1) atTop atTop := by
    apply tendsto_atTop_add_const_right
    exact tendsto_natCast_atTop_atTop.const_mul_atTop zero_lt_two
  have h0 : Tendsto (fun N : ℕ => (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 0) :=
    tendsto_inv_atTop_zero.comp hlin
  have lo : Tendsto (fun N : ℕ => π / 4 - (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 (π / 4)) := by
    simpa using tendsto_const_nhds.sub h0
  have hi : Tendsto (fun N : ℕ => π / 4 + (2 * (N : ℝ) + 1)⁻¹) atTop (𝓝 (π / 4)) := by
    simpa using tendsto_const_nhds.add h0
  refine tendsto_of_tendsto_of_tendsto_of_le_of_le lo hi (fun N => ?_) (fun N => ?_)
  · have := (pi_near_L N).2
    simp only [L, one_div] at this
    show π / 4 - (2 * (N : ℝ) + 1)⁻¹ ≤ ∑ i ∈ range N, (-1 : ℝ) ^ i / (2 * i + 1)
    linarith
  · have := (pi_near_L N).1
    simp only [L, one_div] at this
    show ∑ i ∈ range N, (-1 : ℝ) ^ i / (2 * i + 1) ≤ π / 4 + (2 * (N : ℝ) + 1)⁻¹
    linarith

end Madhava
