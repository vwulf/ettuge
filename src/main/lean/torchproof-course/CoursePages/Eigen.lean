import Course

/-!
# Eigenvalues, eigenvectors and a page-rank chain

*Mathematics for Machine Learning, course 1 (linear algebra), week 4.*

The assignment finds eigenvalues and eigenvectors of plane transformations
(a reflection, a shear), then models a tiny web of five pages as a Markov
chain: `P[i, j]` is the probability of following a link from page `j` to page
`i`. Starting from page 4, repeated steps `X ← P X` settle on the stationary
distribution, the eigenvector of `P` for eigenvalue 1.

Here `T.eig` is `torch.linalg.eig` (LAPACK's `geev`, the same routine
`np.linalg.eig` calls) and every step of the chain is a torch matrix product.
The expected values are the grader's (`w4_unittest.py`) and, for the
stationary vector, numpy's own, both in `fixtures/eigen.json`.
-/

namespace CoursePages.Eigen

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/eigen.json")

/-!
## 1. Reflection about the y-axis

`(x, y) ↦ (−x, y)`. The eigenvectors are the axes: `e₁` is flipped
(eigenvalue −1) and `e₂` is kept (eigenvalue 1).
-/

def reflection : T := T.mat #[#[-1, 0], #[0, 1]]

/-- Eigenvalues sorted, real parts (all of these are real). -/
def realEigvals (a : T) : Array Float :=
  (a.eigvals.map (·.1)).qsort (· < ·)

/-- `A v = λ v` for each eigenpair `T.eig` returns, to `tol`. -/
def eigenpairsHold (a : T) (tol : Float := 1e-12) : Bool :=
  let (vals, vecs) := a.eig
  (List.range vals.size).all fun k =>
    let v := vecs.narrow 1 k 1
    (a.mm v - v * vals[k]!.1).maxAbs < tol

/-! ## Checkpoint: the reflection has eigenvalues −1 and 1
What to look at: the matrix is the grader's `A_reflection_yaxis`, its
eigenvalues are `−1, 1`, and `A v = λ v` holds for both eigenvectors. -/

#guard allclose reflection (tensor ((expected fx "test_A_reflection_yaxis" "default_check").get "A_reflection_yaxis"))
#eval realEigvals reflection
#guard realEigvals reflection == #[-1, 1]
#guard eigenpairsHold reflection

/-!
## 2. Shear in the x-direction

`(x, y) ↦ (x + y/2, y)`. Both eigenvalues are 1, but there is only one
eigenvector direction: `A − I` has rank 1, so its null space (the
eigenvectors) is a line. LAPACK still returns two vectors; they are parallel
to within rounding.
-/

def shear : T := T.mat #[#[1, 0.5], #[0, 1]]

/-! ## Checkpoint: the shear has the double eigenvalue 1 and a single eigenvector line
What to look at: eigenvalues `1, 1`; `rank (A − I) = 1`; and the two returned
eigenvectors are (numerically) parallel, so their 2×2 determinant is tiny. -/

#guard allclose shear (tensor ((expected fx "test_A_shear_x" "default_check").get "A_shear_x"))
#eval realEigvals shear
#guard realEigvals shear == #[1, 1]
#guard (shear - T.eye 2).rank == 1
#eval order shear.eig.2.det
#guard Float.abs shear.eig.2.det < 1e-12

/-!
## 3. The page-rank chain

`P` has non-negative entries and every column sums to 1. `X₀` puts the
browser on page 4 (index 3).
-/

def P : T := tensor ((expected fx "test_matrix" "default_check").get "P")
def X₀ : T := tensor ((expected fx "test_matrix" "default_check").get "X0")

/-! ## Checkpoint: P is a column-stochastic matrix
What to look at: the column sums are all 1. -/

#eval (P.sumAxis 0).data.map (sig ·)
#guard (P.sumAxis 0 - (1.0 : Float)).maxAbs < 1e-15

/-- `k` steps of the chain from `x`: `Pᵏ x`, one matrix-vector product each. -/
def steps (x : T) : Nat → T
  | 0 => x
  | k + 1 => P.mm (steps x k)

def X₁ : T := steps X₀ 1
def X₁₀₀ : T := steps X₀ 100

def stationary : T := T.column (floats ((fx.get "numpy").get "stationary"))

/-! ## Checkpoint: after 100 steps the chain sits on numpy's stationary vector
What to look at: one step moves the browser off page 4 according to `P`'s
fourth column; after 100 steps the distribution agrees with the stationary
vector numpy computed from `np.linalg.eig(P)` (normalised to sum 1), and it is
still a probability vector. -/

#eval X₁.data.map (sig ·)
#guard allclose X₁ (P.narrow 1 3 1)
#eval X₁₀₀.data.map (sig ·)
#eval order (X₁₀₀ - stationary).maxAbs
#guard (X₁₀₀ - stationary).maxAbs < 1e-14
#guard Float.abs (X₁₀₀.sum.item - 1) < 1e-14

/-!
## 4. The same vector as an eigenvector

The grader's `test_check_eigenvector` takes the first eigenvector from
`np.linalg.eig(P)` and only checks that `P @ X_inf` has the right shape. Here
the check is the equation itself, `P v = λ v`, for every eigenpair `T.eig`
finds with a real eigenvalue, on the grader's two inputs (the chain `P` and
`[[2, 3], [2, 1]]`, eigenvalues 4 and −1). For `P`, the eigenvector for the
largest eigenvalue, scaled to sum 1, is the stationary vector again.
-/

/-- The eigenvector for the largest real eigenvalue, scaled to sum 1. -/
def perron (a : T) : Float × T :=
  let (vals, vecs) := a.eig
  let k := (List.range vals.size).foldl (fun b k => if vals[k]!.1 > vals[b]!.1 then k else b) 0
  let v := vecs.narrow 1 k 1
  (vals[k]!.1, v / v.sum.item)

def small : T := tensor ((input fx "test_check_eigenvector" "extra_check").get "P")

/-! ## Checkpoint: P v = λ v for the grader's inputs, and λ = 1 gives the stationary vector
What to look at: the largest eigenvalue of `P` is 1 (numpy printed
`0.9999999999999992`); its eigenvector scaled to sum 1 matches the stationary
vector; `[[2, 3], [2, 1]]` has eigenvalues −1 and 4. -/

#eval (sig (perron P).1 16, sig (num ((fx.get "numpy").get "eigenvalue")) 16)
#guard Float.abs ((perron P).1 - 1) < 1e-14
#guard ((perron P).2 - stationary).maxAbs < 1e-14
#guard (P.eig.1.zip (List.range 5).toArray).all fun ((re, im), k) =>
  im != 0 || (P.mm (P.eig.2.narrow 1 k 1) - P.eig.2.narrow 1 k 1 * re).maxAbs < 1e-13
#eval realEigvals small
#guard realEigvals small == #[-1, 4]
#guard eigenpairsHold small

end CoursePages.Eigen
