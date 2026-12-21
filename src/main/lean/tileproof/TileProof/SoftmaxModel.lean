import TileProof.SoftmaxExact

/-!
# `ExactSoftmax` has a model

`ExactSoftmax` asks for a lot at once: the laws of `Exact` on every value,
`-∞` among the values, and an exponential with `exp (-∞ - a) = 0`. This file
checks that the laws are consistent, so `attentionRes_eq_hlo` is not
vacuous: the field with four elements, `𝔽₄ = {0, 1, ω, ω²}`, is a model,
with `{0, 1}` as the ordinary numbers, `ω` as `-∞`, `exp = 1` on the
ordinary numbers and `0` elsewhere, and `x / 0 = 0`.

The intended model is `ℝ ∪ {-∞}`, which needs Mathlib. The laws hold here by
case analysis (`decide`), except that the IR writes its literals as
`Float`s, and core Lean cannot evaluate `Float` comparisons in proofs: the
two facts `ofFloat 0 = 0` and `ofFloat (-∞) = ω` use `native_decide`, so this
file (and only this file) also trusts the compiled code: each `native_decide`
adds an axiom, listed below. No theorem elsewhere uses this file.
-/

namespace TileProof.SoftmaxModel

open TileProof TileProof.AttentionExact TileProof.SoftmaxExact

/-- `𝔽₄`: `z = 0`, `o = 1`, `w = ω`, `w2 = ω² = ω + 1`. -/
inductive F4 | z | o | w | w2
  deriving DecidableEq, Repr

namespace F4

/-- The two bits of `a + bω`. -/
def bits : F4 → Bool × Bool
  | z => (false, false) | o => (true, false) | w => (false, true) | w2 => (true, true)

def ofBits : Bool × Bool → F4
  | (false, false) => z | (true, false) => o | (false, true) => w | (true, true) => w2

def add (x y : F4) : F4 := ofBits (xor (bits x).1 (bits y).1, xor (bits x).2 (bits y).2)

/-- `ω² = ω + 1`. -/
def mul : F4 → F4 → F4
  | z, _ => z | _, z => z
  | o, y => y | y, o => y
  | w, w => w2 | w, w2 => o | w2, w => o | w2, w2 => w

def inv : F4 → F4
  | z => z | o => o | w => w2 | w2 => w

def isFin : F4 → Bool
  | z => true | o => true | _ => false

instance : Scalar F4 where
  add := add
  sub := add
  mul := mul
  div x y := mul x (inv y)
  zero := z
  lt x y := x == w && isFin y
  exp x := if isFin x then o else z
  sqrt x := x
  ofFloat f := if f < 0 then w else z

theorem ofFloat_zero : Scalar.ofFloat (0 : Float) = (Scalar.zero : F4) := by native_decide
theorem ofFloat_ninf : Scalar.ofFloat (-Float.inf) = (w : F4) := by native_decide

theorem ninf_eq : (ninf : F4) = w := ofFloat_ninf

instance : ExactSoftmax F4 where
  add_assoc := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  add_comm := by intro a b; cases a <;> cases b <;> decide
  zero_add := by intro a; cases a <;> decide
  mul_comm := by intro a b; cases a <;> cases b <;> decide
  mul_zero := by intro a; cases a <;> decide
  ofFloat_zero := ofFloat_zero
  fin x := isFin x = true
  fin_zero := rfl
  fin_add := by intro a b; cases a <;> cases b <;> decide
  fin_sub := by intro a b; cases a <;> cases b <;> decide
  fin_mul := by intro a b; cases a <;> cases b <;> decide
  fin_div := by intro a b; cases a <;> cases b <;> decide
  fin_exp := by intro a; cases a <;> decide
  ninf_not_fin := by rw [ninf_eq]; decide
  lt_ninf_fin := by rw [ninf_eq]; intro a; cases a <;> decide
  lt_fin_ninf := by rw [ninf_eq]; intro a; cases a <;> decide
  exp_ninf_sub := by rw [ninf_eq]; intro a; cases a <;> decide
  exp_sub_mul := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  exp_ne_zero := by intro a; cases a <;> decide
  sub_zero := by intro a; cases a <;> decide
  mul_assoc := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  add_mul := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  add_div := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  zero_div := by intro a; cases a <;> decide
  mul_div := by intro a b c; cases a <;> cases b <;> cases c <;> decide
  mul_div_mul_left := by intro a b c; cases a <;> cases b <;> cases c <;> decide

/-- The model, to print its axioms: the standard three and one for each
`native_decide`. -/
@[reducible] def model : ExactSoftmax F4 := inferInstance

end F4

end TileProof.SoftmaxModel

/--
info: 'TileProof.SoftmaxModel.F4.model' depends on axioms: [propext,
 Classical.choice,
 Quot.sound,
 TileProof.SoftmaxModel.F4.ofFloat_ninf._native.native_decide.ax_1_1,
 TileProof.SoftmaxModel.F4.ofFloat_zero._native.native_decide.ax_1_1]
-/
#guard_msgs in #print axioms TileProof.SoftmaxModel.F4.model
