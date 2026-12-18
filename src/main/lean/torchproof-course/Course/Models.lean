import Course.T

/-!
# sklearn-shaped models

The course fits models with scikit-learn's `fit` / `predict`. These are the
same shapes over `T`: a model is a record of its fitted parameters, `fit`
returns one, `predict` uses it. Rows are examples, columns are features, as in
sklearn.
-/

namespace Course

/-- `sklearn.linear_model.LinearRegression`: least squares with an intercept. -/
structure LinearRegression where
  coef : T        -- [features]
  intercept : Float

namespace LinearRegression

/-- Fit by least squares on `[X | 1]` (LAPACK `gelsd` through torch). -/
def fit (X y : T) : LinearRegression :=
  let n := X.shape[0]!
  let A := T.cat #[X, T.ones #[n, 1]] 1
  let w := (A.lstsq (y.reshape #[-1, 1])).data
  { coef := T.vec (w.extract 0 (w.size - 1)), intercept := w[w.size - 1]! }

def predict (m : LinearRegression) (X : T) : T :=
  (X.mm (m.coef.reshape #[-1, 1])).reshape #[-1] + m.intercept

end LinearRegression

/-- Logistic regression with an explicit weight vector over the columns of `X`
(include a column of ones for the bias), trained by batch gradient descent on
the mean log loss, as the NLP course does it. -/
structure LogisticRegression where
  theta : T       -- [features, 1]

namespace LogisticRegression

def predictProba (m : LogisticRegression) (X : T) : T := (X.mm m.theta).sigmoid

/-- Labels `1.0` / `0.0`, thresholded at `0.5`. -/
def predict (m : LogisticRegression) (X : T) : T := (m.predictProba X).gtF 0.5

/-- Mean log loss of probabilities `h` against labels `y` (both `[m, 1]`). -/
def logLoss (h y : T) : Float :=
  (-(y * h.log + (1.0 - y) * (1.0 - h).log).mean).item

/-- `iters` steps of `θ ← θ − (α/m) Xᵀ (σ(Xθ) − y)` from `θ₀`. Returns the
model and the cost at the last step's starting point, as the course's
`gradientDescent` does. -/
def fitGD (X y θ₀ : T) (α : Float) (iters : Nat) : LogisticRegression × Float := Id.run do
  let m := X.shape[0]!.toFloat
  let Xt := X.tr
  let mut θ := θ₀
  let mut J := 0
  for _ in [0:iters] do
    let h := (X.mm θ).sigmoid
    J := logLoss h y
    θ := θ - (α / m) * Xt.mm (h - y)
  return (⟨θ⟩, J)

end LogisticRegression
end Course
