import Bhaskara.Basic

/-!
# Bhāskara's worked examples, in both readings

Three examples multiply or divide by zero and keep the zero in mind:

* *Līlāvatī* 48: a number times zero, plus half of itself,
  times three, divided by zero, is sixty-three. Answer: fourteen.
* *Bījagaṇita*, Colebrooke's §135: a number divided by zero, plus the number,
  minus nine, squared, plus its own square root, times zero, is ninety.
  Answer: nine.
* *Bījagaṇita*, Colebrooke's §136: a number plus half of itself, times zero,
  squared, plus twice its root, divided by zero, is fifteen. Answer: two.

The infinitesimal reading of `Bhaskara.Basic` reproduces the first answer
exactly. It does not reproduce the other two: there Bhāskara squares a zero he
is keeping in mind and gets the same zero back (`0² = 0`), and `ε² ≠ ε`.
`Bhaskara.no_idempotent_cancel` shows that no associative arithmetic can have
both that and *Līlāvatī* 47's cancellation, unless zero is one.
-/

namespace Bhaskara

set_option linter.unusedSectionVars false

variable {K : Type*} [Field K] [LinearOrder K] [IsStrictOrderedRing K] (z : Kha K)

/-! ## *Līlāvatī* 48: exact -/

/-- The number `x`, times zero, plus its half, times three, divided by zero. -/
def lilavati (x : K) : K := ((khaguna z x + khaguna z x / 2) * 3) / z.ε

theorem lilavati_eq (x : K) : lilavati z x = 9 / 2 * x := by
  rw [lilavati, khaguna]
  field_simp [z.ε_ne_zero]
  ring

/-- Bhāskara's answer, and the only one: `x = 14`. -/
theorem lilavati_63 (x : K) : lilavati z x = 63 ↔ x = 14 := by
  rw [lilavati_eq]
  constructor <;> intro h <;> linarith

/-! ## *Bījagaṇita* §136: the infinitesimal reading gives five, not two -/

/-- The number `x`, plus its half, times zero, squared, plus twice its root,
divided by zero. -/
def bija136 (x : K) : K :=
  ((khaguna z (x + x / 2)) ^ 2 + 2 * khaguna z (x + x / 2)) / z.ε

theorem bija136_eq (x : K) : bija136 z x = 9 / 4 * x ^ 2 * z.ε + 3 * x := by
  rw [bija136, khaguna]
  field_simp [z.ε_ne_zero]
  ring

/-- Bhāskara's answer `2` does not solve it: it would force `ε = 1`. -/
theorem bija136_two : bija136 z (2 : K) ≠ 15 := by
  rw [bija136_eq]
  intro h
  have := z.ε_lt_one
  nlinarith

/-- Every nonnegative solution is five, up to an infinitesimal. -/
theorem bija136_near_five {x : K} (hx : 0 ≤ x) (h : bija136 z x = 15) : Near x 5 := by
  rw [bija136_eq] at h
  have hε := z.pos
  -- `3x = 15 - (9/4) x² ε ≤ 15`, so `x ≤ 5`, and `5 - x = (3/4) x² ε ≤ (75/4) ε`.
  have hx5 : x ≤ 5 := by nlinarith [sq_nonneg x]
  have hd : 5 - x = 3 / 4 * x ^ 2 * z.ε := by linarith
  have hb : 3 / 4 * x ^ 2 * z.ε ≤ 75 / 4 * z.ε := by
    have : x ^ 2 ≤ 25 := by nlinarith
    nlinarith
  intro q hq
  have hl := z.ε_lt_mul (c := 4 / 75) (by norm_num) hq
  push_cast at hl
  rw [abs_sub_comm, abs_of_nonneg (by linarith)]
  calc 5 - x ≤ 75 / 4 * z.ε := by rw [hd]; exact hb
    _ < 75 / 4 * (4 / 75 * q) := by linarith
    _ = q := by ring

/-- Bhāskara's own reading: the zero is squared to zero, so the zeros cancel,
leaving `(9/4) x² + 3x = 15`, whose roots are `2` and `-10/3`. -/
theorem bhaskara136 (x : K) : 9 / 4 * x ^ 2 + 3 * x = 15 ↔ x = 2 ∨ x = -10 / 3 := by
  constructor
  · intro h
    have : (x - 2) * (x + 10 / 3) = 0 := by linear_combination (4 / 9) * h
    rcases mul_eq_zero.mp this with h1 | h1
    · left; linarith
    · right; linarith
  · rintro (rfl | rfl) <;> ring

