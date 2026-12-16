import Mathlib.MeasureTheory.Integral.IntervalIntegral.FundThmCalculus
import Mathlib.Analysis.Calculus.Deriv.Polynomial
import Mathlib.Analysis.SpecialFunctions.Exp
import Mathlib.RingTheory.Polynomial.Chebyshev
import ProofFormer.Cheb
import ProofFormer.Proofs.Vec

/-!
# The continuous Funcformer, stated over `ℝ`

The post's `CVector a = Float -> a` read over `ℝ`: functions on `[-1, 1]`, with
integration as the counit. This file proves that the executable Chebyshev
representation of `ProofFormer.Cheb` computes exactly those integrals:

* `chebT_eq`: the recurrence `chebT` is Mathlib's Chebyshev polynomial `T k`;
* `integral_T`: `∫_{-1}^{1} T_k = chebIntT k` (zero for odd `k`, `2/(1-k²)` for even);
* `integral_T_mul_T`: `∫_{-1}^{1} T_j T_k = chebWeight j k`, the weight matrix;
* `CFun.integral_eval_mul_eval`: for any two Chebyshev series,
  `∫_{-1}^{1} f g = CFun.dot f g`, i.e. `aᵀ W b` is exact.

So on polynomials of degree `< n` the continuous dot product, and with it the
kernel application that replaces matrix multiplication, is exact. What is *not*
proved is anything about `Float` rounding, or about how well a truncated series
approximates a non-polynomial function (the ReLU and softmax steps): those are
tested, not proved.
-/

namespace ProofFormer

open Polynomial Polynomial.Chebyshev intervalIntegral

/-- The post's `CVector`: a function of a real position. -/
def CVec (α : Type) := ℝ → α

/-- The Reader applicative, read over `ℝ`. -/
instance : Applicative CVec where
  map f v := fun x => f (v x)
  pure a := fun _ => a
  seq f v := fun x => f x (v () x)

/-- Its counit: integration over `[-1, 1]`. -/
noncomputable instance : Counit CVec ℝ := ⟨fun f => ∫ x in (-1 : ℝ)..1, f x⟩

/-- The generic `dot` on `CVec` is the `L²` inner product on `[-1, 1]`. -/
theorem CVec.dot_eq (f g : CVec ℝ) : dot f g = ∫ x in (-1 : ℝ)..1, f x * g x := rfl

/-! ## The recurrence is Mathlib's `T` -/

theorem chebTPair_eq (x : ℝ) (k : ℕ) :
    chebTPair x k = ((T ℝ k).eval x, (T ℝ (k + 1)).eval x) := by
  induction k with
  | zero => simp [chebTPair]
  | succ k ih =>
    rw [chebTPair, ih]
    have h := T_add_two ℝ (k : ℤ)
    simp only [Prod.mk.injEq]
    refine ⟨by push_cast; rfl, ?_⟩
    have : ((k + 1 : ℕ) : ℤ) + 1 = (k : ℤ) + 2 := by push_cast; ring
    rw [this, h]
    simp [eval_sub, eval_mul]

theorem chebT_eq (x : ℝ) (k : ℕ) : chebT x k = (T ℝ k).eval x := by
  simp [chebT, chebTPair_eq]

/-! ## Integrals of `U` and `T` over `[-1, 1]` -/

theorem integral_eval_derivative (F : ℝ[X]) :
    ∫ x in (-1 : ℝ)..1, (derivative F).eval x = F.eval 1 - F.eval (-1) :=
  integral_eq_sub_of_hasDerivAt (fun x _ => Polynomial.hasDerivAt F x)
    ((Polynomial.differentiable _).continuous.intervalIntegrable _ _)

theorem intervalIntegrable_eval (p : ℝ[X]) :
    IntervalIntegrable (fun x => p.eval x) MeasureTheory.volume (-1) 1 :=
  (Polynomial.differentiable _).continuous.intervalIntegrable _ _

