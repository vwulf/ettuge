import Course
import Std.Data.HashMap

/-!
# Word embeddings with a continuous bag of words

*Natural Language Processing, course 2 (probabilistic models), week 4.*

The assignment trains word vectors on Shakespeare (60,996 tokens, 5778
distinct words). The model sees the average of the one-hot vectors of the two
words on each side of a centre word and predicts the centre word:

  `h = relu(W1 x + b1)`, `z = W2 h + b2`, `ŷ = softmax(z)`,

with `N`-dimensional hidden vectors, cross-entropy loss and gradient descent on
batches of 128 windows. Here the model is torch tensors, the initial weights
come from numpy's own generator re-implemented in Lean (`Course.MT`), and the
grader's checks (`w4_unittest.py`, in `fixtures/cbow.json`) cover each step,
including the trained weights after 15 iterations, which the grader kept as
pickles and the fixture keeps as sums and 64 sampled entries per matrix.

Two things in the course's code turn out not to be what the text describes;
both are reproduced faithfully first, then shown and fixed (sections 6 and 7).
-/

namespace CoursePages.Cbow

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/cbow.json")

/-! ## 1. Initial weights from the seed

`initialize_model(N, V, seed)` calls `np.random.seed(seed)` and draws, in
order, `W1` (`N × V`), `W2` (`V × N`), `b1` (`N × 1`) and `b2` (`V × 1`) with
`np.random.rand`. -/

structure Model where
  W1 : T
  W2 : T
  b1 : T
  b2 : T

def Model.toArray (m : Model) : Array T := #[m.W1, m.W2, m.b1, m.b2]
def Model.ofArray (a : Array T) : Model := ⟨a[0]!, a[1]!, a[2]!, a[3]!⟩

def initModel (N V : Nat) (seed : UInt32) : Model :=
  let g := MT.seed seed
  let (w1, g) := g.doubles (N * V)
  let (w2, g) := g.doubles (V * N)
  let (b1, g) := g.doubles N
  let (b2, _) := g.doubles V
  ⟨T.ofArray w1 #[N, V], T.ofArray w2 #[V, N], T.ofArray b1 #[N, 1], T.ofArray b2 #[V, 1]⟩

/-! ## Checkpoint: numpy's generator, re-implemented, gives the grader's initial weights
What to look at: `np.random.seed(1)`'s first draw is the well-known
`0.417022…`; all three `test_initialize_model` cases agree in every entry (the
grader prints 9 digits). -/

#eval (initModel 2 3 1).W1.rows.map (·.map (sig · 9))
#guard (names fx "test_initialize_model").all fun n =>
  let i := input fx "test_initialize_model" n
  let e := expected fx "test_initialize_model" n
  let m := initModel (nat (i.get "N")) (nat (i.get "V")) (nat (i.get "random_seed")).toUInt32
  allclose m.W1 (tensor (e.get "w1")) 1e-7 && allclose m.W2 (tensor (e.get "w2")) 1e-7 &&
  allclose m.b1 (tensor (e.get "b1")) 1e-7 && allclose m.b2 (tensor (e.get "b2")) 1e-7

/-! ## 2. Softmax, forward propagation, the course's back propagation -/

/-- The course's softmax down each column: `exp z / Σ exp z` (no shift by the
maximum, as in the notebook). -/
def softmax0 (z : T) : T := let e := z.exp; e / e.sumAxis 0 true

def forward (m : Model) (x : T) : T × T :=
  let h := (m.W1.mm x + m.b1).relu
  (m.W2.mm h + m.b2, h)

/-- The course's `back_prop`. Note `l1`: the notebook applies `relu` to
`W2ᵀ (ŷ − y)`, where the chain rule asks for the mask `h > 0`. -/
def backCourse (m : Model) (x yhat y h : T) (B : Float) : Model :=
  let l1 := (m.W2.tr.mm (yhat - y)).relu
  ⟨l1.mm x.tr / B, (yhat - y).mm h.tr / B, l1.sumAxis 1 true / B, (yhat - y).sumAxis 1 true / B⟩

/-! ## Checkpoint: softmax, forward_prop and back_prop match the grader
What to look at: both softmax cases, the forward case's `z` and `h`, and both
back-propagation cases' four gradients. -/

#guard (List.range 2).all fun k =>
  let c := caseAt fx "test_softmax" k
  allclose (softmax0 (tensor (c.get "input"))) (tensor (c.get "expected")) 1e-7

def fwdIn : Lean.Json := input fx "test_forward_prop" "default_check"
def fwd : T × T :=
  forward ⟨tensor (fwdIn.get "W1"), tensor (fwdIn.get "W2"), tensor (fwdIn.get "b1"), tensor (fwdIn.get "b2")⟩
    (tensor (fwdIn.get "x"))
#eval (fwd.1.data.map (sig ·), fwd.2.data.map (sig ·))
#guard allclose fwd.1 (tensor (idx (expected fx "test_forward_prop" "default_check") 0)) 1e-7
#guard allclose fwd.2 (tensor (idx (expected fx "test_forward_prop" "default_check") 1)) 1e-7

