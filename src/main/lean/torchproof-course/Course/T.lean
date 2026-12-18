import TorchProof

/-!
# Tensors as values

The course's notebooks write numpy: `np.dot(W1, X) + b1`, `np.sum(x, axis=1)`,
`np.linalg.solve(A, b)`. `T` is a libtorch tensor (Float64, on the CPU) used the
same way, as a value: every operation makes a new tensor and none changes its
arguments, so the pages read like the notebooks and can be checked with
`#guard`.

libtorch is called from `IO`; `run` performs the call where the value is needed
(as in `ProofFormerTorch.Backend`). An operation libtorch refuses, such as a
shape mismatch, prints libtorch's message and stops, because a pure function has
no way to return it.

Gradients come from torch's autograd: `grads f xs` makes fresh leaves for `xs`
inside one `IO` action, runs `f`, calls `backward` and reads `.grad`. Leaves are
never built by pure code, because a pure value is computed once and shared, and
a shared leaf would collect gradients from every use.
-/

namespace Course

open TorchProof

/-- Perform an `IO` action whose result depends only on its inputs. -/
private unsafe def runImpl {α : Type} [Nonempty α] (x : IO α) : α :=
  match unsafeIO x with
  | .ok a => a
  | .error e =>
    match unsafeIO (do IO.eprintln s!"torchproof-course: libtorch failed: {e}"; IO.Process.exit 1 : IO α) with
    | .ok a => a
    | .error _ => runImpl x  -- not reached: `exit` does not return

@[implemented_by runImpl]
opaque run {α : Type} [Nonempty α] (x : IO α) : α

/-- A libtorch tensor, Float64 on the CPU, used as a value. -/
structure T where
  tensor : Tensor

instance : Nonempty T := let ⟨t⟩ := (inferInstance : Nonempty Tensor); ⟨⟨t⟩⟩

/-- tch's kind codes. -/
def f64 : Int32 := 7
def i64 : Int32 := 4

namespace T

/-- One libtorch call, as a function on values. -/
@[inline] def lift (f : Tensor → IO Tensor) (a : T) : T := run do return ⟨← f a.tensor⟩
@[inline] def lift2 (f : Tensor → Tensor → IO Tensor) (a b : T) : T :=
  run do return ⟨← f a.tensor b.tensor⟩

/-! ## Making and reading tensors -/

def ofArray (xs : Array Float) (shape : Array Nat) : T :=
  run do return ⟨← Tensor.ofFloatArray ⟨xs⟩ (shape.map (·.toUInt64))⟩

