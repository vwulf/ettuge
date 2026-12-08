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

/-! ## Lean's own zero -/

/-- Lean, like the meadows of Bergstra and Tucker, totalises division with
`a / 0 = 0`. So *Līlāvatī* 47 fails for Lean's own zero: `a · 0 / 0 = 0`, not
`a`. The kept zero of this file is not Lean's `0` but the infinitesimal `ε`. -/
theorem lean_div_zero (a : K) : a / 0 = 0 ∧ a * 0 / 0 = 0 := by
  simp

end Bhaskara
