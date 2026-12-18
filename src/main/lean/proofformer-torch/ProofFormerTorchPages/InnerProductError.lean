import ProofFormerTorch.DotError
import ProofFormerTorch.Fmt

/-!
# Rounding error of the Chebyshev inner product

*The ProofFormer paper's exercise 9, measured exactly, on libtorch.*

The continuous block computes `∫ f g` from the coefficients `a`, `b` of `f` and `g`
as `⟨a, b⟩_W = Σ_{j,k} a_j W_jk b_k`, and the paper proves that this finite sum
*is* the integral, over ℝ (`integral_eval_mul_eval` in `ProofFormer.Proofs.Cheb`). On a computer it runs in
double precision. How far off can it be?

Every double is a rational number, and so is every `W_jk`, so Lean can compute
the exact value of the sum, with no rounding at all, and compare it with what
`CFun.dot` and libtorch return. `ProofFormerTorch.DotError` has the code and the
argument for the bound

  `|computed - ⟨a, b⟩_W| ≤ γ_{2n+2} · Σ_{j,k} |a_j| |W_jk| |b_k|`,  `γ_m = m u / (1 - m u)`,  `u = 2⁻⁵³`,

which holds for ProofFormer's row-by-row loop and for torch's `a · (Ŵ b)` alike.
-/

namespace ProofFormerTorchPages.InnerProductError

open ProofFormer ProofFormer.TorchBackend ProofFormer.TorchBackend.DotError ProofFormer.TorchBackend.Fmt

/-!
## 1. Doubles are rationals

`Float.toRatExact` reads the sign, exponent and mantissa from the bits:
-/

#eval (Float.toRatExact 0.1, Float.toRatExact (-3.5), Float.toRatExact 1e-310)

/-! ## Checkpoint: The exact reading of a double is right
What to look at: `0.1` is not one tenth but the nearest double,
`3602879701896397 / 2⁵⁵`; `-3.5` is `-7/2`; a subnormal is read too. Converting
back gives the same double (checked for normal doubles). -/

#guard Float.toRatExact 0.1 == mkRat 3602879701896397 (2 ^ 55)
#guard Float.toRatExact (-3.5) == -7 / 2
#guard ([0.1, -3.5, 2.0 ^ 60, 1 / 3, -1e-30].all fun x => ratToFloat (Float.toRatExact x) == x)

/-!
## 2. The integral of `x²`, exactly

`x² = (T₀ + T₂)/2`, so with `a = (½, 0, ½)` and `b = (1, 0, 0)` the exact
answer is `∫ x² = 2/3`. All the inputs are exact doubles and `W` is rational,
so the exact sum is exactly `2/3`; the double result is the nearest double or
next to it:
-/

def a₂ : Vec 3 Float := Vec.ofFn fun j => #[0.5, 0, 0.5][j]!
def b₂ : Vec 3 Float := Vec.ofFn fun j => #[1, 0, 0][j]!

#eval (exact a₂ b₂).1
#eval run (measure a₂ b₂)

/-! ## Checkpoint: The exact sum is two thirds
What to look at: the rational `2/3`, and both double results within one unit of
rounding of it. -/

#guard (exact a₂ b₂).1 == 2 / 3
#guard (run (measure a₂ b₂)).lean ≤ 1 && (run (measure a₂ b₂)).torch ≤ 1

/-!
## 3. Random smooth functions

For widths `n` from 4 to 64, over 100 random pairs each, coefficients decaying
like a smooth function's (`a_j = r_j / (1 + j)²`), the worst error of each
evaluation in units of `u · Σ |a||W||b|`, next to the bound's constant `2n + 2`:
-/

def sweep : List (Nat × Float × Float) := run do
  [4, 8, 16, 32, 64].mapM fun n => do
    let (l, t) ← worst n 100
    return (n, l, t)

/-! ## Checkpoint: Both evaluations stay within the bound, with room to spare
What to look at: three columns per width, `CFun.dot`'s worst, torch's worst, and
`2n + 2`. The observed errors grow far more slowly than the bound, like the
square root of the number of terms, as random rounding errors do; torch's blocked
summation does a little better than the left-to-right loop. -/

#eval sweep.map fun (n, l, t) => (n, sig l 2, sig t 2, 2 * n + 2)
#guard sweep.all fun (n, l, t) => l ≤ (2 * n + 2).toFloat && t ≤ (2 * n + 2).toFloat
#guard sweep.all fun (n, l, t) => l ≤ (2 * n + 2).toFloat / 2 && t ≤ (2 * n + 2).toFloat / 2

/-!
The absolute bound is what can be promised: `γ_{2n+2}` is about `1.4e-14` at
`n = 64`, relative to `Σ |a||W||b|`.

## 4. When the integral cancels

The bound is relative to `Σ |a||W||b|`, not to the answer. Take `b` to be a
random `c` with its `W`-projection onto `a` removed, so that `∫ f_a f_b` is a few
roundings away from zero. The absolute error is still within the bound, but the
*relative* error is of order one: the condition number
`Σ |a||W||b| / |⟨a, b⟩_W|` is about `1/u`.
-/

def cancel : Sample := run (let (a, b) := cancelling 16 3; measure a b)

/-! ## Checkpoint: A cancelling integral is computed to absolute, not relative, accuracy
What to look at: the answer is tiny compared with `Σ |a||W||b|` (`ratio`), the
errors in units of `u · Σ |a||W||b|` are still small, and the relative errors
(last pair) are large. -/

#eval (sig cancel.ratio 2, sig cancel.lean 2, sig cancel.torch 2)
#eval (sig cancel.relative.1 2, sig cancel.relative.2 2)
#guard cancel.ratio < 1e-12
#guard cancel.lean ≤ 34 && cancel.torch ≤ 34
#guard cancel.relative.1 > 1e-6

/-!
## What this shows, and what is still open

For the integrals the continuous block computes, double precision loses at
most `γ_{2n+2}` relative to `Σ |a||W||b|`, which is the standard bound for a
dot product of length `2n` (Higham, *Accuracy and Stability of Numerical
Algorithms*, ch. 3); in practice the loss is a few units of rounding. The sum is
exact over ℝ (the paper's theorem), so rounding is the only error in this step.

This is a measurement against exact arithmetic and a paper argument, not a
proof. Lean 4.36's `Float` has a bit-level model (`Float.Model`) but no rounding
lemmas yet, so proving the bound would mean building an IEEE error library first,
or stating the algorithm over an abstract rounding operator `fl` with
`|fl x - x| ≤ u |x|` and proving the bound for that.
-/

end ProofFormerTorchPages.InnerProductError
