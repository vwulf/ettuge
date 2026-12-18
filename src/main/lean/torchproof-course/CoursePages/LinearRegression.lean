import Course

/-!
# Linear regression three ways

*Mathematics for Machine Learning, course 2 (calculus), week 2.*

The assignment predicts a product's sales from its TV advertising budget (200
markets, `tvmarketing.csv`) with a line `Y = m X + b`, three times: with
`np.polyfit`, with scikit-learn's `LinearRegression`, and by gradient descent on
the sum of squares `E(m, b) = (1/2n) Σ (m Xᵢ + b − Yᵢ)²` after normalising `X`
and `Y`. Here the data comes through `Frame`, the fit is least squares by
LAPACK through torch (`LinearRegression.fit`), and the partial derivatives are
written by hand as the notebook does and also taken from torch's autograd.

The grader's values (`w2_unittest.py`) are in `fixtures/linear_regression.json`.
-/

namespace CoursePages.LinearRegression

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/linear_regression.json")

def adv : Frame := Frame.ofCsv (include_str "../fixtures/data/tvmarketing.csv")
def X : T := adv.col "TV"
def Y : T := adv.col "Sales"

/-! ## Checkpoint: 200 markets, as in the course's copy of the data
What to look at: the two columns and their size, equal to the arrays the
fixture carries. -/

#eval (adv.names, adv.nrows)
#guard allclose X (tensor ((fx.get "data").get "TV")) && allclose Y (tensor ((fx.get "data").get "Sales"))

/-! ## 1. Predicting with a given line -/

def predNumpy (m b : Float) (X : T) : T := m * X + b

/-! ## Checkpoint: pred_numpy matches both grader cases -/

#guard (names fx "test_pred_numpy").all fun n =>
  let i := input fx "test_pred_numpy" n
  allclose (predNumpy (num (i.get "m")) (num (i.get "b")) (tensor (i.get "X")))
    (tensor ((expected fx "test_pred_numpy" n).get "Y"))

/-!
## 2. The least-squares fit (scikit-learn's `LinearRegression`)

sklearn wants a column of features, `X.reshape(-1, 1)`; `fit` solves the least
squares problem for `[X | 1]`.
-/

def model : LinearRegression := LinearRegression.fit (X.reshape #[-1, 1]) Y

/-! ## Checkpoint: slope 0.04753664 and intercept 7.03259355, as sklearn's
What to look at: the coefficients against `test_sklearn_fit` (printed there to
8 digits), and predictions for the grader's budgets (50, 120, 280 and the
extra case) against `test_sklearn_predict`. -/