/-! ## *Bījagaṇita* §135: the infinitesimal reading has no rational solution -/

/-- The number `x`, divided by zero, plus `x`, minus nine; that squared, plus
its root; all times zero. -/
def bija135 (x : K) : K :=
  ((khahara z x + x - 9) ^ 2 + (khahara z x + x - 9)) * z.ε

theorem bija135_eq (x : K) :
    bija135 z x = x ^ 2 / z.ε + (2 * x * (x - 9) + x) + ((x - 9) ^ 2 + (x - 9)) * z.ε := by
  rw [bija135, khahara]
  field_simp [z.ε_ne_zero]
  ring

/-- Bhāskara's answer `9` does not solve it: it would force `ε = 1`. -/
theorem bija135_nine : bija135 z (9 : K) ≠ 90 := by
  rw [bija135_eq]
  intro h
  have hε := z.pos
  have h1 := z.ε_lt_one
  have : (81 : K) = 81 * z.ε := by
    field_simp at h
    nlinarith
  nlinarith

/-- No rational number solves it: for `x ≠ 0` the left side is infinite, and
for `x = 0` it is `72ε`. -/
theorem bija135_none (x : ℚ) : bija135 z (x : K) ≠ 90 := by
  rw [bija135_eq]
  intro h
  have hε := z.pos
  have h1 := z.ε_lt_one
  by_cases hx : x = 0
  · subst hx
    norm_num at h
    nlinarith
  · -- Multiply through by `ε`: `x² = c ε - d ε²`, with `c d` rational.
    set c : ℚ := 90 - (2 * x * (x - 9) + x)
    set d : ℚ := (x - 9) ^ 2 + (x - 9)
    have key : ((x : K)) ^ 2 = (c : K) * z.ε - (d : K) * z.ε ^ 2 := by
      have h' := congrArg (· * z.ε) h
      field_simp at h'
      push_cast [c, d]
      linear_combination h'
    have hx2 : (0 : ℚ) < x ^ 2 := by positivity
    have hcd : (0 : ℚ) < |c| + |d| + 1 := by positivity
    have hl := z.ε_lt_mul hx2 (inv_pos.mpr hcd)
    push_cast at hl
    have hcd' : (0 : K) < |(c : K)| + |(d : K)| + 1 := by positivity
    have hbound : (|(c : K)| + |(d : K)| + 1) * z.ε < (x : K) ^ 2 := by
      calc (|(c : K)| + |(d : K)| + 1) * z.ε
          < (|(c : K)| + |(d : K)| + 1) * ((x : K) ^ 2 * (|(c : K)| + |(d : K)| + 1)⁻¹) :=
            mul_lt_mul_of_pos_left hl hcd'
        _ = (x : K) ^ 2 := by field_simp
    have e1 : (c : K) * z.ε ≤ |(c : K)| * z.ε :=
      mul_le_mul_of_nonneg_right (le_abs_self _) hε.le
    have e2 : -((d : K) * z.ε ^ 2) ≤ |(d : K)| * z.ε ^ 2 := by
      rw [← neg_mul]
      exact mul_le_mul_of_nonneg_right (neg_le_abs _) (by positivity)
    have e3 : |(d : K)| * z.ε ^ 2 ≤ |(d : K)| * z.ε := by
      apply mul_le_mul_of_nonneg_left _ (abs_nonneg _)
      nlinarith
    nlinarith [abs_nonneg (c : K), abs_nonneg (d : K)]

/-- Bhāskara's own reading: `x/0 + x - 9` is the khahara `x/0` (2.20), its
square is `x²/0` (the square of zero is zero), and times zero the zeros cancel,
leaving `x² + x = 90`, whose roots are `9` and `-10`. -/
theorem bhaskara135 (x : K) : x ^ 2 + x = 90 ↔ x = 9 ∨ x = -10 := by
  constructor
  · intro h
    have : (x - 9) * (x + 10) = 0 := by linear_combination h
    rcases mul_eq_zero.mp this with h1 | h1
    · left; linarith
    · right; linarith
  · rintro (rfl | rfl) <;> ring