#guard (List.range 2).all fun k =>
  let c := caseAt fx "test_back_prop" k
  let i := c.get "input"
  let g := backCourse ⟨tensor (i.get "W1"), tensor (i.get "W2"), tensor (i.get "b1"), tensor (i.get "b2")⟩
    (tensor (i.get "x")) (tensor (i.get "yhat")) (tensor (i.get "y")) (tensor (i.get "h")) (num (i.get "batch_size"))
  let e := c.get "expected"
  allclose g.W1 (tensor (e.get "grad_W1")) 1e-7 && allclose g.W2 (tensor (e.get "grad_W2")) 1e-7 &&
  allclose g.b1 (tensor (e.get "grad_b1")) 1e-7 && allclose g.b2 (tensor (e.get "grad_b2")) 1e-7

/-!
## 3. The corpus

The notebook replaces `, ! ? ; -` by `.`, tokenises with nltk, lower-cases and
keeps alphabetic tokens and `.`; the vocabulary is the sorted set of tokens and
a word's index is its position. The fixture keeps the vocabulary and the first
20,000 tokens (more than enough: 15 iterations read 19 of them).
-/

def vocab : Array String := (arr ((fx.get "data").get "vocab")).map str
def tokens : Array String := (arr ((fx.get "data").get "tokens")).map str
def V : Nat := vocab.size

def word2Ind : Std.HashMap String Nat :=
  (vocab.zipIdx).foldl (fun m (w, i) => m.insert w i) {}

