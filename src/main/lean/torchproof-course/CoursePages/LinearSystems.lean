import Course

/-!
# Systems of linear equations

*Mathematics for Machine Learning, course 1 (linear algebra), week 2.*

The assignment writes a system of four equations in four unknowns as a matrix
`A` and a vector `b`, finds its determinant and solution with
`np.linalg.det`/`np.linalg.solve`, then solves it again by hand, with
elementary row operations. Here both halves run on libtorch: `T.det` and
`T.solve` are LAPACK through torch, and the row operations are tensor
operations on the augmented matrix `[A | b]`, one whole row operation per step
instead of the notebook's element-by-element loops.

The expected values are the course grader's (`w2_unittest.py`), read from
`fixtures/linear_systems.json`.
-/

namespace CoursePages.LinearSystems

open Course Course.Fx Course.Fmt

def fx := Fixture.parse (include_str "../fixtures/linear_systems.json")

/-!
## 1. The system as a matrix

    2x₁ −  x₂ +  x₃ +  x₄ =  6
     x₁ + 2x₂ −  x₃ −  x₄ =  3
    −x₁ + 2x₂ + 2x₃ + 2x₄ = 14
     x₁ −  x₂ + 2x₃ +  x₄ =  8
-/

def A : T := T.mat #[#[2, -1, 1, 1], #[1, 2, -1, -1], #[-1, 2, 2, 2], #[1, -1, 2, 1]]
def b : T := T.vec #[6, 3, 14, 8]

/-! ## Checkpoint: A and b are the grader's
What to look at: the matrix and vector entered above, against
`test_matrix`'s expected `A` and `b`. -/

#eval A.rows
#guard allclose A (tensor ((expected fx "test_matrix" "default_check").get "A"))
#guard allclose b (tensor ((expected fx "test_matrix" "default_check").get "b"))

/-!
## 2. Determinant and solution, by LAPACK

The determinant is not zero, so the system has exactly one solution.
-/

def d : Float := A.det
def x : T := A.solve b

/-! ## Checkpoint: det A = −17 and x = (2, 3, 4, 1)
What to look at: torch's determinant and solution against the grader's
`test_det_and_solution_scipy` values, and the residual `A x − b`. -/

#eval (sig d, x.data.map (sig ·))
#guard close d (num ((expected fx "test_det_and_solution_scipy" "default_check").get "d"))
#guard allclose x (tensor ((expected fx "test_det_and_solution_scipy" "default_check").get "x"))
#eval order (A.mm x - b).maxAbs
#guard (A.mm x - b).maxAbs < 1e-13

/-!
## 3. By hand: elementary row operations on `[A | b]`

The notebook's three operations are each one tensor expression on the
augmented matrix `M`:

* swap rows `i` and `j`: reindex the rows (`T.take`);
* multiply row `i` by `k`: multiply by a diagonal-like column of ones and `k`;
* add `k` times row `i` to row `j`: add the outer product of a unit column and
  the row.

Elimination uses the last one for a whole column at once: with pivot row
`p = M[k]` and factors `f_i = M[i,k]/M[k,k]` for the rows below `k` (zero
elsewhere), `M ← M − f pᵀ`. Each step also picks the largest pivot (partial
pivoting), as LAPACK does; the notebook's system happens not to need it.
-/

/-- A column with `v` at the entries `i` where `pick i`, else `0`. -/
def colWhere (n : Nat) (pick : Nat → Bool) (v : Float := 1) : T :=
  T.column ((Array.range n).map fun i => if pick i then v else 0)

/-- Swap rows `i` and `j`. -/
def swapRows (M : T) (i j : Nat) : T :=
  M.take 0 ((Array.range M.shape[0]!).map fun r => if r == i then j else if r == j then i else r)

/-- Forward elimination to row echelon form. Returns the matrix and the number
of row swaps. -/
def echelon (M : T) : T × Nat := Id.run do
  let n := M.shape[0]!
  let mut M := M
  let mut swaps := 0
  for k in [0:n] do
    -- the largest |entry| in column k at or below row k
    let below := (M.narrow 1 k 1).narrow 0 k (n - k)
    let p := k + below.abs.argmax
    if p != k then
      M := swapRows M k p
      swaps := swaps + 1
    let pivotRow := M.narrow 0 k 1                        -- [1, n+1]
    let f := (M.narrow 1 k 1 / M.at2 k k) * colWhere n (· > k)   -- [n, 1]
    M := M - f.mm pivotRow
  return (M, swaps)

/-- Back substitution: scale each pivot to 1 and clear the column above it. -/
def reduce (M : T) : T := Id.run do
  let n := M.shape[0]!
  let mut M := M
  for k' in [0:n] do
    let k := n - 1 - k'
    -- multiply row k by 1/M[k,k]
    M := M * (colWhere n (· != k) + colWhere n (· == k) (1 / M.at2 k k))
    let f := M.narrow 1 k 1 * colWhere n (· < k)
    M := M - f.mm (M.narrow 0 k 1)
  return M

def M₀ : T := T.cat #[A, b.reshape #[-1, 1]] 1
def E : T × Nat := echelon M₀
def R : T := reduce E.1

/-! ## Checkpoint: elimination reaches row echelon form and the grader's x
What to look at: the echelon form (zeros below the diagonal), then the reduced
form `[I | x]`, whose last column is the grader's `x₁ … x₄` from
`test_solution_elimination`. -/

#eval E.1.rows.map (·.map (sig ·))
#guard (List.range 4).all fun i => (List.range i).all fun j => Float.abs (E.1.at2 i j) < 1e-14
#eval R.rows.map (·.map (sig ·))

def xElim : Array Float := (R.narrow 1 4 1).data
def xGrader : Array Float :=
  let e := expected fx "test_solution_elimination" "default_check"
  #["x_1", "x_2", "x_3", "x_4"].map fun k => num (e.get k)

#guard (xElim.zip xGrader).all fun (u, v) => close u v 0 1e-12
#guard (R.narrow 1 0 4 - T.eye 4).maxAbs < 1e-14

/-! ## Checkpoint: the pivots give the determinant
What to look at: the product of the echelon form's diagonal, with one sign
change per row swap, is `det A` again. -/

def pivotProduct : Float :=
  (List.range 4).foldl (fun acc i => acc * E.1.at2 i i) (if E.2 % 2 == 0 then 1 else -1)

#eval (E.2, sig pivotProduct)
#guard close pivotProduct d 1e-12

end CoursePages.LinearSystems
