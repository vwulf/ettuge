import Course

/-!
# A neural network with one hidden layer

*Mathematics for Machine Learning, course 2 (calculus), week 3.*

The assignment classifies 2000 points in the plane (four Gaussian blobs from
`make_blobs`, two of them labelled 1) with a network of two hidden sigmoid
units and one sigmoid output:

  `Z1 = W1 X + b1`, `A1 = σ(Z1)`, `Z2 = W2 A1 + b2`, `A2 = σ(Z2)`,

trained on the log loss by gradient descent with backpropagation written out
by hand. Here every one of those lines is a torch expression on whole
matrices, the hand-written backpropagation is checked against torch's
autograd, and the grader's values (`w3_unittest.py`, in
`fixtures/two_layer.json`) check each function.
-/

namespace CoursePages.TwoLayerNet

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/two_layer.json")

/-- The dataset: `X` is `[2, 2000]` (one column per point), `Y` is `[1, 2000]`. -/
def X : T := tensor ((fx.get "data").get "X")
def Y : T := tensor ((fx.get "data").get "Y")

/-! ## Checkpoint: the dataset has 2000 points, half of them labelled 1
What to look at: the shapes and the count of 1s (the four blobs have 500
points each; two of them are class 1). -/

#eval (X.shape, Y.shape, Y.sum.item)
#guard X.shape == #[2, 2000] && Y.shape == #[1, 2000] && Y.sum.item == 1000

/-! ## 1. The sigmoid -/

/-! ## Checkpoint: σ(−2), σ(0), σ(3.5) are the grader's -/

#guard (names fx "test_sigmoid").all fun n =>
  close (T.scalar (num ((input fx "test_sigmoid" n).get "z"))).sigmoid.item
    (num ((expected fx "test_sigmoid" n).get "sigmoid")) 1e-12

/-! ## 2. Forward propagation -/

structure Params where
  W1 : T
  b1 : T
  W2 : T
  b2 : T

def Params.ofJson (j : Lean.Json) : Params :=
  ⟨tensor (j.get "W1"), tensor (j.get "b1"), tensor (j.get "W2"), tensor (j.get "b2")⟩

def Params.toArray (p : Params) : Array T := #[p.W1, p.b1, p.W2, p.b2]
def Params.ofArray (a : Array T) : Params := ⟨a[0]!, a[1]!, a[2]!, a[3]!⟩

structure Cache where
  Z1 : T
  A1 : T
  Z2 : T
  A2 : T

def forward (X : T) (p : Params) : Cache :=
  let Z1 := p.W1.mm X + p.b1
  let A1 := Z1.sigmoid
  let Z2 := p.W2.mm A1 + p.b2
  ⟨Z1, A1, Z2, Z2.sigmoid⟩

/-- Do `Z1, A1, Z2, A2` have the grader's shapes and values at its spot checks? -/
def forwardMatches (n : String) : Bool :=
  let i := input fx "test_forward_propagation" n
  let e := expected fx "test_forward_propagation" n
  let c := forward (tensor (i.get "X")) (Params.ofJson (i.get "parameters"))
  [("Z1", c.Z1, "Z1_i_j"), ("A1", c.A1, "A1_i_j"), ("Z2", c.Z2, "Z2_i"), ("A2", c.A2, "A2_i")].all
    fun (name, v, key) =>
      let arrJ := e.get (name ++ "_array")
      (arr (arrJ.get "shape")).map nat == v.shape &&
      (arr (arrJ.get name)).all fun c =>
        let i := nat (c.get "i")
        let got := match c.get "j" with
          | .null => v.at2 0 i
          | j => v.at2 i (nat j)
        close got (num (c.get key))

/-! ## Checkpoint: forward propagation matches all three grader cases
What to look at: `Z1, A1, Z2, A2` have the grader's shapes and values at its
spot checks, for the default weights, changed weights, and a changed 5-point
dataset. -/

#eval names fx "test_forward_propagation"
#guard (names fx "test_forward_propagation").all forwardMatches

/-! ## 3. The cost -/

/-- The mean log loss, as the notebook computes it. -/
def cost (A2 Y : T) : T :=
  (-(Y * A2.log + (1.0 - Y) * (1.0 - A2).log)).sum / Y.shape[1]!.toFloat

def p₀ : Params := Params.ofJson ((input fx "test_forward_propagation" "default_check").get "parameters")

/-! ## Checkpoint: the cost of the untrained network is log 2, and the extra case is 0.5901
What to look at: with tiny initial weights every output is ≈ 0.5, so the cost
is ≈ `log 2 = 0.6931…`, the grader's default value; and the hand-made extra case
gives `0.5901…`. -/