#eval (sig model.coef.item 10, sig model.intercept 10)
#guard close model.coef.item (tensor ((expected fx "test_sklearn_fit" "default_check").get "coef_")).item 1e-7
#guard close model.intercept (tensor ((expected fx "test_sklearn_fit" "default_check").get "intercept_")).item 1e-7
#guard (names fx "test_sklearn_predict").all fun n =>
  allclose (model.predict ((tensor ((input fx "test_sklearn_predict" n).get "X")).reshape #[-1, 1]))
    ((tensor ((expected fx "test_sklearn_predict" n).get "Y")).reshape #[-1])

/-!
## 3. The cost and its partial derivatives

The notebook normalises both columns with numpy's `np.std` (divides by `n`),
then writes the partial derivatives of `E` by hand:

  `∂E/∂m = (1/n) Σ (m Xᵢ + b − Yᵢ) Xᵢ`,  `∂E/∂b = (1/n) Σ (m Xᵢ + b − Yᵢ)`.

Torch's autograd gives the same two numbers from `E` alone.
-/

def norm (v : T) : T := (v - v.mean) / v.std
def Xn : T := norm X
def Yn : T := norm Y

def E (m b : T) : T := ((m * Xn + b - Yn).square).sum / (2 * Yn.numel).toFloat

def dEdm (m b : Float) : Float := ((m * Xn + b - Yn) * Xn).mean.item
def dEdb (m b : Float) : Float := (m * Xn + b - Yn).mean.item

/-- `(∂E/∂m, ∂E/∂b)` from autograd. -/
def gradE (m b : Float) : Float × Float :=
  let g := T.grads (fun ps => E ps[0]! ps[1]!) #[T.scalar m, T.scalar b]
  (g[0]!.item, g[1]!.item)

/-! ## Checkpoint: hand-written and autograd derivatives agree with the grader
What to look at: at `(m, b) = (0, 0)` and `(1, 5)`, both ways of computing
`(∂E/∂m, ∂E/∂b)` against `test_partial_derivatives` (whose `∂E/∂b` at the origin
is rounding noise around 0, since `Yn` has mean 0). -/

#eval (names fx "test_partial_derivatives").map fun n =>
  let i := input fx "test_partial_derivatives" n
  let (m, b) := (num (i.get "m"), num (i.get "b"))
  (n, sig (dEdm m b) 10, sig (gradE m b).1 10, sig (num ((expected fx "test_partial_derivatives" n).get "dEdm")) 10)
#guard (names fx "test_partial_derivatives").all fun n =>
  let i := input fx "test_partial_derivatives" n
  let e := expected fx "test_partial_derivatives" n
  let (m, b) := (num (i.get "m"), num (i.get "b"))
  close (dEdm m b) (num (e.get "dEdm")) 1e-9 1e-12 && close (dEdb m b) (num (e.get "dEdb")) 1e-9 1e-12 &&
  close (gradE m b).1 (num (e.get "dEdm")) 1e-9 1e-12 && close (gradE m b).2 (num (e.get "dEdb")) 1e-9 1e-12

/-!
## 4. Gradient descent

`m ← m − α ∂E/∂m`, `b ← b − α ∂E/∂b`, updated together, for the grader's two
runs: 1000 steps of `α = 0.001` from `(0, 0)` and 10 steps of `α = 0.01` from
`(1, 5)`.
-/

def gd (step : Float → Float → Float × Float) (m b α : Float) : Nat → Float × Float
  | 0 => (m, b)
  | k + 1 => let (gm, gb) := step m b; gd step (m - α * gm) (b - α * gb) α k

def handStep (m b : Float) : Float × Float := (dEdm m b, dEdb m b)

/-! ## Checkpoint: both runs land on the grader's (m, b), with either gradient
What to look at: `m = 0.4946…` after 1000 small steps (`b` stays at 0 up to
rounding) and `(0.979…, 4.52…)` after 10 larger ones; autograd's steps reach the
same points. -/

#eval (names fx "test_gradient_descent").map fun n =>
  let i := input fx "test_gradient_descent" n
  let r := gd handStep (num (i.get "m")) (num (i.get "b")) (num (i.get "learning_rate")) (nat (i.get "num_iterations"))
  (n, sig r.1 10, if Float.abs r.2 < 1e-12 then order r.2 else sig r.2 10)
#guard (names fx "test_gradient_descent").all fun n =>
  let i := input fx "test_gradient_descent" n
  let e := expected fx "test_gradient_descent" n
  let run (step : Float → Float → Float × Float) :=
    gd step (num (i.get "m")) (num (i.get "b")) (num (i.get "learning_rate")) (nat (i.get "num_iterations"))
  [run handStep, run gradE].all fun (m, b) =>
    close m (num (e.get "m")) 1e-9 1e-12 && close b (num (e.get "b")) 1e-9 1e-12

/-!
## 5. Back to the original units

With a large rate (`α = 1.2`, 30 steps, as in the notebook) gradient descent on
the normalised data reaches the least-squares line; undoing the normalisation
gives the same sales predictions as the fit in section 2.
-/

def mb : Float × Float := gd handStep 0 0 1.2 30

def predictGD (budgets : T) : T :=
  (mb.1 * ((budgets - X.mean) / X.std) + mb.2) * Y.std + Y.mean

def budgets : T := T.vec #[50, 120, 280]

/-! ## Checkpoint: gradient descent and least squares predict the same sales
What to look at: the three predictions both ways, equal to sklearn's
`9.409…, 12.74…, 20.34…`. -/

#eval ((predictGD budgets).data.map (sig ·), (model.predict (budgets.reshape #[-1, 1])).data.map (sig ·))
#guard ((predictGD budgets) - model.predict (budgets.reshape #[-1, 1])).maxAbs < 1e-9

end CoursePages.LinearRegression
