import AtenModel.NN

/-!
# Linear algebra (tier M4)

Matrix products, factorisations and solvers, the way ATen computes them on the
CPU. A tensor of shape `(*, m, n)` is a batch of `m × n` matrices, and the
leading `*` axes broadcast between arguments where torch broadcasts them.

Products are index rules again: entry `(i, j)` of `A·B` is `Σₖ A[i, k]·B[k, j]`,
summed left to right. libtorch hands products to a BLAS that blocks and
vectorises the sum, so the checks allow for the order.

Factorisations are algorithms, and the model runs the textbook LAPACK one:

* LU is `getrf`, Gaussian elimination with partial pivoting. The pivot is the
  first entry of largest absolute value, and the multipliers are scaled by the
  pivot's reciprocal.
* Cholesky is `potrf`, column by column, reading only one triangle.
* QR is `geqrf`: Householder reflectors `I − τvvᵀ` in LAPACK's convention
  (`β = −sign(α)·‖x‖`, so `R`'s diagonal can be negative), and `Q` is
  accumulated from them as `orgqr` does.
* Triangular solves are `trsm`, and solves through an LU are `getrs`.

Where the answer is unique (LU with its pivots, QR in LAPACK's sign convention,
Cholesky, solves, inverses, determinants, pseudo-inverses), the model's answer
is compared with libtorch's entry by entry. Where it is unique only up to sign
(eigenvectors, singular vectors), the model fixes one choice with Jacobi's
method and the check aligns the signs before comparing.

LU, triangular solves, `solve`, `inv` and `det` are written over any
`Fieldish` scalar, so the same code also runs on exact rationals. `Exact.lean`
checks there, with no rounding at all, that `P·L·U = A`, `A·A⁻¹ = I`, and
that determinants multiply.
-/

namespace AtenModel

open T Scalar Reduce

namespace Linalg

/-! ## Scalars and matrices -/

/-- What Gaussian elimination needs of a scalar: field operations, a way to
compare absolute values (for pivoting), and a test for an exact zero pivot. -/
class Fieldish (α : Type) extends Add α, Sub α, Mul α, Div α, Neg α, Inhabited α where
  zero : α
  one : α
  /-- `|a| > |b|`. -/
  absGt : α → α → Bool
  isZero : α → Bool

instance : Fieldish Float where
  zero := 0.0
  one := 1.0
  absGt a b := a.abs > b.abs
  isZero a := a == 0.0

def ratAbs (a : Rat) : Rat := if a < 0 then -a else a

instance : Fieldish Rat where
  zero := 0
  one := 1
  absGt a b := ratAbs a > ratAbs b
  isZero a := a == 0

/-- A matrix as an array of rows. -/
abbrev Mat (α : Type) := Array (Array α)

variable {α : Type} [Fieldish α]

def Mat.get (a : Mat α) (i j : Nat) : α := (a.getD i #[]).getD j default
def Mat.set (a : Mat α) (i j : Nat) (v : α) : Mat α := a.modify i (·.set! j v)
def Mat.build (m n : Nat) (f : Nat → Nat → α) : Mat α :=
  (List.range m).toArray.map fun i => (List.range n).toArray.map fun j => f i j

def Mat.eye (n : Nat) : Mat α := Mat.build n n fun i j => if i == j then Fieldish.one else Fieldish.zero
def Mat.transpose (a : Mat α) (m n : Nat) : Mat α := Mat.build n m fun i j => a.get j i
def Mat.col (a : Mat α) (m j : Nat) : Array α := (List.range m).toArray.map fun i => a.get i j
def Mat.ofCols (cols : Array (Array α)) (m : Nat) : Mat α :=
  Mat.build m cols.size fun i j => (cols.getD j #[]).getD i default

/-- `A·B` for `A : m × k`, `B : k × n`, each entry summed left to right from 0. -/
def Mat.mul (a b : Mat α) (m k n : Nat) : Mat α :=
  Mat.build m n fun i j => (List.range k).foldl (fun s l => s + a.get i l * b.get l j) Fieldish.zero

/-- The lower (or upper) triangle, zero elsewhere. -/
def Mat.tri (a : Mat α) (n : Nat) (upper : Bool) : Mat α :=
  Mat.build n n fun i j => if (if upper then i ≤ j else j ≤ i) then a.get i j else Fieldish.zero

/-! ## Triangular solves (`trsm`) -/

/-- Solve `T·x = b` for triangular `T` (`n × n`), reading only its `lower` or
upper triangle, in `trsm`'s column order: once `xₖ` is known, subtract `xₖ·T[i, k]`
from every later equation. With `unit`, the diagonal is taken to be 1. -/
def triSolveVec (t : Mat α) (n : Nat) (lower unit : Bool) (b : Array α) : Array α := Id.run do
  let mut x := b
  let order := if lower then List.range n else (List.range n).reverse
  for k in order do
    if !unit then x := x.set! k (x[k]! / t.get k k)
    let rest := if lower then List.range' (k + 1) (n - (k + 1)) else List.range k
    for i in rest do
      x := x.set! i (x[i]! - x[k]! * t.get i k)
  return x

/-- Solve `T·X = B` column by column (`B : n × k`). -/
def triSolve (t : Mat α) (n : Nat) (lower unit : Bool) (b : Mat α) (k : Nat) : Mat α :=
  Mat.ofCols ((List.range k).toArray.map fun j => triSolveVec t n lower unit (b.col n j)) n

/-! ## LU with partial pivoting (`getrf`, `getrs`) -/

structure LU (α : Type) where
  /-- `L` below the diagonal (unit diagonal implied) and `U` on and above it. -/
  lu : Mat α
  /-- `piv[j]` is the row swapped with row `j` at step `j` (0-based). -/
  piv : Array Nat
  /-- 0, or the 1-based step whose pivot was exactly zero. -/
  info : Nat

/-- `getrf` on an `m × n` matrix. At step `j` the pivot is the first entry of
largest absolute value in column `j` on or below the diagonal. A zero pivot
leaves the column unscaled and records `info`. -/
def luFactor (a : Mat α) (m n : Nat) : LU α := Id.run do
  let mut a := a
  let mut piv : Array Nat := #[]
  let mut info := 0
  for j in [0:min m n] do
    let mut p := j
    for i in [j + 1:m] do
      if Fieldish.absGt (a.get i j) (a.get p j) then p := i
    piv := piv.push p
    if !Fieldish.isZero (a.get p j) then
      if p != j then
        let (rp, rj) := (a.getD p #[], a.getD j #[])
        a := (a.set! p rj).set! j rp
      let r := Fieldish.one / a.get j j
      for i in [j + 1:m] do a := a.set i j (a.get i j * r)
    else if info == 0 then info := j + 1
    for i in [j + 1:m] do
      let lij := a.get i j
      for l in [j + 1:n] do
        a := a.set i l (a.get i l - lij * a.get j l)
  return ⟨a, piv, info⟩

/-- Apply the row swaps of `piv` to `b`, in order (or in reverse). -/
def swapRows (piv : Array Nat) (b : Mat α) (reverse := false) : Mat α := Id.run do
  let mut b := b
  let steps := if reverse then (List.range piv.size).reverse else List.range piv.size
  for j in steps do
    let p := piv[j]!
    if p != j then
      let (rp, rj) := (b.getD p #[], b.getD j #[])
      b := (b.set! p rj).set! j rp
  return b

/-- `getrs`, no transpose: `A·X = B` from `A = P·L·U`. -/
def luSolve (f : LU α) (n : Nat) (b : Mat α) (k : Nat) : Mat α :=
  let b := swapRows f.piv b
  let y := triSolve f.lu n true true b k
  triSolve f.lu n false false y k

/-- `getrs`, transposed: `Aᵀ·X = B`, through `Uᵀ`, then `Lᵀ`, then the swaps in reverse. -/
def luSolveT (f : LU α) (n : Nat) (b : Mat α) (k : Nat) : Mat α :=
  let ut := (f.lu.tri n true).transpose n n
  let lt := f.lu.transpose n n
  let y := triSolve ut n true false b k
  let z := triSolve lt n false true y k
  swapRows f.piv z (reverse := true)

/-- The permutation's sign, from the pivots: −1 per actual swap. -/
def luSign (f : LU α) : α :=
  (List.range f.piv.size).foldl (fun s j => if f.piv[j]! != j then -s else s) Fieldish.one

/-- `det A`, as `linalg_det`: the product of `U`'s diagonal, times the sign. -/
def detMat (a : Mat α) (n : Nat) : α :=
  let f := luFactor a n n
  (List.range n).foldl (fun p i => p * f.lu.get i i) Fieldish.one * luSign f

/-- `A⁻¹` by solving `A·X = I`, or `none` when a pivot is exactly zero. -/
def invMat (a : Mat α) (n : Nat) : Option (Mat α) :=
  let f := luFactor a n n
  if f.info != 0 then none else some (luSolve f n (Mat.eye n) n)

/-- The `P`, `L` and `U` of `linalg_lu`: `A = P·L·U`, `L : m × k` unit lower
triangular, `U : k × n` upper triangular, `k = min m n`. -/
def luPLU (a : Mat α) (m n : Nat) : Mat α × Mat α × Mat α :=
  let f := luFactor a m n
  let k := min m n
  let perm := (swapRows f.piv ((List.range m).toArray.map fun i => #[i])).map (·.getD 0 0)
  let p := Mat.build m m fun r c => if perm.getD c 0 == r then Fieldish.one else Fieldish.zero
  let l := Mat.build m k fun i j =>
    if i == j then Fieldish.one else if j < i then f.lu.get i j else Fieldish.zero
  let u := Mat.build k n fun i j => if i ≤ j then f.lu.get i j else Fieldish.zero
  (p, l, u)

/-! ## Tensors as batches of matrices -/

def batchOf (s : List Nat) : List Nat := s.take (s.length - 2)
def rowsOf (s : List Nat) : Nat := s.getD (s.length - 2) 0
def colsOf (s : List Nat) : Nat := s.getD (s.length - 1) 0

/-- Matrix `b` of `x`, for an index `b` of `x`'s own batch axes. -/
def matAt (x : T Float) (b : List Nat) : Mat Float :=
  Mat.build (rowsOf x.shape) (colsOf x.shape) fun i j => x.get (b ++ [i, j])

/-- Matrix `b` of `x` broadcast to a batch shape that `b` indexes. -/
def matAtB (x : T Float) (b : List Nat) : Mat Float :=
  matAt x (broadcastIndex (batchOf x.shape) b)

def vecAtB (x : T Float) (b : List Nat) : Array Float :=
  let s := x.shape.take (x.shape.length - 1)
  let bi := broadcastIndex s b
  (List.range (x.shape.getLast?.getD 0)).toArray.map fun i => x.get (bi ++ [i])

def batchIdx (s : List Nat) : List (List Nat) := (List.range (numel s)).map (unravel s)

/-- The tensor of shape `batch ++ [m, n]` whose matrix `b` is `f b`. -/
def ofMats (batch : List Nat) (m n : Nat) (f : List Nat → Mat Float) : T Float :=
  let ms := (batchIdx batch).toArray.map f
  tabulate (batch ++ [m, n]) fun i =>
    let ij := i.drop batch.length
    (ms.getD (ravel batch (i.take batch.length)) #[]).get (ij.getD 0 0) (ij.getD 1 0)

/-- The tensor of shape `batch ++ [n]` whose vector `b` is `f b`. -/
def ofVecs (batch : List Nat) (n : Nat) (f : List Nat → Array Float) : T Float :=
  let vs := (batchIdx batch).toArray.map f
  tabulate (batch ++ [n]) fun i =>
    (vs.getD (ravel batch (i.take batch.length)) #[]).getD (i.getD batch.length 0) 0.0

def ofScalars (batch : List Nat) (f : List Nat → Float) : T Float :=
  let vs := (batchIdx batch).toArray.map f
  tabulate batch fun i => vs.getD (ravel batch i) 0.0

/-- `x` must be a batch of square matrices; their size. -/
def square (name : String) (x : T Float) : Except String Nat := do
  let r := x.shape.length
  if r < 2 then throw s!"{name}: The input tensor A must have at least 2 dimensions."
  let (m, n) := (rowsOf x.shape, colsOf x.shape)
  if m != n then throw s!"{name}: A must be batches of square matrices, but they are {m} by {n} matrices"
  return n

def atLeast2 (name : String) (x : T Float) : Except String Unit :=
  if x.shape.length < 2 then
    throw s!"{name}: The input tensor A must have at least 2 dimensions."
  else pure ()

/-- `x` can be expanded to shape `o` (it is `o` after broadcasting). -/
def expandsTo (x : T Float) (o : List Nat) : Except String Unit := do
  if (← broadcastShapes x.shape o) != o || x.shape.length > o.length then
    throw s!"The expanded size of the tensor must match the existing size: {x.shape} to {o}"

/-! ## Products -/

def mmChecked (name : String) (a b : T Float) : Except String (T Float) := do
  let (m, k, k2, n) := (rowsOf a.shape, colsOf a.shape, rowsOf b.shape, colsOf b.shape)
  if k != k2 then throw s!"{name}: mat1 and mat2 shapes cannot be multiplied ({m}x{k} and {k2}x{n})"
  return ofMats [] m n fun _ => (matAt a []).mul (matAt b []) m k n

def mm (a b : T Float) : Except String (T Float) := do
  if a.shape.length != 2 then throw s!"self must be a matrix"
  if b.shape.length != 2 then throw s!"mat2 must be a matrix"
  mmChecked "mm" a b

def bmm (a b : T Float) : Except String (T Float) := do
  if a.shape.length != 3 then throw "batch1 must be a 3D tensor"
  if b.shape.length != 3 then throw "batch2 must be a 3D tensor"
  if a.shape.head! != b.shape.head! then throw "batch1 and batch2 must have same number of batches"
  let (m, k, k2, n) := (rowsOf a.shape, colsOf a.shape, rowsOf b.shape, colsOf b.shape)
  if k != k2 then throw s!"Expected size for first two dimensions of batch2 tensor to be: [{a.shape.head!}, {k}] but got: [{b.shape.head!}, {k2}]."
  return ofMats [a.shape.head!] m n fun bi => (matAt a bi).mul (matAt b bi) m k n

/-- `torch.matmul`: 1-D arguments become a row (first) or column (second)
vector and that axis is dropped again; the batch axes broadcast. -/
def matmul (x y : T Float) : Except String (T Float) := do
  let (dx, dy) := (x.shape.length, y.shape.length)
  if dx == 0 || dy == 0 then
    throw s!"both arguments to matmul need to be at least 1D, but they are {dx}D and {dy}D"
  let x' := if dx == 1 then x.withShape (1 :: x.shape) else x
  let y' := if dy == 1 then y.withShape (y.shape ++ [1]) else y
  let (m, k, k2, n) := (rowsOf x'.shape, colsOf x'.shape, rowsOf y'.shape, colsOf y'.shape)
  if k != k2 then throw s!"mat1 and mat2 shapes cannot be multiplied ({m}x{k} and {k2}x{n})"
  let batch ← broadcastShapes (batchOf x'.shape) (batchOf y'.shape)
  let r := ofMats batch m n fun b => (matAtB x' b).mul (matAtB y' b) m k n
  return r.withShape (batch ++ (if dx == 1 then [] else [m]) ++ (if dy == 1 then [] else [n]))

def mv (a v : T Float) : Except String (T Float) := do
  if a.shape.length != 2 || v.shape.length != 1 then
    throw s!"vector + matrix @ vector expected, got {a.shape.length}, {v.shape.length}"
  if colsOf a.shape != v.shape.head! then
    throw s!"size mismatch, got input ({rowsOf a.shape}), mat ({rowsOf a.shape}x{colsOf a.shape}), vec ({v.shape.head!})"
  matmul a v

def dot (a b : T Float) : Except String (T Float) := do
  if a.shape.length != 1 || b.shape.length != 1 then
    throw s!"1D tensors expected, but got {a.shape.length}D and {b.shape.length}D tensors"
  if a.shape != b.shape then
    throw s!"inconsistent tensor size, expected tensor [{a.shape.head!}] and src [{b.shape.head!}] to have the same number of elements, but got {a.shape.head!} and {b.shape.head!} elements respectively"
  matmul a b

def outer (a b : T Float) : Except String (T Float) := do
  if a.shape.length != 1 then throw s!"outer: Expected 1-D argument self, but got {a.shape.length}-D"
  if b.shape.length != 1 then throw s!"outer: Expected 1-D argument vec2, but got {b.shape.length}-D"
  return tabulate (a.shape ++ b.shape) fun i => a.get [i.getD 0 0] * b.get [i.getD 1 0]

/-- `inner`: contract the last axes; with a 0-dim argument, a product. -/
def inner (a b : T Float) : Except String (T Float) := do
  if a.shape.isEmpty || b.shape.isEmpty then return ← a.zipWith (· * ·) b
  let (ka, kb) := (a.shape.getLast!, b.shape.getLast!)
  if ka != kb then
    throw s!"inner() the last dimension must match on both input tensors but got shapes {a.shape} and {b.shape}"
  let (fa, fb) := (a.shape.dropLast, b.shape.dropLast)
  return tabulate (fa ++ fb) fun i =>
    let (ia, ib) := (i.take fa.length, i.drop fa.length)
    (List.range ka).foldl (fun s k => s + a.get (ia ++ [k]) * b.get (ib ++ [k])) 0.0

/-- `addmm`, `addmv`, `addr`: `self` expanded to the product's shape, plus the product. -/
def addTo (self prod : T Float) : Except String (T Float) := do
  expandsTo self prod.shape
  return tabulate prod.shape fun i => self.bget i + prod.get i

def addmm (self a b : T Float) : Except String (T Float) := do
  if a.shape.length != 2 then throw "mat1 must be a matrix"
  if b.shape.length != 2 then throw "mat2 must be a matrix"
  addTo self (← mmChecked "addmm" a b)

/-- `addmv`. When the matrix is empty, ATen returns `β·self` *without* expanding
it, so the result has `self`'s shape, not the product's. -/
def addmv (self a v : T Float) : Except String (T Float) := do
  let p ← mv a v
  expandsTo self p.shape
  if numel a.shape == 0 then return self
  addTo self p

def addr (self a b : T Float) : Except String (T Float) := do
  if a.shape.length != 1 then throw s!"addr: Expected 1-D argument vec1, but got {a.shape.length}-D"
  if b.shape.length != 1 then throw s!"addr: Expected 1-D argument vec2, but got {b.shape.length}-D"
  addTo self (← outer a b)

/-- `addbmm`: `self` plus each batch's product, added one batch at a time. -/
def addbmm (self a b : T Float) : Except String (T Float) := do
  let p ← bmm a b
  let (nb, m, n) := (a.shape.head!, rowsOf p.shape, colsOf p.shape)
  expandsTo self [m, n]
  return tabulate [m, n] fun i =>
    (List.range nb).foldl (fun s bi => s + p.get (bi :: i)) (self.bget i)

/-- `baddbmm`: `β·self + α·(batch1 @ batch2)`; with `β = 0`, `self` is ignored
(a NaN in it does not propagate). -/
def baddbmm (self a b : T Float) (beta alpha : Float) : Except String (T Float) := do
  let p ← bmm a b
  expandsTo self p.shape
  return tabulate p.shape fun i =>
    if beta == 0.0 then alpha * p.get i else beta * self.bget i + alpha * p.get i

/-- `kron`: shapes padded with leading 1s to a common rank, sizes multiplied. -/
def kron (a b : T Float) : Except String (T Float) := do
  let r := max a.shape.length b.shape.length
  let pa := List.replicate (r - a.shape.length) 1 ++ a.shape
  let pb := List.replicate (r - b.shape.length) 1 ++ b.shape
  return tabulate ((pa.zip pb).map fun (x, y) => x * y) fun i =>
    let ia := (i.zip pb).map fun (k, d) => k / d
    let ib := (i.zip pb).map fun (k, d) => k % d
    a.get (ia.drop (r - a.shape.length)) * b.get (ib.drop (r - b.shape.length))

def trace (x : T Float) : Except String (T Float) := do
  if x.shape.length != 2 then throw s!"trace: expected a matrix, but got tensor with dim {x.shape.length}"
  let n := min (rowsOf x.shape) (colsOf x.shape)
  return ⟨[], #[(List.range n).foldl (fun s i => s + x.get [i, i]) 0.0]⟩

/-- `tensordot`: contract `da[i]` of `a` with `db[i]` of `b`. A contracted axis
of size 1 on one side is summed out of the other side first, as ATen does. -/
def tensordot (a b : T Float) (da db : List Int) : Except String (T Float) := do
  if da.length != db.length then throw "both dimension lists should have same length"
  let da ← wrapDims da a.shape.length
  let db ← wrapDims db b.shape.length
  noDups da "tensordot"
  noDups db "tensordot"
  let mut a := a
  let mut b := b
  for (d1, d2) in da.zip db do
    let (s1, s2) := (a.shape.getD d1 0, b.shape.getD d2 0)
    if s2 == 1 then a ← a.sum (some [d1]) true
    else if s1 == 1 then b ← b.sum (some [d2]) true
    else if s1 != s2 then
      throw s!"contracted dimensions need to match, but first has size {s1} in dim {d1} and second has size {s2} in dim {d2}"
  let fa := (List.range a.shape.length).filter (!da.contains ·)
  let fb := (List.range b.shape.length).filter (!db.contains ·)
  let cs := da.map (a.shape.getD · 0)
  let place (free : List Nat) (cd : List Nat) (r : Nat) (fi ci : List Nat) : List Nat :=
    (List.range r).map fun ax =>
      match free.idxOf? ax with
      | some p => fi.getD p 0
      | none => ci.getD (cd.idxOf ax) 0
  return tabulate (fa.map (a.shape.getD · 0) ++ fb.map (b.shape.getD · 0)) fun i =>
    let (ia, ib) := (i.take fa.length, i.drop fa.length)
    (batchIdx cs).foldl (fun s c =>
      s + a.get (place fa da a.shape.length ia c) * b.get (place fb db b.shape.length ib c)) 0.0

/-- `einsum` without `...`: each letter is an axis; letters missing from the
output are summed; a letter repeated in one operand reads its diagonal. With
no `->`, the output is the letters used once, in alphabetical order. Size-1
axes broadcast. -/
def einsum (eq : String) (ops : List (T Float)) : Except String (T Float) := do
  let eq := String.ofList (eq.toList.filter (· != ' '))
  let (lhs, rhs?) := match eq.splitOn "->" with
    | [l, r] => (l, some r)
    | _ => (eq, none)
  let terms := (lhs.splitOn ",").map (·.toList)
  if terms.length != ops.length then
    throw s!"einsum(): more operands were provided than specified in the equation"
  let mut size : List (Char × Nat) := []
  for (t, x) in terms.zip ops do
    if t.length != x.shape.length then
      throw s!"einsum(): the number of subscripts in the equation ({t.length}) does not match the number of dimensions ({x.shape.length}) for operand and no ellipsis was given"
    for (c, d) in t.zip x.shape do
      for (c', d') in t.zip x.shape do
        if c == c' && d != d' then
          throw s!"einsum(): subscript {c} is repeated for operand but the sizes don't match, {d} != {d'}"
      if !c.isAlpha then throw s!"einsum(): invalid subscript given at index in the equation string, subscripts must be in [a-zA-Z]"
      match size.lookup c with
      | none => size := size ++ [(c, d)]
      | some e =>
        if e != d && e != 1 && d != 1 then
          throw s!"einsum(): operands do not broadcast with remapped shapes (original->remapped)"
        if e == 1 then size := size.map fun (c', e') => if c' == c then (c', d) else (c', e')
  let all := terms.flatten
  let out ← match rhs? with
    | some r =>
      let r := r.toList
      for c in r do
        if !all.contains c then throw s!"einsum(): output subscript {c} does not appear in the equation for any input operand"
      if r.eraseDups.length != r.length then throw s!"einsum(): output subscript appears more than once in the output"
      pure r
    | none => pure ((size.map (·.1)).filter (fun c => all.count c == 1) |>.mergeSort (· ≤ ·))
  let summed := (size.map (·.1)).filter (!out.contains ·)
  let sz (c : Char) := (size.lookup c).getD 0
  return tabulate (out.map sz) fun i =>
    (batchIdx (summed.map sz)).foldl (fun s j =>
      let v (c : Char) : Nat := match out.idxOf? c with
        | some p => i.getD p 0
        | none => j.getD (summed.idxOf c) 0
      let term (t : List Char) (x : T Float) : Float :=
        x.get ((t.zip x.shape).map fun (c, d) => if d == 1 then 0 else v c)
      let prods := (terms.zip ops).map fun (t, x) => term t x
      s + (prods.tail.foldl (· * ·) (prods.headD 1.0))) 0.0

/-- `linalg.vecdot`: `Σ x·y` along `dim`. Two 1-D inputs go to `vdot`, which ignores `dim`. -/
def vecdot (x y : T Float) (dim : Int) : Except String (T Float) := do
  if x.shape.length == 1 && y.shape.length == 1 then return ← dot x y
  let p ← x.zipWith (· * ·) y
  p.sum (some [dim]) false

/-- `linalg.cross`: same rank, size 3 along `dim`, other axes broadcast. -/
def cross (a b : T Float) (dim : Int) : Except String (T Float) := do
  if a.shape.length != b.shape.length then throw "linalg.cross: inputs must have the same number of dimensions."
  let d ← wrapDim dim a.shape.length
  if a.shape.getD d 0 != 3 || b.shape.getD d 0 != 3 then
    throw s!"linalg.cross: inputs dimension {dim} must have length 3. Got {a.shape.getD d 0} and {b.shape.getD d 0}"
  let o ← broadcastShapes a.shape b.shape
  return tabulate o fun i =>
    let k := i.getD d 0
    let at_ (x : T Float) (c : Nat) := x.bget (setAt i d ((k + c) % 3))
    at_ a 1 * at_ b 2 - at_ a 2 * at_ b 1

/-- `linalg.multi_dot`: the first argument may be a row vector and the last a
column vector; the rest are matrices. Multiplied left to right (libtorch picks
the cheapest order, which only changes rounding). -/
def multiDot (ts : List (T Float)) : Except String (T Float) := do
  if ts.length < 2 then throw s!"multi_dot(): expected at least 2 tensors but got {ts.length}"
  let n := ts.length
  let mut ms : List (T Float) := []
  for (t, i) in ts.zipIdx do
    let r := t.shape.length
    let ok := r == 2 || (r == 1 && (i == 0 || i == n - 1))
    if !ok then throw s!"multi_dot(): tensor {i} must be 2D but got {r}D"
    ms := ms ++ [if r == 1 then (if i == 0 then t.withShape (1 :: t.shape) else t.withShape (t.shape ++ [1])) else t]
  let mut acc := ms.head!
  for (t, i) in ms.tail.zipIdx do
    if colsOf acc.shape != rowsOf t.shape then
      throw s!"multi_dot(): tensors {i} and {i + 1} with shapes {acc.shape} and {t.shape} cannot be multiplied"
    acc ← mmChecked "multi_dot" acc t
  let s := (if ts.head!.shape.length == 1 then [] else [rowsOf acc.shape]) ++
    (if ts.getLast!.shape.length == 1 then [] else [colsOf acc.shape])
  return acc.withShape s

def chainMatmul (ts : List (T Float)) : Except String (T Float) := do
  if ts.isEmpty then throw "chain_matmul(): Expected one or more matrices"
  for t in ts do if t.shape.length != 2 then throw s!"Tensor dimension is {t.shape.length}, expected 2 instead."
  if ts.length == 1 then return ts.head!
  multiDot ts

/-! ## LU, solves, inverses, determinants -/

def luFactorT (a : T Float) (pivot : Bool) (check : Bool) : Except String (T Float × T Float) := do
  atLeast2 "linalg.lu_factor" a
  if !pivot && numel a.shape != 0 then throw "linalg.lu_factor: LU without pivoting is not implemented on the CPU"
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  let fs := (batchIdx batch).toArray.map fun b => luFactor (matAt a b) m n
  if check then
    for f in fs do
      if f.info != 0 then
        throw s!"torch.linalg.lu_factor: U[{f.info},{f.info}] is zero and using it on lu_solve would result in a division by zero."
  let get (b : List Nat) := fs.getD (ravel batch b) ⟨#[], #[], 0⟩
  return (ofMats batch m n (get · |>.lu),
    ofVecs batch (min m n) fun b => (get b).piv.map fun p => (p + 1).toFloat)

def lu (a : T Float) (pivot : Bool) : Except String (T Float × T Float × T Float) := do
  atLeast2 "linalg.lu" a
  if !pivot && numel a.shape != 0 then throw "linalg.lu_factor: LU without pivoting is not implemented on the CPU"
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  let k := min m n
  let fs := (batchIdx batch).toArray.map fun b => luPLU (matAt a b) m n
  let get (b : List Nat) := fs.getD (ravel batch b) (#[], #[], #[])
  return (ofMats batch m m (get · |>.1), ofMats batch m k (get · |>.2.1), ofMats batch k n (get · |>.2.2))

/-- `linalg.lu_solve(LU, pivots, B, left, adjoint)`. `pivots` are 1-based. -/
def luSolveT' (luT piv b : T Float) (left adjoint : Bool) : Except String (T Float) := do
  let n ← square "linalg.lu_solve" luT
  atLeast2 "linalg.lu_solve" b
  if (if left then rowsOf b.shape else colsOf b.shape) != n then
    throw s!"linalg.lu_solve: Incompatible shapes of A and B for the equation {if left then "AX = B" else "XA = B"} ({n}x{n} and {rowsOf b.shape}x{colsOf b.shape})"
  if piv.shape != luT.shape.dropLast then
    throw "linalg.lu_solve: Expected LU.shape[:-1] and pivots.shape to be the same"
  let batch ← broadcastShapes (batchOf luT.shape) (batchOf b.shape)
  let (rb, cb) := (rowsOf b.shape, colsOf b.shape)
  return ofMats batch rb cb fun bi =>
    let f : LU Float := ⟨matAtB luT bi, (vecAtB piv bi).map fun p => p.toUInt64.toNat - 1, 0⟩
    let bm := matAtB b bi
    match left, adjoint with
    | true, false => luSolve f n bm cb
    | true, true => luSolveT f n bm cb
    | false, false => (luSolveT f n (bm.transpose rb cb) rb).transpose cb rb
    | false, true => (luSolve f n (bm.transpose rb cb) rb).transpose cb rb

def det (a : T Float) : Except String (T Float) := do
  let n ← square "linalg.det" a
  return ofScalars (batchOf a.shape) fun b => detMat (matAt a b) n

/-- `slogdet`: the sign (the pivots' sign times the signs of `U`'s diagonal) and
`Σ log |Uᵢᵢ|`. A singular matrix has sign 0 and log −∞. -/
def slogdet (a : T Float) : Except String (T Float × T Float) := do
  let n ← square "linalg.slogdet" a
  let batch := batchOf a.shape
  let fs := (batchIdx batch).toArray.map fun b => luFactor (matAt a b) n n
  let get (b : List Nat) := fs.getD (ravel batch b) ⟨#[], #[], 0⟩
  return (ofScalars batch (fun b =>
      let f := get b
      (List.range n).foldl (fun p i => p * Scalar.sign (f.lu.get i i)) 1.0 * luSign f),
    ofScalars batch fun b =>
      let f := get b
      (List.range n).foldl (fun s i => s + (f.lu.get i i).abs.log) 0.0)

def inv (a : T Float) : Except String (T Float) := do
  let n ← square "linalg.inv" a
  let batch := batchOf a.shape
  let ms ← (batchIdx batch).toArray.mapM fun b =>
    match invMat (matAt a b) n with
    | some m => pure m
    | none => throw s!"linalg.inv: The diagonal element is zero, the inversion could not be completed because the input matrix is singular."
  return ofMats batch n n fun b => ms.getD (ravel batch b) #[]

/-- `linalg.solve(A, B, left)`. `B` is a vector (or batch of vectors) when it is
1-D, or when its shape is `A.shape[:-1]`. With `left = false` it solves
`X·A = B` as `Aᵀ·Xᵀ = Bᵀ`, through `A`'s own LU. A zero pivot in any batch
is an error. -/
def solve (a b : T Float) (left : Bool) : Except String (T Float) := do
  let n ← square "linalg.solve" a
  let vector := b.shape.length == 1 || (a.shape.length - 1 == b.shape.length && b.shape == a.shape.dropLast)
  if vector && !left then
    throw "linalg.solve: Vector broadcasting of the left hand side is not supported for left=False. In this case linalg.solve is equivalent to B / A.squeeze(-1)"
  let b' := if vector then b.withShape (b.shape ++ [1]) else b
  if b'.shape.length < 2 then throw "linalg.solve: The input tensor B must have at least 2 dimensions."
  let (rb, cb) := (rowsOf b'.shape, colsOf b'.shape)
  if (if left then rb else cb) != n then
    throw s!"linalg.solve: Incompatible shapes of A and B for the equation {if left then "AX = B" else "XA = B"} ({n}x{n} and {rb}x{cb})"
  let batch ← broadcastShapes (batchOf a.shape) (batchOf b'.shape)
  let fs := (batchIdx batch).toArray.map fun bi => luFactor (matAtB a bi) n n
  if fs.any (·.info != 0) then throw "torch.linalg.solve: The solver failed because the input matrix is singular."
  let r := ofMats batch rb cb fun bi =>
    let f := fs.getD (ravel batch bi) ⟨#[], #[], 0⟩
    let bm := matAtB b' bi
    if left then luSolve f n bm cb else (luSolveT f n (bm.transpose rb cb) rb).transpose cb rb
  return if vector then r.withShape r.shape.dropLast else r

/-- `linalg.solve_triangular(A, B, upper, left, unitriangular)`: reads only the
named triangle of `A`; a zero on its diagonal gives ±∞ or NaN, not an error. -/
def solveTriangular (a b : T Float) (upper left unit : Bool) : Except String (T Float) := do
  let n ← square "linalg.solve_triangular" a
  atLeast2 "linalg.solve_triangular" b
  let (rb, cb) := (rowsOf b.shape, colsOf b.shape)
  if (if left then rb else cb) != n then
    throw s!"linalg.solve_triangular: Incompatible shapes of A and B for the equation {if left then "AX = B" else "XA = B"} ({n}x{n} and {rb}x{cb})"
  let batch ← broadcastShapes (batchOf a.shape) (batchOf b.shape)
  return ofMats batch rb cb fun bi =>
    let t := (matAtB a bi).tri n upper
    let bm := matAtB b bi
    if left then triSolve t n (!upper) unit bm cb
    else (triSolve (t.transpose n n) n upper unit (bm.transpose rb cb) rb).transpose cb rb

/-- The older `triangular_solve(b, A, upper, transpose, unitriangular)`:
`(X, A)` with `A·X = b` (or `Aᵀ·X = b`), `A` returned broadcast to the batch. -/
def triangularSolve (b a : T Float) (upper transpose unit : Bool) : Except String (T Float × T Float) := do
  if b.shape.length < 2 then
    throw s!"torch.triangular_solve: Expected b to have at least 2 dimensions, but it has {b.shape.length} dimensions instead"
  let n ← square "torch.triangular_solve" a
  let (rb, cb) := (rowsOf b.shape, colsOf b.shape)
  if rb != n then
    throw s!"torch.triangular_solve: Incompatible matrix sizes for triangular_solve: each A matrix is {n} by {n} but each b matrix is {rb} by {cb}"
  let batch ← broadcastShapes (batchOf a.shape) (batchOf b.shape)
  let x := ofMats batch rb cb fun bi =>
    let t := (matAtB a bi).tri n upper
    if transpose then triSolve (t.transpose n n) n upper unit (matAtB b bi) cb
    else triSolve t n (!upper) unit (matAtB b bi) cb
  return (x, ofMats batch n n (matAtB a ·))

/-! ## Cholesky -/

/-- A scalar with a square root and a positivity test, for Cholesky. -/
class Sqrtish (α : Type) extends Fieldish α where
  sqrt : α → α
  /-- `a > 0`. -/
  pos : α → Bool
  /-- `a ≥ 0`. -/
  nonneg : α → Bool

instance : Sqrtish Float where
  sqrt := Float.sqrt
  pos a := a > 0.0
  nonneg a := a ≥ 0.0

section Chol
variable {β : Type} [Sqrtish β]

/-- Column `j` of `potrf`, given the columns before it: `none` if the pivot
`aⱼⱼ − Σₖ Lⱼₖ²` is not positive. -/
def cholCol (src : Nat → Nat → β) (n : Nat) (l : Mat β) (j : Nat) : Option (Mat β) :=
  let ajj := src j j - (List.range j).foldl (fun s k => s + l.get j k * l.get j k) Fieldish.zero
  if !Sqrtish.pos ajj then none
  else
    let d := Sqrtish.sqrt ajj
    let l := l.set j j d
    let r := Fieldish.one / d
    some <| (List.range' (j + 1) (n - (j + 1))).foldl
      (fun l i => l.set i j ((src i j - (List.range j).foldl (fun s k => s + l.get i k * l.get j k) Fieldish.zero) * r)) l

/-- `potrf` on the lower triangle of `a` (the upper triangle, transposed, when
`upper`): column by column, stopping with `none` at the first pivot that is
not positive. -/
def cholMat (a : Mat β) (n : Nat) (upper : Bool) : Option (Mat β) :=
  let src (i j : Nat) := if upper then a.get j i else a.get i j
  ((List.range n).foldl (fun l j => l.bind (cholCol src n · j)) (some (Mat.build n n fun _ _ => Fieldish.zero))).map
    fun l => if upper then l.transpose n n else l

end Chol

def cholesky (a : T Float) (upper : Bool) : Except String (T Float) := do
  let n ← square "linalg.cholesky" a
  let batch := batchOf a.shape
  let ms ← (batchIdx batch).toArray.mapM fun b =>
    match cholMat (matAt a b) n upper with
    | some m => pure m
    | none => throw "linalg.cholesky: The factorization could not be completed because the input is not positive-definite."
  return ofMats batch n n fun b => ms.getD (ravel batch b) #[]

/-- `cholesky_solve(B, L, upper)`: solve `L·Lᵀ·X = B` (`Uᵀ·U·X = B`), reading
only the factor's triangle. -/
def choleskySolve (b l : T Float) (upper : Bool) : Except String (T Float) := do
  if b.shape.length < 2 then throw s!"b should have at least 2 dimensions, but has {b.shape.length} dimensions instead"
  let n ← square "cholesky_solve" l
  let (rb, cb) := (rowsOf b.shape, colsOf b.shape)
  if rb != n then throw s!"Incompatible matrix sizes for cholesky_solve: each A matrix is {n} by {n} but each b matrix is {rb} by {cb}"
  let batch ← broadcastShapes (batchOf b.shape) (batchOf l.shape)
  return ofMats batch rb cb fun bi =>
    let t := (matAtB l bi).tri n upper
    let lo := if upper then t.transpose n n else t
    let y := triSolve lo n true false (matAtB b bi) cb
    triSolve (lo.transpose n n) n false false y cb

/-- `cholesky_inverse(L, upper)`: `(L·Lᵀ)⁻¹`; a zero on the factor's diagonal is an error. -/
def choleskyInverse (l : T Float) (upper : Bool) : Except String (T Float) := do
  let n ← square "cholesky_inverse" l
  let batch := batchOf l.shape
  for b in batchIdx batch do
    for i in List.range n do
      if l.get (b ++ [i, i]) == 0.0 then
        throw s!"cholesky_inverse: The diagonal element {i + 1} is zero, the inversion could not be completed because the input matrix is singular."
  choleskySolve (ofMats batch n n fun _ => Mat.eye n) l upper

/-! ## Householder QR -/

section QR
variable {β : Type} [Sqrtish β]

/-- `larfg`: for `x = (α, xs)`, the reflector `I − τ·v·vᵀ` (`v = (1, vs)`) that
maps `x` to `(β, 0, …)`, with `β = −sign(α)·‖x‖`. -/
def larfg (alpha : β) (xs : Array β) : β × β × Array β :=
  let xnorm := Sqrtish.sqrt (xs.foldl (fun s v => s + v * v) Fieldish.zero)
  if Fieldish.isZero xnorm then (alpha, Fieldish.zero, xs)
  else
    let h := Sqrtish.sqrt (alpha * alpha + xnorm * xnorm)
    let beta := if Sqrtish.nonneg alpha then -h else h
    let tau := (beta - alpha) / beta
    let s := Fieldish.one / (alpha - beta)
    (beta, tau, xs.map (· * s))

/-- Apply `I − τ·v·vᵀ` (`v` acting on rows `i…`, with `v[i] = 1`) to column `j` of `a`. -/
def reflectCol (i : Nat) (tau : β) (vs : Array β) (a : Mat β) (j : Nat) : Mat β :=
  let w := (List.range vs.size).foldl (fun s r => s + vs[r]! * a.get (i + 1 + r) j) (a.get i j)
  let a := a.set i j (a.get i j - tau * w)
  (List.range vs.size).foldl (fun a r => a.set (i + 1 + r) j (a.get (i + 1 + r) j - tau * vs[r]! * w)) a

/-- Apply `I − τ·v·vᵀ` to columns `cs` of `a`. -/
def applyReflector (a : Mat β) (i : Nat) (tau : β) (vs : Array β) (cs : List Nat) : Mat β :=
  cs.foldl (reflectCol i tau vs) a

/-- One column of `geqrf`: the reflector for column `i` below the diagonal, `β`
on the diagonal, `v` stored below it, and the reflector applied to the columns
to the right. -/
def geqrfStep (m n : Nat) (s : Mat β × Array (β × Array β)) (i : Nat) : Mat β × Array (β × Array β) :=
  let a := s.1
  let xs := (List.range (m - i - 1)).toArray.map fun r => a.get (i + 1 + r) i
  let (beta, tau, vs) := larfg (a.get i i) xs
  let a := a.set i i beta
  let a := (List.range vs.size).foldl (fun a r => a.set (i + 1 + r) i vs[r]!) a
  (applyReflector a i tau vs (List.range' (i + 1) (n - (i + 1))), s.2.push (tau, vs))

/-- `geqrf`: `R` in the upper triangle, and the reflectors `(τ, v)`. -/
def geqrf (a : Mat β) (m n : Nat) : Mat β × Array (β × Array β) :=
  (List.range (min m n)).foldl (geqrfStep m n) (a, #[])

/-- `orgqr`: the first `cols` columns of `H₀·H₁·…`, applying the last reflector first. -/
def orgqr (hs : Array (β × Array β)) (m cols : Nat) : Mat β :=
  (List.range hs.size).reverse.foldl (fun q i => applyReflector q i hs[i]!.1 hs[i]!.2 (List.range cols))
    (Mat.build m cols fun i j => if i == j then Fieldish.one else Fieldish.zero)

end QR

def qr (a : T Float) (mode : String) : Except String (T Float × T Float) := do
  if !["reduced", "complete", "r"].contains mode then
    throw s!"qr received unrecognized mode '{mode}' but expected one of 'reduced' (default), 'r', or 'complete'"
  atLeast2 "linalg.qr" a
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  let k := min m n
  let fs := (batchIdx batch).toArray.map fun b => geqrf (matAt a b) m n
  let get (b : List Nat) := fs.getD (ravel batch b) (#[], #[])
  let rRows := if mode == "complete" then m else k
  let r := ofMats batch rRows n fun b => Mat.build rRows n fun i j => if i ≤ j then (get b).1.get i j else 0.0
  if mode == "r" then return (⟨[0], #[]⟩, r)
  let qCols := if mode == "complete" then m else k
  return (ofMats batch m qCols fun b => orgqr (get b).2 m qCols, r)

/-- `householder_product(A, τ)`: the first `n` columns of `H₀·…·H_{k−1}`, with
`vᵢ = (0, …, 0, 1, A[i+1:, i])`. -/
def householderProduct (a tau : T Float) : Except String (T Float) := do
  atLeast2 "torch.linalg.householder_product" a
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  if m < n then throw "torch.linalg.householder_product: input.shape[-2] must be greater than or equal to input.shape[-1]"
  if tau.shape.length + 1 != a.shape.length then
    throw "torch.linalg.householder_product: input.dim() - tau.dim() must be equal to 1"
  let k := tau.shape.getLast?.getD 0
  if k > n then throw "torch.linalg.householder_product: input.shape[-1] must be greater than or equal to tau.shape[-1]"
  if tau.shape.dropLast != batch then
    throw "torch.linalg.householder_product: Expected batch dimensions of tau to be equal to input.shape[:-2]"
  return ofMats batch m n fun b =>
    let am := matAt a b
    let hs := (List.range k).toArray.map fun i =>
      (tau.get (b ++ [i]), (List.range (m - i - 1)).toArray.map fun r => am.get (i + 1 + r) i)
    orgqr hs m n

/-! ## Symmetric eigenvalues and singular values (Jacobi) -/

/-- A scalar for the Jacobi routines: an absolute value, comparisons, and the
relative tolerances below which an off-diagonal entry or a column product
counts as zero. -/
class Jacobish (α : Type) extends Sqrtish α where
  abs : α → α
  /-- `a < b`. -/
  lt : α → α → Bool
  /-- `a ≤ b`. -/
  le : α → α → Bool
  /-- `eigh`'s tolerance (`1e-18` on `Float`). -/
  tolEigh : α
  /-- `svd`'s tolerance (`1e-16` on `Float`). -/
  tolSvd : α

instance : Jacobish Float where
  abs := Float.abs
  lt a b := a < b
  le a b := a ≤ b
  tolEigh := 1e-18
  tolSvd := 1e-16

section Jacobi
variable {β : Type} [Jacobish β]
open Fieldish Sqrtish Jacobish

/-- The `(p, q)` pairs of one cyclic sweep, `p < q`, row by row. -/
def sweepPairs (n : Nat) : List (Nat × Nat) :=
  (List.range n).flatMap fun p => (List.range' (p + 1) (n - (p + 1))).map fun q => (p, q)

/-- `eigh`'s update of row and column `r` for a rotation in the `(p, q)` plane. -/
def eighRotRow (p q : Nat) (sn tau : β) (a : Mat β) (r : Nat) : Mat β :=
  if r != p && r != q then
    let g := a.get r p
    let h := a.get r q
    let gp := g - sn * (h + g * tau)
    let hq := h + sn * (g - h * tau)
    (((a.set r p gp).set p r gp).set r q hq).set q r hq
  else a

/-- `eigh`'s update of row `r` of the eigenvector matrix. -/
def eighRotV (p q : Nat) (sn tau : β) (v : Mat β) (r : Nat) : Mat β :=
  let g := v.get r p
  let h := v.get r q
  (v.set r p (g - sn * (h + g * tau))).set r q (h + sn * (g - h * tau))

/-- One Jacobi rotation of `eigh`, zeroing `a[p][q]`; the flag records whether
anything was rotated in this sweep. -/
def eighStep (n : Nat) (st : Mat β × Mat β × Bool) (pq : Nat × Nat) : Mat β × Mat β × Bool :=
  let a := st.1
  let p := pq.1
  let q := pq.2
  let apq := a.get p q
  if isZero apq then st
  else if le (abs apq) (tolEigh * abs (a.get p p)) && le (abs apq) (tolEigh * abs (a.get q q)) then
    ((a.set p q zero).set q p zero, st.2.1, st.2.2)
  else
    let theta := (a.get q q - a.get p p) / ((one + one) * apq)
    let t0 := one / (abs theta + sqrt (theta * theta + one))
    let t := if lt theta zero then -t0 else t0
    let c := one / sqrt (t * t + one)
    let sn := t * c
    let tau := sn / (one + c)
    let a := a.set p p (a.get p p - t * apq)
    let a := a.set q q (a.get q q + t * apq)
    let a := (a.set p q zero).set q p zero
    ((List.range n).foldl (eighRotRow p q sn tau) a,
      (List.range n).foldl (eighRotV p q sn tau) st.2.1, true)

/-- Up to 100 cyclic sweeps, stopping after one that rotates nothing. The flag
is "stopped". -/
def eighSweeps (s : Mat β) (n : Nat) : Mat β × Mat β × Bool :=
  (List.range 100).foldl (fun st _ =>
    if st.2.2 then st
    else
      let r := (sweepPairs n).foldl (eighStep n) (st.1, st.2.1, false)
      (r.1, r.2.1, !r.2.2)) (s, Mat.eye n, false)

/-- `hestenes`' column products. -/
def colDot (g : Mat β) (m p q : Nat) : β := (List.range m).foldl (fun s r => s + g.get r p * g.get r q) zero

/-- Rotate columns `p`, `q` of `x` (rows `0…k−1`) by `(c, s)`. -/
def rotCols (p q : Nat) (c s : β) (x : Mat β) (r : Nat) : Mat β :=
  let a := x.get r p
  let b := x.get r q
  (x.set r p (c * a - s * b)).set r q (s * a + c * b)

/-- One rotation of `hestenes`, making columns `p` and `q` of `g` orthogonal. -/
def hestenesStep (m n : Nat) (st : Mat β × Mat β × Bool) (pq : Nat × Nat) : Mat β × Mat β × Bool :=
  let g := st.1
  let p := pq.1
  let q := pq.2
  let al := colDot g m p p
  let be := colDot g m q q
  let ga := colDot g m p q
  if isZero ga || le (abs ga) (tolSvd * sqrt (al * be)) then st
  else
    let zeta := (be - al) / ((one + one) * ga)
    let t0 := one / (abs zeta + sqrt (one + zeta * zeta))
    let t := if lt zeta zero then -t0 else t0
    let c := one / sqrt (one + t * t)
    let s := c * t
    ((List.range m).foldl (rotCols p q c s) g, (List.range n).foldl (rotCols p q c s) st.2.1, true)

/-- Up to 100 sweeps of `hestenes`, stopping after one that rotates nothing. -/
def hestenesSweeps (a : Mat β) (m n : Nat) : Mat β × Mat β × Bool :=
  (List.range 100).foldl (fun st _ =>
    if st.2.2 then st
    else
      let r := (sweepPairs n).foldl (hestenesStep m n) (st.1, st.2.1, false)
      (r.1, r.2.1, !r.2.2)) (a, Mat.eye n, false)

end Jacobi

/-- Cyclic Jacobi on a symmetric matrix: eigenvalues ascending, and the
eigenvectors as columns. -/
def jacobiEigh (s : Mat Float) (n : Nat) : Array Float × Mat Float :=
  let (a, v, _) := eighSweeps s n
  let order := argsortL ((List.range n).map fun i => a.get i i) false
  (order.toArray.map fun i => a.get i i, Mat.build n n fun r c => v.get r (order.getD c 0))

def eigh (a : T Float) (uplo : String) : Except String (T Float × T Float) := do
  if uplo != "L" && uplo != "U" then throw s!"Expected UPLO argument to be 'L' or 'U', but got {uplo}"
  let n ← square "linalg.eigh" a
  let batch := batchOf a.shape
  let es := (batchIdx batch).toArray.map fun b =>
    let am := matAt a b
    jacobiEigh (Mat.build n n fun i j =>
      if (uplo == "L") == (j ≤ i) then am.get i j else am.get j i) n
  let get (b : List Nat) := es.getD (ravel batch b) (#[], #[])
  return (ofVecs batch n (get · |>.1), ofMats batch n n (get · |>.2))

/-- One-sided (Hestenes) Jacobi on `a : m × n`, `m ≥ n`: orthogonalise the
columns. Singular values descending, with `U : m × n` and `V : n × n`. -/
def hestenes (a : Mat Float) (m n : Nat) : Mat Float × Array Float × Mat Float :=
  let (g, v, _) := hestenesSweeps a m n
  let sig := (List.range n).map fun j => (colDot g m j j).sqrt
  let order := argsortL sig true
  let sv := order.toArray.map fun j => sig.getD j 0.0
  let u := Mat.build m n fun r c => let j := order.getD c 0; g.get r j / sig.getD j 0.0
  (u, sv, Mat.build n n fun r c => v.get r (order.getD c 0))

/-- Thin SVD of `a : m × n`: `U : m × k`, `S : k`, `V : n × k`, `k = min m n`. -/
def svdMat (a : Mat Float) (m n : Nat) : Mat Float × Array Float × Mat Float :=
  if m ≥ n then hestenes a m n
  else
    let (u, s, v) := hestenes (a.transpose m n) n m
    (v, s, u)

/-- The older `torch.svd(A, some = true)`: `(U, S, V)`, thin, with `V` (not `Vᴴ`). -/
def svd (a : T Float) : Except String (T Float × T Float × T Float) := do
  atLeast2 "linalg.svd" a
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  let k := min m n
  let ss := (batchIdx batch).toArray.map fun b => svdMat (matAt a b) m n
  let get (b : List Nat) := ss.getD (ravel batch b) (#[], #[], #[])
  return (ofMats batch m k (get · |>.1), ofVecs batch k (get · |>.2.1), ofMats batch n k (get · |>.2.2))

def svdvals (a : T Float) : Except String (T Float) := do return (← svd a).2.1

/-- `pinv(A, rcond, hermitian)`: `V·S⁺·Uᵀ` with `S⁺ = 1/σ` for `σ > rcond·σ_max`
and 0 otherwise. With `hermitian`, the eigendecomposition of the lower
triangle, keeping the eigenvalues' signs. -/
def pinv (a : T Float) (rcond : Float) (hermitian : Bool) : Except String (T Float) := do
  atLeast2 "linalg.pinv" a
  let (batch, m, n) := (batchOf a.shape, rowsOf a.shape, colsOf a.shape)
  if hermitian then
    let n ← square "linalg.pinv" a
    let (w, v) ← eigh a "L"
    return ofMats batch n n fun b =>
      let ws := (List.range n).map fun i => w.get (b ++ [i])
      let tol := rcond * ws.foldl (fun s x => max s x.abs) 0.0
      let inv := ws.map fun x => if x.abs > tol then 1.0 / x else 0.0
      Mat.build n n fun i j => (List.range n).foldl (fun s l =>
        s + v.get (b ++ [i, l]) * inv.getD l 0.0 * v.get (b ++ [j, l])) 0.0
  let k := min m n
  let (u, s, v) ← svd a
  return ofMats batch n m fun b =>
    let ss := (List.range k).map fun i => s.get (b ++ [i])
    let tol := rcond * ss.headD 0.0
    let inv := ss.map fun x => if x > tol then 1.0 / x else 0.0
    Mat.build n m fun i j => (List.range k).foldl (fun acc l =>
      acc + v.get (b ++ [i, l]) * inv.getD l 0.0 * u.get (b ++ [j, l])) 0.0

/-- `matrix_rank(A, tol, hermitian)`: the number of singular values (absolute
eigenvalues) above `tol`. -/
def matrixRank (a : T Float) (tol : Float) (hermitian : Bool) : Except String (T Float) := do
  atLeast2 "torch.linalg.matrix_rank" a
  let s ← if hermitian then do
      let _ ← square "linalg.eigvalsh" a
      pure ((← eigh a "L").1.map Float.abs)
    else svdvals a
  let batch := batchOf a.shape
  let k := s.shape.getLast?.getD 0
  return ofScalars batch fun b =>
    ((List.range k).filter fun i => s.get (b ++ [i]) > tol).length.toFloat

/-! ## Norms and condition numbers -/

/-- The last step of `matrix_norm`: the max (or min, for a negative order)
along `d`. For a positive order an empty axis gives 0 rather than an error. -/
def maxMin (x : T Float) (ord : Float) (d : Nat) (keepdim : Bool) : Except String (T Float) := do
  if x.shape.getD d 1 == 0 && ord > 0.0 then
    return tabulate (if keepdim then setAt x.shape d 1 else dropAt x.shape d) fun _ => 0.0
  if ord > 0.0 then x.amax [Int.ofNat d] keepdim else x.amin [Int.ofNat d] keepdim

/-- `matrix_norm` over axes `(d0, d1)` for `ord ∈ {±1, ±2, ±∞}`. -/
def matrixNorm (x : T Float) (ord : Float) (d0 d1 : Nat) (keepdim : Bool) : Except String (T Float) := do
  if d0 == d1 then throw s!"linalg.matrix_norm: dims must be different. Got ({d0}, {d1})"
  if ord.abs == 2.0 then
    let y ← x.movedim [Int.ofNat d0, Int.ofNat d1] [-2, -1]
    let s ← svdvals y
    let r ← maxMin s ord (s.shape.length - 1) false
    if !keepdim then return r
    let (lo, hi) := (min d0 d1, max d0 d1)
    return r.withShape (insertAt (insertAt r.shape lo 1) hi 1)
  if ord.abs == 1.0 || ord.isInf then
    let (a0, a1) := if ord.isInf then (d1, d0) else (d0, d1)
    let cs ← x.norm 1.0 [Int.ofNat a0] keepdim
    let a1 := if !keepdim && a0 < a1 then a1 - 1 else a1
    maxMin cs ord a1 keepdim
  else throw s!"linalg.matrix_norm: Order {ord} not supported."

/-- `linalg.norm(A, ord, dim, keepdim)` for a numeric `ord`: a vector norm over
one axis (or a 1-D input), a matrix norm over two axes (or a 2-D input). -/
def linalgNorm (x : T Float) (ord : Float) (dim : Option (List Int)) (keepdim : Bool) :
    Except String (T Float) := do
  let r := x.shape.length
  let dims ← match dim with
    | some ds => pure ds
    | none =>
      if r == 1 then pure [0] else if r == 2 then pure [0, 1]
      else throw s!"linalg.norm: If dim is not specified but ord is, the input must be 1D or 2D. Got {r}D."
  match dims with
  | [d] => x.norm ord [d] keepdim
  | [d0, d1] =>
    let d0 ← wrapDim d0 r
    let d1 ← wrapDim d1 r
    matrixNorm x ord d0 d1 keepdim
  | _ => throw s!"linalg.norm: If dim is specified, it must be of length 1 or 2. Got {dims}"

/-- `'fro'` and `'nuc'`. -/
def linalgNormStr (x : T Float) (ord : String) (dim : Option (List Int)) (keepdim : Bool) :
    Except String (T Float) := do
  let r := x.shape.length
  let dims ← match dim with
    | some ds => pure ds
    | none => if r == 2 then pure [0, 1] else throw s!"linalg.norm: If dim is not specified but ord is, the input must be 1D or 2D. Got {r}D."
  if dims.length != 2 then throw s!"linalg.matrix_norm: dim must be a 2-tuple. Got {dims}"
  let d0 ← wrapDim dims[0]! r
  let d1 ← wrapDim dims[1]! r
  if d0 == d1 then throw s!"linalg.matrix_norm: dims must be different. Got ({d0}, {d1})"
  if ord == "fro" then x.norm 2.0 [Int.ofNat d0, Int.ofNat d1] keepdim
  else if ord == "nuc" then
    let y ← x.movedim [Int.ofNat d0, Int.ofNat d1] [-2, -1]
    let s ← (← svdvals y).sum (some [-1]) false
    if !keepdim then return s
    let (lo, hi) := (min d0 d1, max d0 d1)
    return s.withShape (insertAt (insertAt s.shape lo 1) hi 1)
  else throw s!"linalg.matrix_norm: Order {ord} not supported."

/-- `linalg.cond(A, p)`: `σ_max/σ_min` for `p = 2` (and the reverse for −2);
otherwise `‖A‖·‖A⁻¹‖`, which is +∞ for a singular `A` (and NaN becomes +∞).
An empty matrix has condition number 0, whatever its shape. -/
def cond (a : T Float) (p : Float) : Except String (T Float) := do
  if a.shape.length < 2 then throw "linalg.cond: The input tensor must have at least 2 dimensions."
  if !(p.abs == 2.0 || p.abs == 1.0 || p.isInf) then throw s!"linalg.cond got an invalid norm type: {p}"
  let batch := batchOf a.shape
  if numel a.shape == 0 then return ofScalars batch fun _ => 0.0
  if p.abs == 2.0 then
    let s ← svdvals a
    let k := s.shape.getLast?.getD 0
    return ofScalars batch fun b =>
      let (hi, lo) := (s.get (b ++ [0]), s.get (b ++ [k - 1]))
      if p > 0.0 then hi / lo else lo / hi
  let n ← square s!"linalg.cond(ord={p})" a
  let r := a.shape.length
  let na ← matrixNorm a p (r - 2) (r - 1) false
  let fs := (batchIdx batch).toArray.map fun b => invMat (matAt a b) n
  let ai := ofMats batch n n fun b => (fs.getD (ravel batch b) none).getD (Mat.build n n fun _ _ => 0.0)
  let ni ← matrixNorm ai p (r - 2) (r - 1) false
  return ofScalars batch fun b =>
    if (fs.getD (ravel batch b) none).isNone then inf
    else let c := na.get b * ni.get b; if c.isNaN then inf else c

/-! ## Least squares and the matrix exponential -/

/-- `linalg.lstsq(A, B, rcond, driver = "gelsy")` for full-rank `A`: the
minimum-norm least-squares solution, the rank, and (for `gelsy`) empty
residuals and singular values. -/
def lstsq (a b : T Float) (rcond : Option Float) :
    Except String (T Float × T Float × T Float × T Float) := do
  atLeast2 "torch.linalg.lstsq" a
  let diff := a.shape.length - b.shape.length
  if b.shape.length > a.shape.length || diff > 1 || b.shape.isEmpty then
    throw "torch.linalg.lstsq: input.dim() must be greater or equal to other.dim() and (input.dim() - other.dim()) <= 1"
  let vector := b.shape.length == 1 || (diff == 1 && b.shape == a.shape.dropLast)
  let b' := if vector then b.withShape (b.shape ++ [1]) else b
  let (m, n, k) := (rowsOf a.shape, colsOf a.shape, colsOf b'.shape)
  if rowsOf b'.shape != m then
    throw s!"torch.linalg.lstsq: input.size(-2) should match other.size(-2)"
  let batch ← broadcastShapes (batchOf a.shape) (batchOf b'.shape)
  let rc := rcond.getD (2.220446049250313e-16 * (max m n).toFloat)
  let sol := (batchIdx batch).toArray.map fun bi =>
    -- LAPACK's quick return: nothing to solve, rank 0
    if min m (min n k) == 0 then (Mat.build n k fun _ _ => 0.0, 0) else
    let (u, s, v) := svdMat (matAtB a bi) m n
    let tol := rc * (s.getD 0 0.0)
    let keep : Array Bool := s.map fun x => decide (x > tol)
    let bm := matAtB b' bi
    let x := Mat.build n k fun i c => (List.range (min m n)).foldl (fun acc l =>
      if keep.getD l false = true then
        acc + v.get i l * ((List.range m).foldl (fun t r => t + u.get r l * bm.get r c) 0.0 / s.getD l 1.0)
      else acc) 0.0
    (x, (keep.filter id).size)
  let get (bi : List Nat) := sol.getD (ravel batch bi) (#[], 0)
  let x := ofMats batch n k (get · |>.1)
  return (if vector then x.withShape x.shape.dropLast else x, ⟨[0], #[]⟩,
    ofScalars batch (fun bi => (get bi).2.toFloat), ⟨[0], #[]⟩)

/-- `matrix_exp` by scaling and squaring: `A/2ˢ` with `‖A/2ˢ‖₁ ≤ 1`, its Taylor
series to convergence, then `s` squarings. -/
def expMat (a : Mat Float) (n : Nat) : Mat Float := Id.run do
  let norm1 := (List.range n).foldl (fun mx j =>
    max mx ((List.range n).foldl (fun s i => s + (a.get i j).abs) 0.0)) 0.0
  let mut s := 0
  let mut sc := 1.0
  while norm1 / sc > 1.0 && s < 60 do
    s := s + 1
    sc := sc * 2.0
  let b := Mat.build n n fun i j => a.get i j / sc
  let mut term : Mat Float := Mat.eye n
  let mut acc : Mat Float := Mat.eye n
  for k in [1:30] do
    term := (term.mul b n n n).map (·.map (· / k.toFloat))
    acc := Mat.build n n fun i j => acc.get i j + term.get i j
  for _ in [0:s] do acc := acc.mul acc n n n
  return acc

def matrixExp (a : T Float) : Except String (T Float) := do
  let n ← square "linalg.matrix_exp" a
  return ofMats (batchOf a.shape) n n fun b => expMat (matAt a b) n

/-- `matrix_power(A, n)`, in ATen's order: `n = 0` is `I`, negative `n` inverts
first, 1–3 multiply directly, and larger `n` goes by binary powers. -/
def matrixPower (a : T Float) (k : Int) : Except String (T Float) := do
  let n ← square "linalg.matrix_power" a
  let batch := batchOf a.shape
  if k == 0 then return ofMats batch n n fun _ => Mat.eye n
  let a ← if k < 0 then inv a else pure a
  let mut e := k.natAbs
  if e == 1 then return a
  if e == 2 then return ← matmul a a
  if e == 3 then return ← matmul (← matmul a a) a
  let mut z : Option (T Float) := none
  let mut r : Option (T Float) := none
  while e > 0 do
    let bit := e % 2
    e := e / 2
    let z' ← match z with | some w => matmul w w | none => pure a
    z := some z'
    if bit == 1 then r ← match r with | some w => some <$> matmul w z' | none => pure (some z')
  return r.getD a

/-- `linalg.vander(x, N)` (a 0-dim `x` counts as 1-D): columns `x⁰, x¹, …, x^(N−1)`, the powers as a running product. -/
def vander (x : T Float) (n : Option Int) : Except String (T Float) := do
  let x := if x.shape.isEmpty then x.withShape [1] else x  -- a 0-dim `x` is read as `[x]`
  let n := n.getD (Int.ofNat x.shape.getLast!)
  if n ≤ 1 then throw "N must be greater than 1."
  return tabulate (x.shape ++ [n.toNat]) fun i =>
    let v := x.get i.dropLast
    (List.range i.getLast!).foldl (fun p _ => p * v) 1.0

end Linalg

end AtenModel
