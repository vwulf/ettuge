import Course

/-!
# Optimising a cost function with autodiff

*Mathematics for Machine Learning, course 2 (calculus), week 1.*

A business buys from two suppliers whose monthly prices `A` and `B` vary. If
it buys a fraction `ω` from A, it pays `f(ω) = ω A + (1 − ω) B` each month, and
the variance of that price,

  `L(ω) = (1/n) Σᵢ (fᵢ(ω) − mean f(ω))²`,

measures the risk. The assignment loads the prices with pandas, evaluates `L`
on a grid of 1001 values of `ω` in a Python loop, and differentiates it with
JAX's `grad`. Here the prices come from the same CSV file through `Frame`, the
whole grid is one `[1001, 50]` tensor, and the derivatives are torch's
autograd.

The grader's values (`w1_unittest.py`) are in `fixtures/cost_min.json`. They
were computed by JAX in single precision, which matters below.
-/

namespace CoursePages.CostMinimization

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/cost_min.json")

/-! ## 1. The prices, from the CSV file -/

def prices : Frame := Frame.ofCsv (include_str "../fixtures/data/prices.csv")

def pA : T := prices.col "price_supplier_a_dollars_per_item"
def pB : T := prices.col "price_supplier_b_dollars_per_item"

/-! ## Checkpoint: the CSV gives the grader's two price series
What to look at: 50 months, columns as named in the file (the dates stay text),
equal to `test_load_and_convert_data`'s arrays. -/

#eval (prices.names, prices.nrows, prices.numeric)
#guard allclose pA (tensor ((expected fx "test_load_and_convert_data" "default_check").get "prices_A"))
#guard allclose pB (tensor ((expected fx "test_load_and_convert_data" "default_check").get "prices_B"))

/-! ## 2. f and L -/

def f (ω : T) : T := ω * pA + (1.0 - ω) * pB

/-- `L` for a single `ω`: numpy's `np.var` (divides by `n`). -/
def L (ω : T) : T := (f ω).var

/-! ## Checkpoint: f(ω) matches the grader at ω = 0, 0.2, 0.8, 1
What to look at: every one of `test_f_of_omega`'s four cases agrees
(`np.allclose`). -/

#eval (names fx "test_f_of_omega").map fun n => num ((input fx "test_f_of_omega" n).get "omega")
#guard (names fx "test_f_of_omega").all fun n =>
  allclose (f (T.scalar (num ((input fx "test_f_of_omega" n).get "omega"))))
    (tensor ((expected fx "test_f_of_omega" n).get "f_of_omega"))

/-!
## 3. The whole grid at once

With `ω` as a column `[N, 1]`, `ω * A + (1 − ω) * B` broadcasts to the
`[N, 50]` matrix of every month's price for every `ω`, and the variance along
the months gives `L` on the whole grid in one call. The derivative uses one
backward pass: `Lᵢ` depends only on `ωᵢ`, so the gradient of `Σᵢ Lᵢ` with
respect to the vector `ω` is the vector of derivatives `L'(ωᵢ)`.
-/

def Lgrid (ω : T) : T :=
  let F := ω.reshape #[-1, 1] * pA.reshape #[1, -1] + (1.0 - ω.reshape #[-1, 1]) * pB.reshape #[1, -1]
  let c := F - F.meanAxis 1 true
  (c * c).meanAxis 1