#eval (sig (cost (forward X p₀).A2 Y).item 12, sig (Float.log 2) 12)
#guard close (cost (forward X p₀).A2 Y).item (num ((expected fx "test_compute_cost" "default_check").get "cost"))
#guard close (cost (tensor ((input fx "test_compute_cost" "extra_check").get "A2"))
    (tensor ((input fx "test_compute_cost" "extra_check").get "Y"))).item
  (num ((expected fx "test_compute_cost" "extra_check").get "cost")) 1e-12

/-!
## 4. Backpropagation, by hand and by autograd

The notebook's gradients, for `m` examples:

  `dZ2 = A2 − Y`, `dW2 = dZ2 A1ᵀ / m`, `db2 = Σ dZ2 / m`,
  `dZ1 = W2ᵀ dZ2 ⊙ A1 ⊙ (1 − A1)`, `dW1 = dZ1 Xᵀ / m`, `db1 = Σ dZ1 / m`.

Autograd differentiates `cost (forward X p).A2 Y` directly.
-/

def backward (p : Params) (c : Cache) (X Y : T) : Params :=
  let m := X.shape[1]!.toFloat
  let dZ2 := c.A2 - Y
  let dW2 := dZ2.mm c.A1.tr / m
  let db2 := dZ2.sumAxis 1 true / m
  let dZ1 := p.W2.tr.mm dZ2 * c.A1 * (1.0 - c.A1)
  let dW1 := dZ1.mm X.tr / m
  let db1 := dZ1.sumAxis 1 true / m
  ⟨dW1, db1, dW2, db2⟩

def autogradGrads (p : Params) (X Y : T) : Params :=
  Params.ofArray (T.grads (fun ps => cost (forward X (Params.ofArray ps)).A2 Y) p.toArray)

def gradGap (p : Params) : Float :=
  let h := backward p (forward X p) X Y
  let a := autogradGrads p X Y
  (h.toArray.zip a.toArray).foldl (fun acc (u, v) => max acc ((u - v).maxAbs / (v.maxAbs + 1e-300))) 0

/-! ## Checkpoint: the hand-written gradients are autograd's
What to look at: the largest relative difference over the four gradients, at
the initial weights and at the grader's second set, at rounding level. -/

#eval order (gradGap p₀)
#guard gradGap p₀ < 1e-12
#guard gradGap (Params.ofJson ((input fx "test_forward_propagation" "change_weights_check").get "parameters")) < 1e-12

/-! ## 5. Updating the parameters -/

def update (p g : Params) (lr : Float) : Params :=
  Params.ofArray ((p.toArray.zip g.toArray).map fun (w, d) => w - lr * d)

/-! ## Checkpoint: one update step matches both grader cases (α = 1.2 and 0.1) -/

#guard (names fx "test_update_parameters").all fun n =>
  let i := input fx "test_update_parameters" n
  let g := i.get "grads"
  let p' := update (Params.ofJson (i.get "parameters"))
    ⟨tensor (g.get "dW1"), tensor (g.get "db1"), tensor (g.get "dW2"), tensor (g.get "db2")⟩ (num (i.get "learning_rate"))
  (p'.toArray.zip (Params.ofJson ((expected fx "test_update_parameters" n).get "parameters")).toArray).all
    fun (u, v) => allclose u v

/-!
## 6. Training, and predicting

The notebook's `nn_model` draws its initial weights from `np.random.randn`;
here training starts from the grader's default weights `p₀`, with the
notebook's rate `α = 1.2`. Prediction is `A2 > 0.5`.
-/

def train (p : Params) (lr : Float) : Nat → Params
  | 0 => p
  | k + 1 => train (update p (backward p (forward X p) X Y) lr) lr k

def predict (X : T) (p : Params) : T := (forward X p).A2.gtF 0.5

def trained : Params := train p₀ 1.2 3000

def accuracy (p : Params) : Float := (Confusion.of (predict X p) Y).accuracy

/-! ## Checkpoint: 3000 steps separate the blobs, and predict matches the grader
What to look at: the cost falls from log 2 to about 0.2 (the notebook's own
run, from its random start, ended at 0.190, still oscillating at this rate)
and the training accuracy is above 90% (the blobs overlap a little); the grader's two `test_predict` cases (with its own
trained weights) give its expected labels. -/

#eval (sig (cost (forward X trained).A2 Y).item, sig (accuracy trained))
#guard (cost (forward X trained).A2 Y).item < 0.25
#guard accuracy trained > 0.9
#guard (names fx "test_predict").all fun n =>
  let i := input fx "test_predict" n
  allclose (predict (tensor (i.get "X")) (Params.ofJson (i.get "parameters")))
    (tensor ((expected fx "test_predict" n).get "predictions"))

end CoursePages.TwoLayerNet
