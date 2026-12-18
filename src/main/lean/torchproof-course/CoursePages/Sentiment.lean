import Course

/-!
# Logistic regression for sentiment, with metrics and cross-validation

*Natural Language Processing, course 1 (classification), week 1; data from
week 2.*

The assignment trains logistic regression on tweets, each reduced to three
numbers `[1, Σ positive counts, Σ negative counts]`, by batch gradient
descent:

  `h = σ(X θ)`, `J = −(1/m) (yᵀ log h + (1 − y)ᵀ log(1 − h))`,
  `θ ← θ − (α/m) Xᵀ (h − y)`.

Here that loop is `LogisticRegression.fitGD`, torch matrix products on whole
batches, checked against the grader (`w1_unittest.py`, in
`fixtures/sentiment.json`). Then it goes past the assignment, to what a
scikit-learn user would do next: train on the course's Naive Bayes features
(week 2's `bayes_features.csv`, every fourth row: 1000 positive and 1000
negative tweets, each scored by its words' positive and negative
log-likelihoods), measure accuracy, precision, recall and F1, and estimate them
by 5-fold cross-validation.
-/

namespace CoursePages.Sentiment

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/sentiment.json")

/-! ## 1. The sigmoid -/

/-! ## Checkpoint: σ at 0, 4.92, −1 and −20 are the grader's
What to look at: torch's `sigmoid` against all four `test_sigmoid` cases,
including the tiny `σ(−20) ≈ 2.06·10⁻⁹`. -/

#eval (names fx "test_sigmoid").map fun n =>
  (n, sig (T.scalar (num ((input fx "test_sigmoid" n).get "z"))).sigmoid.item 10)
#guard (names fx "test_sigmoid").all fun n =>
  close (T.scalar (num ((input fx "test_sigmoid" n).get "z"))).sigmoid.item
    (num (expected fx "test_sigmoid" n)) 1e-12

/-! ## 2. The assignment's gradient descent -/

def gdCase (n : String) : LogisticRegression × Float :=
  let i := (input fx "test_gradientDescent" n).get "input_dict"
  LogisticRegression.fitGD (tensor (i.get "x")) (tensor (i.get "y")) (tensor (i.get "theta"))
    (num (i.get "alpha")) (nat (i.get "num_iters"))

/-! ## Checkpoint: gradient descent reaches the grader's cost and weights
What to look at: for both cases (700 steps on 10 examples, 30 steps on 20),
the final cost `J` and every entry of `θ` agree with `test_gradientDescent`
(which prints θ to 9 digits). -/

#eval (names fx "test_gradientDescent").map fun n =>
  (n, sig (gdCase n).2 12, (gdCase n).1.theta.data.map (sig · 6))
#guard (names fx "test_gradientDescent").all fun n =>
  let e := expected fx "test_gradientDescent" n
  close (gdCase n).2 (num (e.get "J")) 1e-10 &&
  allclose (gdCase n).1.theta (tensor (e.get "theta")) 1e-7 1e-15

/-!
## 3. The gradient, by autograd

The update's `(1/m) Xᵀ (h − y)` is the gradient of the mean log loss `J`.
Torch's autograd confirms it on the grader's larger case, at a nonzero `θ`.
-/

def gx : T := tensor (((input fx "test_gradientDescent" "larger_check").get "input_dict").get "x")
def gy : T := tensor (((input fx "test_gradientDescent" "larger_check").get "input_dict").get "y")
def θ₁ : T := T.column #[0.001, -0.002, 0.003, 0.0005]

def handGrad : T := gx.tr.mm ((gx.mm θ₁).sigmoid - gy) / gx.shape[0]!.toFloat

/-- The mean log loss at `θ`. -/
def J (θ : T) : T :=
  let h := (gx.mm θ).sigmoid
  (-(gy * h.log + (1.0 - gy) * (1.0 - h).log)).mean

def autoGrad : T := (T.grads (fun ps => J ps[0]!) #[θ₁])[0]!

/-! ## Checkpoint: the update direction is the gradient of J
What to look at: the largest relative difference between the hand formula and
autograd, at rounding level. -/

#eval order ((handGrad - autoGrad).maxAbs / autoGrad.maxAbs)
#guard (handGrad - autoGrad).maxAbs / autoGrad.maxAbs < 1e-12

/-!
## 4. Real features: Naive Bayes scores of 2000 tweets

Each tweet has `positive` and `negative` scores (sums of its words'
log-likelihoods under each class). Naive Bayes alone predicts "positive" when
`positive > negative`. Logistic regression learns a weighting of the two, on
standardised features `[1, (pos − μ)/σ, (neg − μ)/σ]`.
-/

def pos : Array Float := floats ((fx.get "data").get "positive")
def neg : Array Float := floats ((fx.get "data").get "negative")
def label : T := T.column (floats ((fx.get "data").get "sentiment"))

def standardise (v : T) : T := (v - v.mean) / v.std
def features : T :=
  T.cat #[T.ones #[pos.size, 1], standardise (T.column pos), standardise (T.column neg)] 1

def nbPredict : T := T.column ((pos.zip neg).map fun (p, n) => if p > n then 1 else 0)

/-- Train on the rows `idx` (rate 1, 500 steps, from θ = 0). -/
def trainOn (idx : Array Nat) : LogisticRegression :=
  (LogisticRegression.fitGD (features.take 0 idx) (label.take 0 idx) (T.zeros #[3, 1]) 1 500).1

def folds : Array (Array Nat × Array Nat) := kFold pos.size 5 42

/-- Train on one fold's training rows, score its held-out rows. -/
def foldScore (f : Array Nat × Array Nat) : Confusion :=
  Confusion.of ((trainOn f.1).predict (features.take 0 f.2)) (label.take 0 f.2)

def cv : Array Confusion := folds.map foldScore

def meanOf (xs : Array Float) : Float := xs.foldl (· + ·) 0 / xs.size.toFloat

/-! ## Checkpoint: 5-fold cross-validation, with accuracy, precision, recall and F1
What to look at: the folds partition the 2000 tweets (each tweet held out
exactly once); the held-out accuracy of every fold and the mean metrics, all
above 0.9; and Naive Bayes's own rule on the same data for comparison. -/

#guard (folds.foldl (fun acc f => acc ++ f.2) #[]).qsort (· < ·) == Array.range 2000
#guard folds.all fun f => f.1.size + f.2.size == 2000

#eval cv.map fun c => sig c.accuracy
#eval (sig (meanOf (cv.map (·.accuracy))), sig (meanOf (cv.map (·.precision))),
  sig (meanOf (cv.map (·.«recall»))), sig (meanOf (cv.map (·.f1))))
#guard cv.all fun c => c.accuracy > 0.9 && c.precision > 0.9 && c.«recall» > 0.9 && c.f1 > 0.9

#eval repr (Confusion.of nbPredict label)
#eval sig (Confusion.of nbPredict label).accuracy

/-! ## Checkpoint: the metrics are sklearn's definitions
What to look at: on the whole dataset, the confusion counts add up to 2000, and
precision, recall and F1 follow from them by `tp/(tp+fp)`, `tp/(tp+fn)` and
their harmonic mean. -/

def whole : Confusion :=
  Confusion.of ((trainOn (Array.range 2000)).predict features) label

#eval repr whole
#guard whole.total == 2000
#guard close whole.precision (whole.tp.toFloat / (whole.tp + whole.fp).toFloat) 1e-15
#guard close whole.f1 (2 / (1 / whole.precision + 1 / whole.«recall»)) 1e-12

end CoursePages.Sentiment
