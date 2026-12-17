import AtenModel.Linalg

/-!
# The LU code over exact rationals

`luFactor`, `luSolve`, `luSolveT`, `invMat` and `detMat` are written over any
`Fieldish` scalar. Over `Rat` nothing rounds, so their defining properties hold
exactly, and the `#guard`s below check them on every build:

* `P·L·U = A` for `linalg_lu`, square, wide, tall and singular;
* `A·A⁻¹ = I` and `A⁻¹·A = I`;
* `A·X = B` and `Aᵀ·X = B` for the two `getrs` solves;
* `det(A·B) = det A · det B`, `det Aᵀ = det A`, and `det = 0` exactly when a pivot is zero.

These are checks on fixed matrices, not proofs for every matrix. What they do
show is that the Float model's algorithm, with its pivot order and row swaps, is
the textbook one: with the rounding taken away, it is exact.
-/

namespace AtenModel.Linalg.Exact

open AtenModel.Linalg

def m (rows : List (List Int)) : Mat Rat := (rows.map fun r => (r.map fun (x : Int) => (Rat.ofInt x)).toArray).toArray

def a3 : Mat Rat := m [[2, -1, 0], [-1, 2, -1], [0, -1, 2]]
def b3 : Mat Rat := m [[0, 3, 1], [4, -2, 5], [1, 1, -7]]
/-- Pivoting matters here: the (0, 0) entry is zero. -/
def c3 : Mat Rat := m [[0, 1, 2], [3, 0, 1], [4, 5, 0]]
def a4 : Mat Rat := m [[1, 2, 3, 4], [2, -1, 0, 7], [-3, 5, 1, 1], [6, 0, -2, 3]]
/-- Singular: row 2 is row 0 plus row 1. -/
def s3 : Mat Rat := m [[1, 2, 3], [4, 5, 6], [5, 7, 9]]
def wide : Mat Rat := m [[1, 2, 3, 4], [5, 6, 7, 8]]
def tall : Mat Rat := m [[1, 2], [3, 4], [5, 6], [7, 9]]

def plu (a : Mat Rat) (rows cols : Nat) : Mat Rat :=
  let (p, l, u) := luPLU a rows cols
  let k := min rows cols
  (p.mul l rows rows k).mul u rows k cols

#guard plu a3 3 3 == a3
#guard plu c3 3 3 == c3
#guard plu a4 4 4 == a4
#guard plu s3 3 3 == s3
#guard plu wide 2 4 == wide
#guard plu tall 4 2 == tall

def isInv (a : Mat Rat) (n : Nat) : Bool :=
  match invMat a n with
  | some ai => a.mul ai n n n == Mat.eye n && ai.mul a n n n == Mat.eye n
  | none => false

#guard isInv a3 3
#guard isInv b3 3
#guard isInv c3 3
#guard isInv a4 4
#guard (invMat s3 3).isNone

def bRhs : Mat Rat := m [[1, 0], [2, -1], [3, 5]]

#guard let f := luFactor c3 3 3; c3.mul (luSolve f 3 bRhs 2) 3 3 2 == bRhs
#guard let f := luFactor c3 3 3; (c3.transpose 3 3).mul (luSolveT f 3 bRhs 2) 3 3 2 == bRhs

#guard detMat (a3.mul b3 3 3 3) 3 == detMat a3 3 * detMat b3 3
#guard detMat (c3.mul a3 3 3 3) 3 == detMat c3 3 * detMat a3 3
#guard detMat (a4.transpose 4 4) 4 == detMat a4 4
#guard detMat a3 3 == 4
#guard detMat c3 3 == 34
#guard detMat s3 3 == 0
#guard (luFactor s3 3 3).info == 3

end AtenModel.Linalg.Exact
