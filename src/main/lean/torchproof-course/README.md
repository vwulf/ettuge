# Coursework on libtorch

Coursera's *Mathematics for Machine Learning* and *Natural Language Processing*
assignments (the copies in vwulf/snippets `src/main/python`), redone in
Lean on libtorch through [torchproof](../torchproof), as Verso literate pages.
Each page follows one assignment, writes its numpy code as torch tensor
expressions, and checks every graded function against the grader's own
expected values with `#guard`, while Lean elaborates the page. The site is
<https://vwulf.github.io/ettuge/FP/torchproof-course-literate/>.

| Page | Assignment | What runs on torch |
|------|------------|--------------------|
| `LinearSystems` | M4ML C1 W2 | `det`, `solve`, Gaussian elimination as whole-row tensor operations |
| `Eigen` | M4ML C1 W4 | `eig` of a reflection and a shear, a page-rank Markov chain |
| `CostMinimization` | M4ML C2 W1 | a CSV frame, the cost on a 1001-point grid in one tensor, autograd derivatives, exact values over `Rat` |
| `LinearRegression` | M4ML C2 W2 | least squares (sklearn-shaped `fit`/`predict`), hand and autograd partial derivatives, gradient descent |
| `TwoLayerNet` | M4ML C2 W3 | forward and backward propagation (hand vs autograd), training |
| `Sentiment` | NLP C1 W1 (+ W2 data) | logistic regression by gradient descent, accuracy/precision/recall/F1, 5-fold cross-validation |
| `Cbow` | NLP C2 W4 | numpy's MT19937 in Lean, CBOW forward/backward, 15 iterations to the grader's pickled weights |

`Course` is the small numpy-shaped layer the pages use: `T` (a tensor as a
value, with broadcasting arithmetic, reductions, LAPACK and autograd), fixture
reading, a CSV `Frame`, numpy's legacy generator (`MT`), sklearn-shaped models
and classification metrics.

Findings along the way, each shown on its page:

- The calculus week 1 grader's derivatives are JAX Float32 values; a correct
  Float64 answer misses one by 2·10⁻⁵, more than the grader's `abs_tol`. Its
  11-point case also reads index 11 of an 11-element array, which only works
  because JAX clamps out-of-range indices.
- The CBOW `get_batches` fills each batch with 128 copies of one window, and
  `back_prop` applies `relu` to `W2ᵀ(ŷ − y)` instead of masking by `h > 0`.
  The page reproduces both (matching the grader's pickled weights to 10⁻¹²),
  then measures them against autograd and trains with real batches.

## Building

```sh
(cd ../torchproof && scripts/build-shim.sh)   # libtorch and the shim, once
lake build                                    # elaborates the pages: every checkpoint runs
scripts/literate.sh                           # renders the HTML (Linux)
```

`fixtures/*.json` were exported once from the graders by `fixtures/export.py`
(see its docstring); nothing here runs Python. `fixtures/data` holds the two
small CSV files the assignments read.