/-! ## The actual solutions

"No rational solution" is weaker than it sounds: an ordered field with an
infinitesimal has more than rationals in it. Here are the solutions themselves.
Both equations are quadratics with infinitesimal coefficients. Given a square
root `s` of the discriminant (one exists in any real closed field, the surreals
and the hyperreals among them), each has exactly the two roots given below. -/

/-- §136, solved: with `s² = 9 + 135ε`, the solutions are `2(s - 3)/(9ε)` and
`-2(s + 3)/(9ε)`. For `s > 0` the first is `30/(3 + s)`, five up to an
infinitesimal (`Bhaskara.bija136_near_five`); the second is a negative infinite
number, about `-(4/3)ω` (`Bhaskara.bija136_neg_infinite`). -/
theorem bija136_roots {s : K} (hs : s ^ 2 = 9 + 135 * z.ε) (x : K) :
    bija136 z x = 15 ↔ x = 2 * (s - 3) / (9 * z.ε) ∨ x = -2 * (s + 3) / (9 * z.ε) := by
  have hε := z.ε_ne_zero
  have h9 : (9 : K) * z.ε ≠ 0 := mul_ne_zero (by norm_num) hε
  -- `((9/2) ε x + 3)² - s² = 9ε · (B₁₃₆(x) - 15)`
  have e : (9 / 2 * z.ε * x + 3 - s) * (9 / 2 * z.ε * x + 3 + s) =
      9 * z.ε * (bija136 z x - 15) := by
    rw [bija136_eq, show (9 / 2 * z.ε * x + 3 - s) * (9 / 2 * z.ε * x + 3 + s) =
      (9 / 2 * z.ε * x + 3) ^ 2 - s ^ 2 by ring, hs]
    ring
  have key : bija136 z x = 15 ↔ (9 / 2 * z.ε * x + 3 - s) * (9 / 2 * z.ε * x + 3 + s) = 0 := by
    rw [e, mul_eq_zero, sub_eq_zero, or_iff_right h9]
  rw [key, mul_eq_zero]
  apply or_congr
  · constructor
    · intro h; rw [eq_div_iff h9]; linear_combination 2 * h
    · intro h; subst h; field_simp; ring
  · constructor
    · intro h; rw [eq_div_iff h9]; linear_combination 2 * h
    · intro h; subst h; field_simp; ring

/-- §136: the nonnegative root is `5 - (75/4) ε` up to `O(ε²)`: the error lies
between `0` and `(1125/8) ε²`. -/
theorem bija136_expansion {x : K} (hx : 0 ≤ x) (h : bija136 z x = 15) :
    0 ≤ x - (5 - 75 / 4 * z.ε) ∧ x - (5 - 75 / 4 * z.ε) ≤ 1125 / 8 * z.ε ^ 2 := by
  rw [bija136_eq] at h
  have hε := z.pos
  have hx5 : x ≤ 5 := by nlinarith [sq_nonneg x]
  have hd : 5 - x = 3 / 4 * x ^ 2 * z.ε := by linarith
  -- `x - 5 + (75/4) ε = (3/4) ε (5 - x)(5 + x)`
  have e : x - (5 - 75 / 4 * z.ε) = 3 / 4 * z.ε * ((5 - x) * (5 + x)) := by
    linear_combination -1 * hd
  have ha : 5 - x ≤ 75 / 4 * z.ε := by
    have : x ^ 2 ≤ 25 := by nlinarith
    nlinarith
  have hab : (5 - x) * (5 + x) ≤ 75 / 4 * z.ε * 10 :=
    mul_le_mul ha (by linarith) (by linarith) (by linarith)
  rw [e]
  constructor
  · exact mul_nonneg (by linarith) (mul_nonneg (by linarith) (by linarith))
  · nlinarith [mul_le_mul_of_nonneg_left hab (by linarith : (0 : K) ≤ 3 / 4 * z.ε)]

