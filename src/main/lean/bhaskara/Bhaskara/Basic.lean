import Mathlib.Algebra.Order.Field.Basic
import Mathlib.Data.Rat.Cast.Order
import Mathlib.Data.Rat.Cast.Lemmas
import Mathlib.Tactic.FieldSimp
import Mathlib.Tactic.LinearCombination
import Mathlib.Tactic.NormNum
import Mathlib.Tactic.Linarith
import Mathlib.Tactic.Positivity
import Mathlib.Tactic.Ring

/-!
# Bhāskara's zero, read in an ordered field with an infinitesimal

Bhāskara II (*Līlāvatī* 46–47, *Bījagaṇita* 2.18–2.20) uses zero in two ways.
Added, subtracted or raised to a power, it is plain zero. As a multiplier or
a divisor, it is a quantity to be *kept in mind* until the calculation is
finished: a number times zero is a *khaguṇa*, a number divided by zero is a
*khahara*, and a khaguṇa later divided by zero gives the number back.

This file reads the second kind of zero as a positive infinitesimal `ε` in an
ordered field `K`. The surreal numbers are the universal such field (there
`ε = 1/ω`); Mathlib's hyperreals are another (see `Bhaskara.Hyperreal`). Every
theorem here holds in all of them, because it assumes only an ordered field
with a positive infinitesimal.

Infinitesimal and infinite are stated against the rationals, Bhāskara's
numbers: `x` is infinitesimal if `|x| < q` for every rational `q > 0`.
-/

namespace Bhaskara

set_option linter.unusedSectionVars false

variable {K : Type*} [Field K] [LinearOrder K] [IsStrictOrderedRing K]

/-- `x` is infinitesimal: smaller in size than every positive rational. -/
def IsInfinitesimal (x : K) : Prop := ∀ q : ℚ, 0 < q → |x| < q

/-- `x` is infinite: larger in size than every rational. -/
def IsInfinite (x : K) : Prop := ∀ q : ℚ, (q : K) < |x|

/-- `x` and `y` are equal up to an infinitesimal: `x - y` is infinitesimal.
For finite quantities this is "same standard part". -/
def Near (x y : K) : Prop := IsInfinitesimal (x - y)

/-- `x` and `y` agree to leading order: their ratio is `1` plus an
infinitesimal. This is how Bhāskara's "the khahara is not changed" is read
here (`Bhaskara.khahara_add`). -/
def Asymp (x y : K) : Prop := IsInfinitesimal (x / y - 1)

/-- The zero that Bhāskara keeps in mind: a positive infinitesimal. -/
structure Kha (K : Type*) [Field K] [LinearOrder K] [IsStrictOrderedRing K] where
  /-- The infinitesimal itself (`1/ω` in the surreals). -/
  ε : K
  pos : 0 < ε
  infinitesimal : IsInfinitesimal ε

variable (z : Kha K)

/-- *khaguṇa*: `a` with zero for its multiplier, `a · ε`. -/
def khaguna (a : K) : K := a * z.ε

/-- *khahara*: `a` with zero for its divisor, `a / ε` (that is, `a · ω`). -/
def khahara (a : K) : K := a / z.ε

theorem Kha.ε_ne_zero : z.ε ≠ 0 := z.pos.ne'

/-- The infinitesimal is below every positive rational, `1` in particular. -/
theorem Kha.ε_lt_one : z.ε < 1 := by
  have h := z.infinitesimal 1 one_pos
  rwa [abs_of_pos z.pos, Rat.cast_one] at h

/-- A positive infinitesimal is below `c · q` for every rational `c, q > 0`. -/
theorem Kha.ε_lt_mul {c q : ℚ} (hc : 0 < c) (hq : 0 < q) : z.ε < (c : K) * q := by
  have h := z.infinitesimal (c * q) (mul_pos hc hq)
  rwa [abs_of_pos z.pos, Rat.cast_mul] at h

/-! ## Arithmetic of infinitesimals -/

theorem IsInfinitesimal.add {a b : K} (ha : IsInfinitesimal a) (hb : IsInfinitesimal b) :
    IsInfinitesimal (a + b) := by
  intro q hq
  have h1 := ha (q / 2) (by positivity)
  have h2 := hb (q / 2) (by positivity)
  push_cast at h1 h2
  calc |a + b| ≤ |a| + |b| := abs_add_le a b
    _ < (q : K) / 2 + q / 2 := add_lt_add h1 h2
    _ = q := by ring