/-- `(m + 1) ∫_{-1}^{1} U_m = T_{m+1}(1) - T_{m+1}(-1)`, since `T_{m+1}' = (m+1) U_m`. -/
theorem integral_U (m : ℕ) :
    ((m : ℝ) + 1) * ∫ x in (-1 : ℝ)..1, (U ℝ m).eval x
      = (T ℝ (m + 1)).eval 1 - (T ℝ (m + 1)).eval (-1) := by
  rw [← intervalIntegral.integral_const_mul, ← integral_eval_derivative]
  congr 1
  funext x
  rw [T_derivative_eq_U]
  simp

theorem T_eval_neg_one_nat (k : ℕ) : (T ℝ k).eval (-1) = (-1) ^ k := by
  rw [T_eval_neg_one]
  rcases Nat.even_or_odd k with hk | hk
  · rw [Int.negOnePow_even _ (by exact_mod_cast hk.natCast), hk.neg_one_pow]; simp
  · rw [Int.negOnePow_odd _ (by exact_mod_cast hk.natCast), hk.neg_one_pow]; simp

theorem integral_U' (m : ℕ) :
    ∫ x in (-1 : ℝ)..1, (U ℝ m).eval x = (1 - (-1) ^ (m + 1)) / ((m : ℝ) + 1) := by
  have h := integral_U m
  have h1 : (T ℝ ((m : ℤ) + 1)).eval 1 = 1 := T_eval_one ℝ _
  have h2 : (T ℝ ((m : ℤ) + 1)).eval (-1) = (-1) ^ (m + 1) := by
    have := T_eval_neg_one_nat (m + 1); push_cast at this; exact this
  rw [h1, h2] at h
  have hm : (m : ℝ) + 1 ≠ 0 := by positivity
  field_simp
  linarith

/-- `∫_{-1}^{1} T_k = chebIntT k`: zero for odd `k`, `2 / (1 - k²)` for even `k`. -/
theorem integral_T (k : ℕ) : ∫ x in (-1 : ℝ)..1, (T ℝ k).eval x = chebIntT k := by
  match k with
  | 0 => simp [chebIntT]; norm_num
  | 1 =>
    have h : ∀ x : ℝ, (T ℝ ((1 : ℕ) : ℤ)).eval x = (derivative (C (1 / 2 : ℝ) * X ^ 2)).eval x := by
      intro x; simp; ring
    simp_rw [h, integral_eval_derivative]
    simp [chebIntT]
  | j + 2 =>
    have h := two_mul_T_eq_U_sub_U ℝ (j : ℤ)
    have hT : ∀ x, (T ℝ ((j + 2 : ℕ) : ℤ)).eval x
        = ((U ℝ ((j + 2 : ℕ) : ℤ)).eval x - (U ℝ (j : ℤ)).eval x) / 2 := by
      intro x
      have := congrArg (fun p => p.eval x) h
      simp only [eval_mul, eval_sub, eval_ofNat] at this
      push_cast
      linarith
    simp_rw [hT]
    rw [intervalIntegral.integral_div, intervalIntegral.integral_sub (intervalIntegrable_eval _)
      (intervalIntegrable_eval _)]
    have e1 := integral_U' (j + 2)
    have e2 := integral_U' j
    push_cast at e1 e2 ⊢
    rw [e1, e2]
    have hj1 : (j : ℝ) + 1 ≠ 0 := by positivity
    have hj3 : (j : ℝ) + 2 + 1 ≠ 0 := by positivity
    unfold chebIntT
    rcases Nat.even_or_odd j with hj | hj
    · have : ¬ (j + 2) % 2 = 1 := by
        rw [Nat.add_mod]; simp [Nat.even_iff.mp hj]
      simp only [this, ↓reduceIte]
      rw [pow_succ, pow_succ, pow_succ, hj.neg_one_pow]
      push_cast
      have hj0 : (0 : ℝ) ≤ j := by positivity
      have hden : (1 : ℝ) - ((j : ℝ) + 2) ^ 2 ≠ 0 := by nlinarith
      field_simp
      ring
    · have : (j + 2) % 2 = 1 := by
        rw [Nat.add_mod]; simp [Nat.odd_iff.mp hj]
      simp only [this, ↓reduceIte]
      rw [pow_succ, pow_succ, pow_succ, hj.neg_one_pow]
      field_simp
      ring