/-- §136: every negative solution is infinite. -/
theorem bija136_neg_infinite {x : K} (h : bija136 z x = 15) (hx : x < 0) : IsInfinite x := by
  rw [bija136_eq] at h
  have hε := z.pos
  intro q
  by_contra hq
  push Not at hq
  rw [abs_of_neg hx] at hq
  have hq2 : (0 : K) < (q : K) ^ 2 + 1 := by positivity
  have hx2 : x ^ 2 ≤ (q : K) ^ 2 := by
    nlinarith [mul_nonneg (by linarith : (0 : K) ≤ q + x) (by linarith : (0 : K) ≤ q - x)]
  -- `ε (q² + 1) < 1`
  have hr : (0 : ℚ) < 1 / (q ^ 2 + 1) := by positivity
  have hl := z.infinitesimal _ hr
  rw [abs_of_pos hε] at hl
  have hr' : ((1 / (q ^ 2 + 1) : ℚ) : K) * ((q : K) ^ 2 + 1) = 1 := by
    push_cast; field_simp
  have h1 : z.ε * ((q : K) ^ 2 + 1) < 1 := by
    calc z.ε * ((q : K) ^ 2 + 1) < ((1 / (q ^ 2 + 1) : ℚ) : K) * ((q : K) ^ 2 + 1) :=
          mul_lt_mul_of_pos_right hl hq2
      _ = 1 := hr'
  -- `(9/4) ε x² = 15 - 3x > 15`, but `ε x² ≤ ε q² < 1`.
  nlinarith [mul_nonneg hε.le (sub_nonneg.mpr hx2)]

/-- §135, as a quadratic: with `y = (1 + ε) x`, the equation is
`y² - 17εy + 72ε² - 90ε = 0`. -/
theorem bija135_quad (x : K) :
    bija135 z x = 90 ↔
      ((1 + z.ε) * x) ^ 2 - 17 * z.ε * ((1 + z.ε) * x) + 72 * z.ε ^ 2 - 90 * z.ε = 0 := by
  have hε := z.ε_ne_zero
  have e : bija135 z x - 90 =
      (((1 + z.ε) * x) ^ 2 - 17 * z.ε * ((1 + z.ε) * x) + 72 * z.ε ^ 2 - 90 * z.ε) / z.ε := by
    rw [bija135_eq]
    field_simp
    ring
  rw [← sub_eq_zero, e, div_eq_zero_iff, or_iff_left hε]

/-- §135, solved: with `s² = ε² + 360ε`, the solutions are
`(17ε ± s) / (2(1 + ε))`. Both are infinitesimal, about `±√(90ε)`
(`Bhaskara.bija135_infinitesimal`, `Bhaskara.bija135_sq_div_near`). -/
theorem bija135_roots {s : K} (hs : s ^ 2 = z.ε ^ 2 + 360 * z.ε) (x : K) :
    bija135 z x = 90 ↔
      x = (17 * z.ε + s) / (2 * (1 + z.ε)) ∨ x = (17 * z.ε - s) / (2 * (1 + z.ε)) := by
  have hε := z.pos
  have h2 : (2 : K) * (1 + z.ε) ≠ 0 := by positivity
  have h4 : (4 : K) ≠ 0 := by norm_num
  -- `(2y - 17ε)² - s² = 4 · (the quadratic)`
  have e : (2 * (1 + z.ε) * x - 17 * z.ε - s) * (2 * (1 + z.ε) * x - 17 * z.ε + s) =
      4 * (((1 + z.ε) * x) ^ 2 - 17 * z.ε * ((1 + z.ε) * x) + 72 * z.ε ^ 2 - 90 * z.ε) := by
    rw [show (2 * (1 + z.ε) * x - 17 * z.ε - s) * (2 * (1 + z.ε) * x - 17 * z.ε + s) =
      (2 * (1 + z.ε) * x - 17 * z.ε) ^ 2 - s ^ 2 by ring, hs]
    ring
  have key : ((1 + z.ε) * x) ^ 2 - 17 * z.ε * ((1 + z.ε) * x) + 72 * z.ε ^ 2 - 90 * z.ε = 0 ↔
      (2 * (1 + z.ε) * x - 17 * z.ε - s) * (2 * (1 + z.ε) * x - 17 * z.ε + s) = 0 := by
    rw [e, mul_eq_zero, or_iff_right h4]
  rw [bija135_quad, key, mul_eq_zero]
  apply or_congr
  · constructor
    · intro h; rw [eq_div_iff h2]; linear_combination h
    · intro h; subst h; field_simp; ring
  · constructor
    · intro h; rw [eq_div_iff h2]; linear_combination h
    · intro h; subst h; field_simp; ring

