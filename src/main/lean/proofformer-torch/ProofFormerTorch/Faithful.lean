import ProofFormerTorch.Lowered

/-!
# A faithful softmax for the continuous block (the paper's exercise 8)

`CSeq.attention` applies the softmax to the *coefficients* of each row of the
score kernel `S(x, y) = Σ_c q_c(x) k_c(y)`, as Laakkonen's post does. The
specification is a softmax of the *function* `y ↦ S(x, y)`:

  `A(x, y) = exp(S(x, y)/s) / ∫ exp(S(x, y')/s) dy'`,  `out(x) = ∫ A(x, y) v(y) dy`.

`faithfulAttention` computes that on the Chebyshev node grid: sample `S` at the
`n × n` nodes (`E S Eᵀ`), exponentiate, divide each row by its integral with
Fejér's quadrature weights (the weights that integrate the degree-`< n`
interpolant exactly), and interpolate back to an `n × n` coefficient kernel
(`I A Iᵀ`). Applying it to `v` is then the block's usual `A W v`.

`reference` is the same specification on a much finer grid (`M` nodes, values
only, no interpolation). `compare` measures both attentions against it at the
fine nodes, for the same queries, keys and values.

Everything here is libtorch: the grids, the transforms and the softmax.
-/

namespace ProofFormer.TorchBackend.Faithful

open ProofFormer TorchProof

/-! ## Matrices on the Chebyshev grid -/

def pi : Float := 3.141592653589793

/-- `θ_a = π (a + ½) / M`, so the nodes are `x_a = cos θ_a`. -/
def angles (M : Nat) : IO Tensor := do
  let a ← Ops.arange M.toFloat f64 (-1)
  Ops.mul_scalar (← Ops.add_scalar a 0.5) (pi / M.toFloat)

/-- `E a k = T_k(x_a) = cos(k θ_a)`: `[M, n]`, coefficients to values at `M` nodes. -/
def evalAt (M n : Nat) : IO Tensor := do
  let k ← Ops.arange n.toFloat f64 (-1)
  Ops.cos (← Ops.outer (← angles M) k)

/-- `I k a = (2 - [k = 0]) / M · T_k(x_a)`: `[M, M]`, values at the `M` nodes to
the degree-`< M` interpolant's coefficients. -/
def interp (M : Nat) : IO Tensor := do
  let e ← (← evalAt M M).t
  let c ← Tensor.ofFloatArray ⟨(Array.range M).map fun k => if k = 0 then 1 / M.toFloat else 2 / M.toFloat⟩
    #[M.toUInt64, 1]
  e.mul c

/-- `∫_{-1}^1 T_k`, `k < M`, as a tensor. -/
def intT (M : Nat) : IO Tensor :=
  Tensor.ofFloatArray ⟨(Array.range M).map fun k => chebIntT (α := Float) k⟩ #[M.toUInt64]

/-- Fejér's first rule: `w_a = Σ_k (∫ T_k) I k a`, so `Σ_a w_a f(x_a)` is the
integral of the interpolant of `f`. -/
def fejer (M : Nat) : IO Tensor := do Ops.mv (← (← interp M).t) (← intT M)

/-! ## Attention three ways -/

/-- A tensor from nested vectors. -/
def mat {n m : Nat} (x : Vec n (Vec m Float)) : IO Tensor :=
  (ofDenseIO (s := [n, m]) x) >>= fun t => pure t.tensor

/-- Softmax along `y` of `S / scale`, with the integral over `y` taken by the
weights `w`: `exp(S/scale) / (exp(S/scale) w)`. The row maximum is subtracted
first, which changes nothing but the overflow. -/
def softmaxWeighted (S : Tensor) (scale : Float) (w : Tensor) : IO Tensor := do
  let z ← Ops.div_scalar S scale
  let mx ← Ops.amax z #[-1] true
  let e ← Ops.exp (← z.sub mx)
  let den ← Ops.unsqueeze (← Ops.mv e w) (-1)
  e.div den

/-- The queries, keys and values of the block's attention, as `[n, ·]`
coefficient tensors, and the score kernel's coefficients `S = Q Kᵀ`. -/
structure QKV where
  q : Tensor
  k : Tensor
  v : Tensor
  S : Tensor

def qkv {n d k h : Nat} (blk : Block (Vec d) (Vec k) (Vec h) Float) (u : CSeq n d) : IO QKV := do
  let U ← mat (CSeq.toDense u)
  let q ← Tensor.linear U (← mat blk.wq)
  let kk ← Tensor.linear U (← mat blk.wk)
  let v ← Tensor.linear U (← mat blk.wv)
  return { q, k := kk, v, S := ← q.matmul (← kk.t) }