def dLgrid (ω : T) : T := (T.grads (fun xs => (Lgrid xs[0]!).sum) #[ω])[0]!

def grid : T := T.linspace 0 1 1001
def Ls : T := Lgrid grid
def dLs : T := dLgrid grid

/-- The grader reads `result[i]` from a JAX array, which clamps an index past
the end to the last entry: its 11-point case asks for `i = 11`. -/
def atClamped (v : T) (i : Nat) : Float := v.at1 (Nat.min i (v.numel - 1))

/-! ## Checkpoint: the grid's L matches the grader at its checkpoints
What to look at: torch's `L` at the grader's indices, beside the grader's
numbers, for both the 1001-point and the 11-point grid (with the clamped
index). Within the grader's own tolerance, `abs_tol = 1e-5`. -/

def LChecks (name : String) : Array (Nat × Float) :=
  (arr ((expected fx "test_L_of_omega_array" name).get "L_of_omega_array")).map
    fun c => (nat (c.get "i"), num (c.get "L_of_omega"))

def omegas (test name : String) : T := tensor ((input fx test name).get "omega_array")

#eval (LChecks "default_check").map fun (i, e) => (i, sig (atClamped Ls i) 8, e)
#guard (names fx "test_L_of_omega_array").all fun n =>
  let v := Lgrid (omegas "test_L_of_omega_array" n)
  (LChecks n).all fun (i, e) => close (atClamped v i) e 0 1e-5

/-!
## 4. The derivative, and single precision

The grader's derivatives are JAX's in Float32. At `ω = 0.4` it expects
`−124.38398`; in Float64 torch gives `−124.384`. Both are rounding of the same
number, but they differ by `2·10⁻⁵`, more than the grader's `abs_tol = 1e-5`,
so a correct Float64 solution would fail `test_dLdOmega_of_omega_array`. The
check below therefore uses a relative tolerance of `10⁻⁶`, about Float32's
precision on these values, and the exact values come from rational
arithmetic.

Since the prices are whole numbers, `L` is a quadratic with rational
coefficients: with `D = A − B`, `L(ω) = var B + 2ω cov(B, D) + ω² var D`, so
`L'(ω) = 2 cov(B, D) + 2ω var D`, exactly.
-/

def dLChecks (name : String) : Array (Nat × Float) :=
  (arr ((expected fx "test_dLdOmega_of_omega_array" name).get "dLdOmega_of_omega_array")).map
    fun c => (nat (c.get "i"), num (c.get "dLdOmega_of_omega"))

def ratA : Array Rat := (prices.floats "price_supplier_a_dollars_per_item").map fun x => (x.toUInt64.toNat : Rat)
def ratB : Array Rat := (prices.floats "price_supplier_b_dollars_per_item").map fun x => (x.toUInt64.toNat : Rat)

def ratMean (xs : Array Rat) : Rat := xs.foldl (· + ·) 0 / xs.size
def ratCov (xs ys : Array Rat) : Rat :=
  let mx := ratMean xs; let my := ratMean ys
  ratMean ((xs.zip ys).map fun (x, y) => (x - mx) * (y - my))

def ratD : Array Rat := (ratA.zip ratB).map fun (a, b) => a - b
def exactL (ω : Rat) : Rat := ratCov ratB ratB + 2 * ω * ratCov ratB ratD + ω * ω * ratCov ratD ratD
def exactDL (ω : Rat) : Rat := 2 * ratCov ratB ratD + 2 * ω * ratCov ratD ratD

def ratToFloat (q : Rat) : Float := Float.ofInt q.num / q.den.toFloat

/-! ## Checkpoint: torch's L and L′ are the exact values; the grader's are Float32
What to look at: at `ω = 0, 0.4, 1` the exact `L`, `L′` (as fractions), torch's
values beside them (rounding-level differences), and the grader's Float32
derivatives within `10⁻⁶` relative. -/

#eval [(0 : Rat), 2/5, 1].map fun ω => (exactL ω, exactDL ω)
#eval order (Float.abs (Ls.at1 400 - ratToFloat (exactL (2/5))) + Float.abs (dLs.at1 400 - ratToFloat (exactDL (2/5))))
#guard [(0, (0 : Rat)), (400, 2/5), (1000, 1)].all fun (i, ω) =>
  close (Ls.at1 i) (ratToFloat (exactL ω)) 1e-13 && close (dLs.at1 i) (ratToFloat (exactDL ω)) 1e-13
#eval (dLChecks "default_check").map fun (i, e) => (i, sig (atClamped dLs i) 8, e, let d := atClamped dLs i - e; if Float.abs d < 1e-9 then "< 1e-9" else sig d 2)
#guard (names fx "test_dLdOmega_of_omega_array").all fun n =>
  let v := dLgrid (omegas "test_dLdOmega_of_omega_array" n)
  (dLChecks n).all fun (i, e) => close (atClamped v i) e 1e-6
-- and the grader's own tolerance fails at ω = 0.4 in Float64:
#guard !close (dLs.at1 400) (dLChecks "default_check")[2]!.2 0 1e-5

/-!
## 5. The minimum

The assignment picks the grid point where `|L′|` is smallest. The quadratic's
minimum is exact: `ω* = −cov(B, D) / var D`. Gradient descent with torch's
autograd, on `ω` alone, finds it too.
-/

def ωStar : Rat := -(ratCov ratB ratD) / ratCov ratD ratD
def gridBest : Nat := (dLs.abs * (-1.0)).argmax

def descend (ω : Float) (lr : Float) : Nat → Float
  | 0 => ω
  | k + 1 => descend (ω - lr * T.deriv L ω) lr k

/-! ## Checkpoint: the grid, the closed form and gradient descent agree on ω* ≈ 0.702
What to look at: the best grid point `ω = 0.702`, the exact `ω*` and `L(ω*)`,
and 200 steps of gradient descent (rate 0.002, near `1/L″ = 1/(2 var D) ≈ 0.0024`)
from `ω = 0` landing on `ω*`. -/

#eval (sig (grid.at1 gridBest), sig (ratToFloat ωStar) 10, sig (ratToFloat (exactL ωStar)) 10)
#guard Float.abs (grid.at1 gridBest - ratToFloat ωStar) ≤ 0.0005
#eval sig (descend 0 0.002 200) 10
#guard Float.abs (descend 0 0.002 200 - ratToFloat ωStar) < 1e-9

end CoursePages.CostMinimization