/-- `∫_{-1}^{1} T_j T_k = chebWeight j k`: the weight matrix of the post is exact. -/
theorem integral_T_mul_T (j k : ℕ) :
    ∫ x in (-1 : ℝ)..1, (T ℝ j).eval x * (T ℝ k).eval x = chebWeight j k := by
  have h := T_mul_T ℝ (j : ℤ) (k : ℤ)
  have hprod : ∀ x, (T ℝ j).eval x * (T ℝ k).eval x
      = ((T ℝ ((j + k : ℕ) : ℤ)).eval x + (T ℝ (((j : ℤ) - k).natAbs : ℤ)).eval x) / 2 := by
    intro x
    have := congrArg (fun p => p.eval x) h
    simp only [eval_mul, eval_add, eval_ofNat] at this
    rw [T_natAbs]
    push_cast
    linarith
  simp_rw [hprod]
  rw [intervalIntegral.integral_div, intervalIntegral.integral_add (intervalIntegrable_eval _)
    (intervalIntegrable_eval _), integral_T, integral_T]
  simp [chebWeight]

/-! ## The executable dot product is the integral -/

namespace CFun
variable {n : ℕ}

theorem eval_eq (c : CFun n ℝ) (x : ℝ) : c.eval x = ∑ k, c.coeff.get k * (T ℝ k).eval x := by
  simp [eval, Vec.sumFn_eq, chebT_eq]

/-- For any two Chebyshev series `f`, `g` with `n` coefficients,
`∫_{-1}^{1} f g = CFun.dot f g`: the counit of the post's `CVector` applied to the
pointwise product is computed exactly by `aᵀ W b`. -/
theorem integral_eval_mul_eval (a b : CFun n ℝ) :
    ∫ x in (-1 : ℝ)..1, a.eval x * b.eval x = CFun.dot a b := by
  have hfun : (fun x => a.eval x * b.eval x) = fun x => ∑ j : Fin n, ∑ k : Fin n,
      a.coeff.get j * b.coeff.get k * ((T ℝ j).eval x * (T ℝ k).eval x) := by
    funext x
    rw [eval_eq, eval_eq, Finset.sum_mul_sum]
    exact Finset.sum_congr rfl fun j _ => Finset.sum_congr rfl fun k _ => by ring
  have hc : ∀ (j k : Fin n), Continuous fun x : ℝ =>
      a.coeff.get j * b.coeff.get k * ((T ℝ j).eval x * (T ℝ k).eval x) := fun j k =>
    continuous_const.mul ((Polynomial.differentiable _).continuous.mul (Polynomial.differentiable _).continuous)
  rw [hfun, intervalIntegral.integral_finsetSum fun j _ =>
    (continuous_finsetSum _ fun k _ => hc j k).intervalIntegrable _ _]
  simp only [dot, Vec.sumFn_eq]
  refine Finset.sum_congr rfl fun j _ => ?_
  rw [intervalIntegral.integral_finsetSum fun k _ => (hc j k).intervalIntegrable _ _]
  refine Finset.sum_congr rfl fun k _ => ?_
  rw [intervalIntegral.integral_const_mul, integral_T_mul_T]
  ring

/-- The executable dot product is the spec's: on Chebyshev series, the generic
`dot` of `CVec` (an integral) equals `CFun.dot` (a finite sum). -/
theorem dot_toCVec (a b : CFun n ℝ) :
    ProofFormer.dot (show CVec ℝ from fun x => a.eval x) (fun x => b.eval x) = CFun.dot a b :=
  integral_eval_mul_eval a b

end CFun

/-! ## The real softmax -/

/-- `Real.exp` for the softmax over `ℝ`. -/
noncomputable instance : Exp ℝ := ⟨Real.exp⟩

/-- Scaled dot-product self-attention over `ℝ`, with the real softmax, is
permutation-equivariant. -/
theorem softmax_attention_perm {n dk dv : ℕ} (scale : ℝ) (σ : Equiv.Perm (Fin n))
    (qs ks : Vec n (Vec dk ℝ)) (vs : Vec n (Vec dv ℝ)) :
    attention (softmax scale) (Vec.perm σ qs) (Vec.perm σ ks) (Vec.perm σ vs)
      = Vec.perm σ (attention (softmax scale) qs ks vs) :=
  attention_perm _ (fun σ s => softmax_perm scale σ s) σ qs ks vs

end ProofFormer