/-- The post's attention: softmax over each row of `S`'s coefficients, then
`A W v`. This is `CSeq.attention`, on torch. -/
def coeffAttention (n : Nat) (p : QKV) (scale : Float) : IO Tensor := do
  let A ← Ops.softmax (← Ops.div_scalar p.S scale) (-1) (-1)
  A.matmul (← (← mat (CSeq.weightMat n)).matmul p.v)

/-- The faithful attention on the `n`-node grid. Also returns the kernel's
coefficients, to check what it integrates to. -/
def faithfulKernel (n : Nat) (p : QKV) (scale : Float) : IO Tensor := do
  let E ← mat (CSeq.evalMat n)
  let I ← mat (CSeq.interpMat n)
  let Sv ← (← E.matmul p.S).matmul (← E.t)
  let Av ← softmaxWeighted Sv scale (← fejer n)
  (← I.matmul Av).matmul (← I.t)

def faithfulAttention (n : Nat) (p : QKV) (scale : Float) : IO Tensor := do
  (← faithfulKernel n p scale).matmul (← (← mat (CSeq.weightMat n)).matmul p.v)

/-- The specification on `M` fine nodes, as values there: `[M, d]`. -/
def reference (M : Nat) (p : QKV) (scale : Float) : IO Tensor := do
  let n := (← p.S.shape)[0]!.toNat
  let E ← evalAt M n
  let qf ← E.matmul p.q
  let kf ← E.matmul p.k
  let vf ← E.matmul p.v
  let w ← fejer M
  let A ← softmaxWeighted (← qf.matmul (← kf.t)) scale w
  -- `Σ_b w_b A(x_a, y_b) v(y_b)`.
  A.matmul (← vf.mul (← Ops.unsqueeze w (-1)))

/-- The largest absolute entry. -/
def maxAbs (t : Tensor) : IO Float := do item (← Ops.max (← Ops.abs t))

/-- For one `n`: the largest error of the coefficient-wise and of the faithful
attention against the reference, over the `M` fine nodes and every channel. -/
def compare {d k h : Nat} (blk : Block (Vec d) (Vec k) (Vec h) Float) (scale : Float) (n M : Nat)
    (f : Fin d → Float → Float) : IO (Float × Float) := do
  let u : CSeq n d := Vec.ofFn fun c => CFun.ofFn (f c)
  let p ← qkv blk u
  let r ← reference M p scale
  let E ← evalAt M n
  let errOf (att : Tensor) : IO Float := do maxAbs (← (← E.matmul att).sub r)
  return (← errOf (← coeffAttention n p scale), ← errOf (← faithfulAttention n p scale))

/-- `∫ A(x, y) dy` at the `M` fine nodes `x`, for a kernel given by its
coefficients: a softmax should give one everywhere. Returns the largest
deviation from one. -/
def rowIntegralError (A : Tensor) (M : Nat) : IO Float := do
  let n := (← A.shape)[0]!.toNat
  let rows ← Ops.mv A (← intT n)          -- coefficients in x of ∫ A(x, y) dy
  maxAbs (← Ops.sub_scalar (← Ops.mv (← evalAt M n) rows) 1)

/-- The demo's weights (`ProofFormer.Demo.blk`): model and key width 2,
hidden width 3. -/
def demoBlk : Block (Vec 2) (Vec 2) (Vec 3) Float where
  wq := Vec.ofFn fun i => Vec.ofFn fun j => #[#[0.5, -0.2], #[0.1, 0.3]][i]![j]!
  wk := Vec.ofFn fun i => Vec.ofFn fun j => #[#[0.4, 0.1], #[-0.3, 0.2]][i]![j]!
  wv := Vec.ofFn fun i => Vec.ofFn fun j => #[#[1.0, 0.0], #[0.0, 1.0]][i]![j]!
  l₁ := ⟨Vec.ofFn fun i => Vec.ofFn fun j => #[#[0.2, -0.1], #[0.3, 0.4], #[-0.5, 0.1]][i]![j]!,
         Vec.ofFn fun i => #[0.0, 0.1, 0.0][i]!⟩
  l₂ := ⟨Vec.ofFn fun i => Vec.ofFn fun j => #[#[0.3, -0.2, 0.1], #[0.1, 0.2, -0.3]][i]![j]!,
         Vec.ofFn fun i => #[0.0, 0.0][i]!⟩

/-- The demo's input: `sin 3x` and `x²` on two channels. -/
def demoInput (c : Fin 2) (x : Float) : Float := if c.val = 0 then Float.sin (3 * x) else x * x

end ProofFormer.TorchBackend.Faithful
