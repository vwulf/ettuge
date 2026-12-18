# Use Case: Coursework on libtorch

*Dec 18, 2026 · Vishwas*

> The code is in [`src/main/lean/torchproof-course`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/torchproof-course). The seven pages behind this write-up are literate Lean, and libtorch computed every number on them while Lean built them: [Coursework on libtorch](https://vwulf.github.io/ettuge/FP/torchproof-course-literate/). The binding is described in [torchproof, Step by Step](torchproof-step-by-step), and the first use case in [ProofFormer on libtorch](torchproof-use-proofformer).

## Summary {#summary}

The second job for torchproof was ordinary machine learning homework: seven graded assignments from Coursera's *Mathematics for Machine Learning* and *Natural Language Processing*, redone in Lean on libtorch tensors. The originals use numpy, JAX, pandas, scikit-learn and nltk, and loop over elements by hand.

**The problem** has three parts:

- Can numpy-style code be written naturally against torchproof?
- Does it give the grader's answers?
- What does it take to check that without running Python?

**The approach.** Each assignment's unit-test file already holds the grader's expected values, so a script exported them once to JSON fixtures. Each page writes the assignment's code as torch tensor expressions and checks every graded function against those values with `#guard`. Lean runs those checks while it builds the page, and the build fails if one stops holding. There are 38 checkpoints, all passing, and CI runs no Python.

**The result.** Everything matches the graders, including 15 training steps of a word-embedding model, which reproduce the grader's saved weights to 10⁻¹². Two things in the course itself turned out not to be what its text says (sections 4 and 7).

## The toolkit: numpy's habits on torch {#toolkit}

A small Lean library, `Course`, gives the pages numpy's working style:

- **`T`, a tensor as a value.** Every operation returns a new tensor and changes none, so `W1.mm X + b1` reads like `np.dot(W1, X) + b1`. It broadcasts, reduces along an axis, and calls LAPACK through torch for `det`, `solve`, `lstsq` and `eig`.
- **Gradients.** `T.grads f xs` returns torch's autograd gradients of `f` at `xs`. The gradient-tracking inputs are created fresh for each call, following the lesson from the first use case.
- **Data.** Fixture files are embedded into the page when it is built. `Frame` reads a CSV file into named numeric columns, which is all the course ever asks of pandas.
- **numpy's random numbers.** `MT` is numpy's legacy Mersenne Twister written in Lean. `np.random.seed(s)` followed by `np.random.rand` gives the same numbers in Lean, so initial weights come from the seed, as they do in the notebook.
- **scikit-learn's shape.** `LinearRegression` and `LogisticRegression` have `fit` and `predict`. There are confusion-matrix metrics and k-fold splits.

## 1. Linear systems {#s1}

**Problem:** solve a 4 × 4 system with a library call, then again by row reduction. **Solution:** `det` and `solve` give `det A = −17` and `x = (2, 3, 4, 1)`. Elimination is written as whole-row tensor operations: one step clears a column by subtracting an outer product, `M ← M − f pᵀ`, where the notebook loops over individual entries. The reduced form `[I | x]` has the grader's solution as its last column. The product of the pivots gives the determinant again.

## 2. Eigenvectors and a page-rank chain {#s2}

**Problem:** eigenvalues of a reflection and a shear, then the stationary distribution of a five-page Markov chain. **Solution:** `eig` (LAPACK's `geev`, the routine numpy calls too) for the eigenpairs. The shear has eigenvalue 1 twice but only one eigenvector direction, since `rank(A − I) = 1`. A hundred steps of `X ← P X` reach numpy's stationary vector to 10⁻¹⁴. The grader only checked the *shape* of `P v`; the page checks `P v = λ v` itself.

## 3. Minimising a cost with autodiff {#s3}

**Problem:** choose the fraction ω of purchases from supplier A that minimises the variance of the monthly price, `L(ω)`. The notebook evaluates it on 1001 grid points in a Python loop and differentiates it with JAX. **Solution:** the whole grid is a single `[1001, 50]` tensor, and one backward pass gives every derivative at once. Because the prices are whole numbers, `L` is a quadratic with rational coefficients, so the page also computes exact values over `Rat`. The minimum is ω* ≈ 0.7023. The grid search, the exact formula and gradient descent with torch's autograd all find it.

## 4. A finding: the grader was single-precision {#s4}

The grader's expected derivatives came from JAX in Float32. At ω = 0.4 it expects −124.38398, while the exact value is −124.384. The difference, 2·10⁻⁵, is larger than the grader's own tolerance of 10⁻⁵, so a *correct* Float64 answer fails its test. The page checks against the exact values and holds the grader to Float32 precision instead. The same test also reads index 11 of an 11-element array. That only works because JAX clamps out-of-range indices instead of raising an error.

## 5. Linear regression three ways {#s5}

**Problem:** predict sales from TV advertising (200 markets) three ways: with scikit-learn, with hand-derived partial derivatives, and by gradient descent. **Solution:** least squares through `lstsq` matches scikit-learn's slope 0.04753664 and intercept 7.03259355. The hand-written `∂E/∂m` and `∂E/∂b` agree with torch's autograd and with the grader. Gradient descent on normalised data predicts the same sales as least squares once the normalisation is undone.

## 6. A two-layer neural network {#s6}

**Problem:** classify 2000 points from four Gaussian blobs (an XOR-like layout) with two hidden sigmoid units, and backpropagation written by hand. **Solution:** forward propagation, the log loss and the parameter update each match the grader's cases. The hand-written backpropagation agrees with torch's autograd to rounding. Training for 3000 steps reaches 92.5% accuracy; the blobs overlap a little.

## 7. Logistic regression, metrics and cross-validation {#s7}

**Problem:** the NLP assignment trains logistic regression on tweets with a gradient-descent loop. **Solution:** the loop is `LogisticRegression.fitGD`, and it reaches the grader's cost and weights. Autograd confirms that the update direction is the gradient of the cost. The page then goes past the assignment, to what a scikit-learn user would do next. It trains on 2000 tweets' Naive Bayes scores (from the week 2 data), measures accuracy, precision, recall and F1, and runs 5-fold cross-validation. Every fold scores about 0.997 held out, slightly ahead of Naive Bayes's own decision rule (0.9965).

## 8. Word embeddings (CBOW), and two departures from the text {#s8}

**Problem:** train word vectors on Shakespeare (5778 words) with a continuous-bag-of-words model. **Solution:**

- The initial weights come from `MT`, seeded as in the notebook, and match numpy's in every entry.
- Softmax, forward propagation and back propagation match the grader's cases.
- Fifteen training iterations match the grader's saved weights in shape, sum, sum of squares and 64 sampled entries per matrix, to 10⁻¹².

**What the course's code actually does:**

- **Batching.** `get_batches` fills each batch of 128 with *copies of a single window*. Its inner `while` loop appends the same window until the batch is full. The model therefore takes 15 steps on 15 windows, not on 15 × 128.
- **The gradient.** `back_prop` applies `relu` to `W2ᵀ(ŷ − y)`. The chain rule asks for that error masked by where the hidden unit was active, `h > 0`. Against torch's autograd, the course's gradient is right for `W2` and `b2`, and off by about 70% (relative) for `W1` and `b1`.

The page reproduces both so it can match the grader. It then trains as the text intends, with real batches of 128 different windows and autograd's gradient, and the cost falls from 8.8 to 6.8 in 60 steps.

## What this says about torchproof {#takeaways}

- **numpy-style code is pleasant.** It is also usually shorter than the original: grids, batches and row operations become single tensor expressions where the notebooks loop.
- **Autograd is the useful check on hand derivations.** It confirmed four of them, and it found the one that was wrong.
- **Fixtures replace the Python runtime.** Exporting the graders' values once turned each assignment into a self-checking page. Reproducing numpy's random numbers in Lean meant even the training runs need no saved weights.
- **What is missing.** Plotting, a full pandas, and nltk's tokenizer (the fixture keeps the tokens it produced).