/-! ## Checkpoint: 5778 words, sorted, covering the tokens
What to look at: the vocabulary is strictly increasing (so `word2Ind` is the
notebook's), every token kept is in it, and the corpus starts "o for a muse of
fire". -/

#eval (V, num ((fx.get "data").get "num_tokens"), tokens.extract 0 8)
#guard V == 5778
#guard (List.range (V - 1)).all fun i => vocab[i]! < vocab[i + 1]!
#guard tokens.all word2Ind.contains

/-!
## 4. Windows and the course's batches

The context vector `x` for centre `i` has `freq / 4` at each of the four
context words' indices (`get_vectors`), and `y` is the centre word's one-hot.
The course's `get_batches` is

    for x, y in get_vectors(...):
        while len(batch_x) < batch_size:
            batch_x.append(x); batch_y.append(y)
        else:
            yield ...; batch_x = []; batch_y = []

The inner `while` appends the *same* window until the batch is full, so every
batch is 128 copies of one window, and batch `k` is the window centred on token
`k + 2`.
-/

def C : Nat := 2

/-- `(x, y)` for the window centred on token `i`, as columns `[V, 1]`. -/
def window (i : Nat) : T × T := Id.run do
  let ctx := tokens.extract (i - C) i ++ tokens.extract (i + 1) (i + C + 1)
  let mut x := Array.replicate V 0.0
  for w in ctx do
    let freq := (ctx.filter (· == w)).size
    x := x.set! word2Ind[w]! (freq.toFloat / ctx.size.toFloat)
  let y := (Array.replicate V 0.0).set! word2Ind[tokens[i]!]! 1
  return (T.column x, T.column y)

def batchSize : Nat := 128

/-- The course's batch `k`: window `k + C`, repeated. -/
def courseBatch (k : Nat) : T × T :=
  let (x, y) := window (k + C)
  let ones := T.ones #[1, batchSize]
  (x.mm ones, y.mm ones)

/-- A batch of 128 different windows, as the text intends: batch `k` holds
windows `128k + C … 128k + C + 127`. -/
def realBatch (k : Nat) : T × T :=
  let ws := (Array.range batchSize).map fun j => window (k * batchSize + j + C)
  (T.cat (ws.map (·.1)) 1, T.cat (ws.map (·.2)) 1)

/-! ## 5. The course's training loop, reproduced -/

def costOf (y yhat : T) (B : Float) : Float := (-(y * yhat.log).sum / B).item

def courseStep (m : Model) (k : Nat) (α : Float) : Model × Float :=
  let (x, y) := courseBatch k
  let (z, h) := forward m x
  let yhat := softmax0 z
  let g := backCourse m x yhat y h batchSize.toFloat
  (Model.ofArray ((m.toArray.zip g.toArray).map fun (w, d) => w - α * d), costOf y yhat batchSize.toFloat)

def courseTrain (N : Nat) (seed : UInt32) (α : Float) (iters : Nat) : Model × Array Float := Id.run do
  let mut m := initModel N V seed
  let mut costs := #[]
  let mut α := α
  for k in [0:iters] do
    let (m', c) := courseStep m k α
    m := m'
    costs := costs.push c
    if (k + 1) % 100 == 0 then α := α * 0.66
  return (m, costs)

/-- Does `w` match a summary `{shape, sum, sumsq, samples}` of the pickled
weights? -/
def matchesSummary (w : T) (e : Lean.Json) : Bool :=
  let d := w.data
  ((arr (e.get "shape")).map nat == w.shape) &&
  close (d.foldl (· + ·) 0) (num (e.get "sum")) 1e-12 &&
  close (d.foldl (fun s v => s + v * v) 0) (num (e.get "sumsq")) 1e-12 &&
  (arr (e.get "samples")).all fun s => close d[nat (idx s 0)]! (num (idx s 1)) 1e-12

def trained (n : String) : Model × Array Float :=
  let i := input fx "test_gradient_descent" n
  let N := match i.get "N" with | .null => 10 | j => nat j
  courseTrain N (nat (i.get "random_seed")).toUInt32 (num (i.get "alpha")) 15

/-! ## Checkpoint: 15 iterations land on the grader's pickled weights
What to look at: for both cases (`N = 10`, seed 282, `α = 0.03`; `N = 5`, seed
5, `α = 0.01`), every matrix has the pickle's shape, sum, sum of squares and
sampled entries, to `10⁻¹²` relative; and the cost of each batch. -/

#eval (trained "default_check").2.map (sig ·)
#guard (names fx "test_gradient_descent").all fun n =>
  let m := (trained n).1
  let e := expected fx "test_gradient_descent" n
  matchesSummary m.W1 (e.get "W1") && matchesSummary m.W2 (e.get "W2") &&
  matchesSummary m.b1 (e.get "b1") && matchesSummary m.b2 (e.get "b2")

/-!
## 6. The two departures, measured

**The batches.** Because each batch repeats one window, its gradient is that
one window's gradient: the model takes 15 steps on 15 windows, not on
15 × 128. A batch of 128 copies and the single window give the same course
gradient.

**The gradient.** For `h = relu(W1 x + b1)`, the chain rule gives
`∂L/∂(W1 x + b1) = (W2ᵀ (ŷ − y)) ⊙ [h > 0]`. The course's `back_prop` uses
`relu(W2ᵀ (ŷ − y))` instead: it keeps the positive entries of the back-propagated
error rather than the entries where the unit was active. With the course's
initial weights (all positive, so every hidden unit is active), the two differ
wherever `W2ᵀ (ŷ − y)` is negative. Torch's autograd of the cross-entropy gives
the chain rule's answer; it agrees with the course on `W2` and `b2` and not on
`W1` and `b1`.
-/

def m₀ : Model := initModel 10 V 282

def courseGrad (m : Model) (x y : T) : Model :=
  let (z, h) := forward m x
  backCourse m x (softmax0 z) y h x.shape[1]!.toFloat

def autoGrad (m : Model) (x y : T) : Model :=
  Model.ofArray (T.grads (fun ps =>
    let mm := Model.ofArray ps
    let (z, _) := forward mm x
    T.scalar 0 - (y * (z.softmax 0).log).sum / x.shape[1]!.toFloat) m.toArray)

def relGap (a b : T) : Float := (a - b).maxAbs / b.maxAbs

/-! ## Checkpoint: one window, 128 copies, same step; autograd differs only on W1 and b1
What to look at: the course gradient of batch 0 equals that of its single
window; autograd and the course agree on `W2`, `b2` to rounding but differ on
`W1`, `b1` by order 1 (relative); and at those entries the course's value is
the positive part of autograd's. -/

def g128 : Model := courseGrad m₀ (courseBatch 0).1 (courseBatch 0).2
def g1 : Model := courseGrad m₀ (window C).1 (window C).2
def ga : Model := autoGrad m₀ (window C).1 (window C).2

#guard (g128.toArray.zip g1.toArray).all fun (u, v) => relGap u v < 1e-12
#eval (g1.toArray.zip ga.toArray).map fun (u, v) => let r := relGap u v; if r < 1e-12 then order r else sig r 2
#guard relGap g1.W2 ga.W2 < 1e-12 && relGap g1.b2 ga.b2 < 1e-12
#guard relGap g1.b1 ga.b1 > 0.1
#guard (g1.b1 - ga.b1.relu).maxAbs < 1e-12

/-!
## 7. Training as intended

With batches of 128 different windows and autograd's gradient, the same loop
learns: the average cost over the first ten real batches falls as training
proceeds (60 steps at `N = 10` and rate 0.5, cycling through those ten
batches, at build time).
-/

def realStep (m : Model) (k : Nat) (α : Float) : Model :=
  let (x, y) := realBatch k
  Model.ofArray ((m.toArray.zip (autoGrad m x y).toArray).map fun (w, d) => w - α * d)

def heldCost (m : Model) : Float :=
  ((List.range 10).map fun k =>
    let (x, y) := realBatch k
    costOf y (softmax0 (forward m x).1) batchSize.toFloat).foldl (· + ·) 0 / 10

def trainReal (m : Model) (α : Float) (iters : Nat) : Model := Id.run do
  let mut m := m
  for k in [0:iters] do
    m := realStep m (k % 10) α
  return m

def m₆₀ : Model := trainReal m₀ 0.5 60

/-! ## Checkpoint: with real batches and the true gradient the cost falls
What to look at: the mean cross-entropy over ten batches before training
(slightly above chance, `log V ≈ 8.66`) and after 60 steps, which is lower. -/

#eval (sig (heldCost m₀), sig (heldCost m₆₀), sig (Float.log V.toFloat))
#guard heldCost m₆₀ < heldCost m₀

end CoursePages.Cbow