/-- §135: every solution is infinitesimal. -/
theorem bija135_infinitesimal {x : K} (h : bija135 z x = 90) : IsInfinitesimal x := by
  rw [bija135_quad] at h
  have hε := z.pos
  set y := (1 + z.ε) * x with hy
  -- `|y|² = y² = 17εy - 72ε² + 90ε ≤ 17ε|y| + 90ε`
  have hy2 : |y| ^ 2 ≤ 17 * z.ε * |y| + 90 * z.ε := by
    rw [sq_abs]
    nlinarith [mul_le_mul_of_nonneg_left (le_abs_self y) (by positivity : (0 : K) ≤ 17 * z.ε),
      sq_nonneg z.ε]
  have hxy : |x| ≤ |y| := by
    rw [hy, abs_mul, abs_of_pos (by positivity : (0 : K) < 1 + z.ε)]
    nlinarith [abs_nonneg x]
  intro q hq
  by_contra hc
  push Not at hc
  have hqy : (q : K) ≤ |y| := hc.trans hxy
  have hq' : (0 : K) < q := by exact_mod_cast hq
  have hya : 0 ≤ |y| := abs_nonneg y
  -- `ε < q²/360` and `ε < q/34`
  have hl := z.ε_lt_mul (c := q / 360) (q := q) (by positivity) hq
  push_cast at hl
  have hl' := z.ε_lt_mul (c := 1 / 34) (q := q) (by norm_num) hq
  push_cast at hl'
  -- `q|y| ≤ |y|² ≤ 17ε|y| + 90ε`, `(q/2)|y| ≤ (q - 17ε)|y|`, `q²/2 ≤ (q/2)|y|`:
  -- so `q²/2 ≤ 90ε < q²/4`.
  have ha : (q : K) * |y| ≤ |y| ^ 2 := by nlinarith [mul_le_mul_of_nonneg_right hqy hya]
  have hb : 0 ≤ ((q : K) / 2 - 17 * z.ε) * |y| := mul_nonneg (by linarith) hya
  have hc' : 0 ≤ (q : K) / 2 * (|y| - q) := mul_nonneg (by linarith) (by linarith)
  nlinarith [mul_pos hq' hq']

/-- §135: every solution has `x²/ε` near ninety, that is, `x ≈ ±√(90ε)` to
leading order. -/
theorem bija135_sq_div_near {x : K} (h : bija135 z x = 90) : Near (x ^ 2 / z.ε) 90 := by
  have hx := bija135_infinitesimal z h
  rw [bija135_quad] at h
  have hε := z.pos
  have hε0 := z.ε_ne_zero
  have h1 : (0 : K) < 1 + z.ε := by positivity
  -- `x²/ε - 90 = (17x + 17εx - 252ε - 90ε²) · (1+ε)⁻²`
  have e : x ^ 2 / z.ε - 90 -
      (17 * x + 17 * (z.ε * x) - 252 * z.ε - 90 * (z.ε * z.ε)) * ((1 + z.ε) ^ 2)⁻¹ =
      (((1 + z.ε) * x) ^ 2 - 17 * z.ε * ((1 + z.ε) * x) + 72 * z.ε ^ 2 - 90 * z.ε) /
        (z.ε * (1 + z.ε) ^ 2) := by
    field_simp
    ring
  rw [h, zero_div, sub_eq_zero] at e
  have hinv : |((1 + z.ε) ^ 2)⁻¹| ≤ 1 := by
    rw [abs_of_pos (by positivity)]
    apply inv_le_one_of_one_le₀
    nlinarith
  unfold Near
  rw [e]
  apply IsInfinitesimal.mul_of_abs_le_one _ hinv
  have hεi := z.infinitesimal
  have t1 : IsInfinitesimal (((17 : ℚ) : K) * x) := hx.rat_mul 17
  have t2 : IsInfinitesimal (((17 : ℚ) : K) * (z.ε * x)) := (hεi.mul hx).rat_mul 17
  have t3 : IsInfinitesimal (((252 : ℚ) : K) * z.ε) := hεi.rat_mul 252
  have t4 : IsInfinitesimal (((90 : ℚ) : K) * (z.ε * z.ε)) := (hεi.mul hεi).rat_mul 90
  have := ((t1.add t2).sub t3).sub t4
  push_cast at this
  exact this