theorem IsInfinitesimal.neg {a : K} (ha : IsInfinitesimal a) : IsInfinitesimal (-a) := by
  intro q hq
  rw [abs_neg]
  exact ha q hq

theorem IsInfinitesimal.sub {a b : K} (ha : IsInfinitesimal a) (hb : IsInfinitesimal b) :
    IsInfinitesimal (a - b) := by
  rw [sub_eq_add_neg]
  exact ha.add hb.neg

/-- A rational multiple of an infinitesimal is infinitesimal. -/
theorem IsInfinitesimal.rat_mul {a : K} (ha : IsInfinitesimal a) (c : ℚ) :
    IsInfinitesimal ((c : K) * a) := by
  intro q hq
  have hc : 0 < |c| + 1 := by positivity
  have h := ha (q / (|c| + 1)) (div_pos hq hc)
  push_cast at h
  have hc' : (0 : K) < |(c : K)| + 1 := by positivity
  rw [abs_mul]
  calc |(c : K)| * |a| ≤ (|(c : K)| + 1) * |a| := by nlinarith [abs_nonneg a]
    _ < (|(c : K)| + 1) * ((q : K) / (|(c : K)| + 1)) := mul_lt_mul_of_pos_left h hc'
    _ = q := by field_simp

/-- An infinitesimal times a quantity of size at most one is infinitesimal. -/
theorem IsInfinitesimal.mul_of_abs_le_one {a b : K} (ha : IsInfinitesimal a) (hb : |b| ≤ 1) :
    IsInfinitesimal (a * b) := by
  intro q hq
  have h := ha q hq
  rw [abs_mul]
  calc |a| * |b| ≤ |a| * 1 := mul_le_mul_of_nonneg_left hb (abs_nonneg a)
    _ = |a| := mul_one _
    _ < q := h

/-- An infinitesimal is below one in size. -/
theorem IsInfinitesimal.abs_lt_one {a : K} (ha : IsInfinitesimal a) : |a| < 1 := by
  have h := ha 1 one_pos
  rwa [Rat.cast_one] at h

theorem IsInfinitesimal.mul {a b : K} (ha : IsInfinitesimal a) (hb : IsInfinitesimal b) :
    IsInfinitesimal (a * b) :=
  ha.mul_of_abs_le_one hb.abs_lt_one.le

/-- Anything no larger in absolute value than an infinitesimal is infinitesimal. -/
theorem IsInfinitesimal.of_abs_le {a b : K} (ha : IsInfinitesimal a) (h : |b| ≤ |a|) :
    IsInfinitesimal b :=
  fun q hq => h.trans_lt (ha q hq)

/-! ## The rules for plain zero (*Līlāvatī* 46–47; *Bījagaṇita*, Colebrooke's §§12–15) -/

/-- "In addition, zero makes the sum equal to the additive." -/
theorem add_kha (a : K) : a + 0 = a := add_zero a

/-- Subtracting zero leaves a number unchanged. -/
theorem sub_kha (a : K) : a - 0 = a := sub_zero a

/-- Subtracting a number from zero reverses its sign. -/
theorem kha_sub (a : K) : 0 - a = -a := zero_sub a

/-- "In involution and evolution the result is zero": the square and the cube
of zero are zero, and zero is the only square root and cube root of zero. -/
theorem kha_pow : (0 : K) ^ 2 = 0 ∧ (0 : K) ^ 3 = 0 ∧
    (∀ x : K, x ^ 2 = 0 ↔ x = 0) ∧ (∀ x : K, x ^ 3 = 0 ↔ x = 0) := by
  refine ⟨by ring, by ring, fun x => ?_, fun x => ?_⟩ <;> simp

/-! ## The rules for zero kept in mind (*Līlāvatī* 46–47, *Bījagaṇita* 2.18) -/

/-- A *khaguṇa* "is zero": `a · ε` is infinitesimal, for every rational `a`. -/
theorem khaguna_infinitesimal (a : ℚ) : IsInfinitesimal (khaguna z (a : K)) := by
  intro q hq
  have hb : 0 < |a| + 1 := by positivity
  have h := z.ε_lt_mul (inv_pos.mpr hb) hq
  have hb' : (0 : K) < |(a : K)| + 1 := by positivity
  have e : |khaguna z (a : K)| = |(a : K)| * z.ε := by
    rw [khaguna, abs_mul, abs_of_pos z.pos]
  rw [e]
  calc |(a : K)| * z.ε ≤ (|(a : K)| + 1) * z.ε := by
        have := z.pos; nlinarith [abs_nonneg (a : K)]
    _ < (|(a : K)| + 1) * (((|a| + 1)⁻¹ : ℚ) * q : K) := by
        exact mul_lt_mul_of_pos_left h hb'
    _ = q := by
        push_cast
        field_simp