/-- A vector (1-D). -/
def vec (xs : Array Float) : T := ofArray xs #[xs.size]
/-- A matrix from its rows. -/
def mat (rows : Array (Array Float)) : T :=
  ofArray (rows.foldl (· ++ ·) #[]) #[rows.size, (rows[0]?.map (·.size)).getD 0]
/-- A column (n × 1), numpy's `x.reshape(-1, 1)`. -/
def column (xs : Array Float) : T := ofArray xs #[xs.size, 1]
def scalar (x : Float) : T := ofArray #[x] #[]

def zeros (shape : Array Nat) : T :=
  run do return ⟨← Ops.zeros (shape.map (·.toInt64)) f64 (-1)⟩
def ones (shape : Array Nat) : T :=
  run do return ⟨← Ops.ones (shape.map (·.toInt64)) f64 (-1)⟩
instance : Inhabited T := ⟨zeros #[]⟩

def eye (n : Nat) : T := run do return ⟨← Ops.eye n.toInt64 f64 (-1)⟩
/-- `np.linspace(a, b, n)`, endpoints included. -/
def linspace (a b : Float) (n : Nat) : T :=
  run do return ⟨← Ops.linspace a b n.toInt64 f64 (-1)⟩

/-- The entries, row-major. -/
def data (a : T) : Array Float := run do return (← a.tensor.toFloatArray).data
def shape (a : T) : Array Nat := run do return (← a.tensor.shape).map (·.toNat)
def numel (a : T) : Nat := a.shape.foldl (· * ·) 1
/-- The only entry of a one-element tensor. -/
def item (a : T) : Float := a.data[0]!
/-- Entry `i` of a vector. -/
def at1 (a : T) (i : Nat) : Float := a.data[i]!
/-- Entry `(i, j)` of a matrix. -/
def at2 (a : T) (i j : Nat) : Float := a.data[i * a.shape[1]! + j]!
/-- The rows of a matrix. -/
def rows (a : T) : Array (Array Float) :=
  let d := a.data
  let c := a.shape[1]!
  (Array.range a.shape[0]!).map fun i => d.extract (i * c) (i * c + c)

/-! ## Arithmetic (broadcasting, like numpy) -/

instance : Add T := ⟨lift2 Tensor.add⟩
instance : Sub T := ⟨lift2 Tensor.sub⟩
instance : Mul T := ⟨lift2 Tensor.mul⟩
instance : Div T := ⟨lift2 Tensor.div⟩
instance : Neg T := ⟨lift Ops.neg⟩
instance : HAdd T Float T := ⟨fun a s => lift (Ops.add_scalar · s) a⟩
instance : HSub T Float T := ⟨fun a s => lift (Ops.sub_scalar · s) a⟩
instance : HMul T Float T := ⟨fun a s => lift (Ops.mul_scalar · s) a⟩
instance : HDiv T Float T := ⟨fun a s => lift (Ops.div_scalar · s) a⟩
instance : HMul Float T T := ⟨fun s a => lift (Ops.mul_scalar · s) a⟩
instance : HSub Float T T := ⟨fun s a => lift (fun t => do Ops.add_scalar (← Ops.neg t) s) a⟩
instance : HAdd Float T T := ⟨fun s a => lift (Ops.add_scalar · s) a⟩

/-- Number literals as 0-d tensors, which broadcast: `1.0 - ω`. -/
instance : OfScientific T := ⟨fun m s e => scalar (OfScientific.ofScientific m s e)⟩
instance {n : Nat} : OfNat T n := ⟨scalar n.toFloat⟩

/-- Matrix product, numpy's `np.dot` / `@`. -/
def mm (a b : T) : T := lift2 Tensor.matmul a b
/-- Transpose of a matrix, numpy's `.T`. -/
def tr (a : T) : T := lift (Ops.transpose · 0 1) a
def reshape (a : T) (shape : Array Int) : T := lift (Ops.reshape · (shape.map (·.toInt64))) a

def exp (a : T) : T := lift Ops.exp a
def log (a : T) : T := lift Ops.log a
def sqrt (a : T) : T := lift Ops.sqrt a
def square (a : T) : T := lift Ops.square a
def abs (a : T) : T := lift Ops.abs a
def sigmoid (a : T) : T := lift Ops.sigmoid a
def relu (a : T) : T := lift Ops.relu a
def pow (a : T) (p : Float) : T := lift (Ops.pow_tensor_scalar · p) a
/-- `1.0` where `a > x`, else `0.0`. -/
def gtF (a : T) (x : Float) : T := lift (fun t => do (← Ops.gt t x).toKind f64) a

/-! ## Reductions -/

def sum (a : T) : T := lift (Ops.sum · (-1)) a
def mean (a : T) : T := lift (Ops.mean · (-1)) a
/-- `np.sum(a, axis=d, keepdims=k)`. -/
def sumAxis (a : T) (d : Int) (keep := false) : T :=
  lift (Ops.sum_dim_intlist · (some #[d.toInt64]) keep (-1)) a
def meanAxis (a : T) (d : Int) (keep := false) : T :=
  lift (Ops.mean_dim · (some #[d.toInt64]) keep (-1)) a
/-- numpy's `np.var` / `np.std`: divides by `n` (ddof = 0). -/
def var (a : T) : T := lift (Ops.var · false) a
def std (a : T) : T := lift (Ops.std · false) a
def max (a : T) : T := lift Ops.max a
/-- The index of the largest entry (first on ties). -/
def argmax (a : T) : Nat := (lift (Ops.argmax · none false) a).item.toUInt64.toNat
/-- `softmax` along axis `d`. -/
def softmax (a : T) (d : Int) : T := lift (Ops.softmax · d.toInt64 (-1)) a

/-- The largest `|a - b|`, as a number. -/
def maxDiff (a b : T) : Float := (a - b).abs.max.item
/-- The largest `|a|`. -/
def maxAbs (a : T) : Float := a.abs.max.item

/-! ## Indexing -/

/-- Rows `start … start+len-1` along axis `d`. -/
def narrow (a : T) (d : Int) (start len : Nat) : T :=
  lift (Ops.narrow · d.toInt64 start.toInt64 len.toInt64) a
/-- The entries at `idx` along axis `d`, numpy's `a[idx]` / `a[:, idx]`. -/
def take (a : T) (d : Int) (idx : Array Nat) : T :=
  run do
    let i ← (← Tensor.ofFloatArray ⟨idx.map (·.toFloat)⟩ #[idx.size.toUInt64]).toKind i64
    return ⟨← Ops.index_select a.tensor d.toInt64 i⟩
def cat (xs : Array T) (d : Int) : T := run do return ⟨← Ops.cat (xs.map (·.tensor)) d.toInt64⟩

/-! ## Linear algebra (LAPACK through libtorch) -/

def det (a : T) : Float := (lift Ops.linalg_det a).item
/-- The `x` with `a x = b`. -/
def solve (a b : T) : T := lift2 (Ops.linalg_solve · · true) a b
def inv (a : T) : T := lift Ops.linalg_inv a
/-- The least-squares `x` minimising `‖a x - b‖`. -/
def lstsq (a b : T) : T :=
  run do return ⟨(← Ops.linalg_lstsq a.tensor b.tensor none "gelsd").1⟩
/-- Eigenvalues of a square matrix, as `(re, im)` pairs. -/
def eigvals (a : T) : Array (Float × Float) :=
  let ri := lift (fun t => do Ops.view_as_real (← Ops.linalg_eigvals t)) a
  ri.rows.map fun r => (r[0]!, r[1]!)

/-- Eigenvalues and eigenvectors (`np.linalg.eig`), real parts only: the
values as `(re, im)` pairs, and the vectors' real parts as the columns of a
matrix. Use them where `im = 0`. -/
def eig (a : T) : Array (Float × Float) × T :=
  run do
    let (vals, vecs) ← Ops.linalg_eig a.tensor
    let vals := T.mk (← Ops.view_as_real vals)
    let vecs := T.mk (← Ops.real vecs)
    return (vals.rows.map fun r => (r[0]!, r[1]!), vecs)

/-- `np.linalg.matrix_rank`. -/
def rank (a : T) : Nat := (lift (Ops.linalg_matrix_rank · 1e-10 false) a).item.toUInt64.toNat

/-! ## Gradients -/

/-- The gradients of the scalar `f xs` with respect to each of `xs`, from
torch's autograd. The leaves are made fresh, inside this one action. -/
def grads (f : Array T → T) (xs : Array T) : Array T := run do
  let leaves ← xs.mapM fun x => do Tensor.setRequiresGrad (← x.tensor.detach) true
  (f (leaves.map T.mk)).tensor.backward
  leaves.mapM fun l => do return T.mk (← l.grad)

/-- The derivative of `f` at `x`, for `f : ℝ → ℝ`. -/
def deriv (f : T → T) (x : Float) : Float :=
  (grads (fun xs => f xs[0]!) #[scalar x])[0]!.item

end T
end Course