/-- §135 in Bhāskara's own shape: with `u = x/ε + x - 9`, the equation is
`u² + u = 90/ε`. It is his `x² + x = 90`, for `u` instead of `x`, with one
khahara left over. -/
theorem bija135_u (x : K) :
    bija135 z x = 90 ↔
      (khahara z x + x - 9) ^ 2 + (khahara z x + x - 9) = khahara z 90 := by
  rw [bija135, show khahara z (90 : K) = 90 / z.ε from rfl, eq_div_iff z.ε_ne_zero]

/-- §135: if `r > 0` and `r² = 90ε`, every solution has `x/r` near `1` or near
`-1`, that is, `x ≈ ±√(90ε)` to leading order. -/
theorem bija135_asymp {x r : K} (hr0 : 0 < r) (hr : r ^ 2 = 90 * z.ε)
    (h : bija135 z x = 90) : Near (x / r) 1 ∨ Near (x / r) (-1) := by
  have hn := bija135_sq_div_near z h
  have hε := z.ε_ne_zero
  have hr' : r ≠ 0 := hr0.ne'
  have h1 : x ^ 2 / z.ε = 90 * (x / r) ^ 2 := by
    rw [div_pow, hr]
    field_simp
  have e : (x / r - 1) * (x / r + 1) = ((1 / 90 : ℚ) : K) * (x ^ 2 / z.ε - 90) := by
    rw [h1]
    push_cast
    ring
  have hw : IsInfinitesimal ((x / r - 1) * (x / r + 1)) := by
    rw [e]
    exact IsInfinitesimal.rat_mul hn (1 / 90)
  set w := x / r with hw_def
  rcases le_or_gt 1 |w + 1| with h1 | h1
  · left
    show IsInfinitesimal (w - 1)
    apply hw.of_abs_le
    rw [abs_mul]
    nlinarith [abs_nonneg (w - 1)]
  · right
    show IsInfinitesimal (w - -1)
    apply hw.of_abs_le
    have h2 : 1 ≤ |w - 1| := by
      have := le_abs_self (w + 1)
      have := neg_le_abs (w - 1)
      linarith
    rw [sub_neg_eq_add, abs_mul]
    nlinarith [abs_nonneg (w + 1)]

/-! ## Why no algebra can have it both ways -/

/-- In any monoid, an element that is its own square and has a right inverse is
`1`. Read `k` as "times zero" and `h` as "divided by zero": *Līlāvatī* 47 says
`k * h = 1`, and the §§135–136 working uses `k * k = k`. Together they make
multiplying by zero the same as multiplying by one. -/
theorem no_idempotent_cancel {M : Type*} [Monoid M] {k h : M}
    (hk : k * k = k) (hc : k * h = 1) : k = 1 := by
  calc k = k * (k * h) := by rw [hc, mul_one]
    _ = k * k * h := (mul_assoc k k h).symm
    _ = 1 := by rw [hk, hc]

/-- The mirror case, for §135, where the khahara is squared: an element that
is its own square and has a left inverse is `1`. Read `h` as "divided by zero"
and `k` as "times zero": `k * h = 1` and `h * h = h` make dividing by zero the
same as dividing by one. -/
theorem no_idempotent_cancel_left {M : Type*} [Monoid M] {k h : M}
    (hh : h * h = h) (hc : k * h = 1) : h = 1 := by
  calc h = (k * h) * h := by rw [hc, one_mul]
    _ = k * (h * h) := mul_assoc k h h
    _ = 1 := by rw [hh, hc]

/-! ## Lean's own zero -/

/-- Lean, like the meadows of Bergstra and Tucker, totalises division with
`a / 0 = 0`. So *Līlāvatī* 47 fails for Lean's own zero: `a · 0 / 0 = 0`, not
`a`. The kept zero of this file is not Lean's `0` but the infinitesimal `ε`. -/
theorem lean_div_zero (a : K) : a / 0 = 0 ∧ a * 0 / 0 = 0 := by
  simp

end Bhaskara