/-- A *khahara* is infinite: `a / ε` exceeds every rational, for `a ≠ 0`. -/
theorem khahara_infinite {a : ℚ} (ha : a ≠ 0) : IsInfinite (khahara z (a : K)) := by
  intro q
  have hq : 0 < |q| + 1 := by positivity
  have hpa : 0 < |a| := abs_pos.mpr ha
  -- ε < |a| / (|q| + 1)
  have h := z.ε_lt_mul hpa (inv_pos.mpr hq)
  have hpa' : (0 : K) < |(a : K)| := by exact_mod_cast hpa
  have hq' : (0 : K) < |(q : K)| + 1 := by positivity
  have e : |khahara z (a : K)| = |(a : K)| / z.ε := by
    rw [khahara, abs_div, abs_of_pos z.pos]
  rw [e, lt_div_iff₀ z.pos]
  push_cast at h
  calc (q : K) * z.ε ≤ |(q : K)| * z.ε := by
        have := z.pos; nlinarith [le_abs_self (q : K)]
    _ < (|(q : K)| + 1) * z.ε := by nlinarith [z.pos]
    _ < (|(q : K)| + 1) * (|(a : K)| * (|(q : K)| + 1)⁻¹) := by
        exact mul_lt_mul_of_pos_left h hq'
    _ = |(a : K)| := by field_simp

/-- *Līlāvatī* 47: "if a number has zero for multiplier, and zero for divisor,
it is unchanged." Exact, not approximate. -/
theorem khaguna_div (a : K) : khaguna z a / z.ε = a := by
  rw [khaguna, mul_div_assoc, div_self z.ε_ne_zero, mul_one]

/-- The same, read as `ε · ω = 1`: a khaguṇa times a khahara. -/
theorem khaguna_mul_khahara (a b : K) : khaguna z a * khahara z b = a * b := by
  rw [khaguna, khahara]
  field_simp [z.ε_ne_zero]

/-! ## *Bījagaṇita* 2.20: the khahara is not changed -/

/-- Taken literally, the rule is false: adding a nonzero `b` to a khahara
changes it. -/
theorem khahara_add_ne (a : K) {b : K} (hb : b ≠ 0) : khahara z a + b ≠ khahara z a := by
  intro h
  exact hb (by linarith)

/-- Read as "to leading order", it holds: `a/ε + b` and `a/ε` have ratio `1`
plus an infinitesimal, for rationals `a ≠ 0` and `b`. -/
theorem khahara_add {a : ℚ} (ha : a ≠ 0) (b : ℚ) :
    Asymp (khahara z (a : K) + b) (khahara z (a : K)) := by
  have ha' : (a : K) ≠ 0 := by exact_mod_cast ha
  have e : (khahara z (a : K) + b) / khahara z (a : K) - 1 = khaguna z ((b / a : ℚ) : K) := by
    rw [khahara, khaguna]
    push_cast
    field_simp [z.ε_ne_zero]
    ring
  unfold Asymp
  rw [e]
  exact khaguna_infinitesimal z _

/-- And subtracting: `a/ε - b` agrees with `a/ε` to leading order. -/
theorem khahara_sub {a : ℚ} (ha : a ≠ 0) (b : ℚ) :
    Asymp (khahara z (a : K) - b) (khahara z (a : K)) := by
  have := khahara_add z ha (-b)
  simpa [sub_eq_add_neg] using this

/-! ## Where the reading strains: powers of a kept zero -/

/-- *Līlāvatī* 46 says the square of zero is zero. For the kept zero it is not:
`ε² ≠ ε`. (This matters in the *Bījagaṇita* examples; see `Bhaskara.Bija`.) -/
theorem ε_sq_ne : z.ε ^ 2 ≠ z.ε := by
  intro h
  have h1 := z.ε_lt_one
  have h2 := z.pos
  nlinarith

/-- But `ε²` is still infinitesimal, so after standard parts the square of
zero is zero. -/
theorem ε_sq_infinitesimal : IsInfinitesimal (z.ε ^ 2) := by
  intro q hq
  have h1 := z.ε_lt_one
  have h2 := z.pos
  have h3 := z.infinitesimal q hq
  rw [abs_of_pos h2] at h3
  rw [abs_of_pos (by positivity)]
  nlinarith

end Bhaskara
