import LMProof.Ops
import TorchProof

/-!
# lmproof's decoder on libtorch

An instance of `LMProof.Lower.Ops IO Tensor`: each operation of the A1 decoder
as libtorch calls through torchproof, in Float64 on the CPU (or Float32 on
another device, by `Placement`):

* `embed`: `embedding(E, ids)`; `linear`: `F.linear`; `rmsnorm`: torch's
  `rms_norm`;
* `rope`: the rows viewed as `[batch, n, heads, hd]`, the two halves of each
  head rotated by `cos` and `sin` tables (computed in Lean, `ropeTables`) and
  joined with `cat`, as Hugging Face's `rotate_half`;
* `attention`: queries and keys as `[batch, heads, n, hd]`, key/value heads
  repeated `nh / nkv` times (`repeat_interleave`), `q kᵀ / √hd`, the upper
  triangle masked to `-∞`, `softmax`, `@ v`;
* `swiglu`: `silu(g) * u`; `crossEntropy`: `cross_entropy` with mean reduction;
* `moe`: as Hugging Face's Mixtral: `softmax` of the router logits, `topk`,
  renormalised; then for each expert, `index_select` of its rows, the SwiGLU,
  times the rows' weights, `index_add` into the output. Which rows go to which
  expert is read back from `topk`'s indices; the weights stay in the graph.

Every result keeps torch's autograd graph, so `backward` on the loss gives
gradients for any leaf that requires them.
-/

namespace LMProof.Torch

open TorchProof LMProof.Lower

/-- at::ScalarType codes beyond torchproof's `Kind`. -/
def int64Code : Int32 := 4
def boolCode : Int32 := 11

/-- Load a Float64 array with a shape. -/
def ofArr (a : FloatArray) (shape : Array Nat) : IO Tensor :=
  Tensor.ofFloatArray a (shape.map (·.toUInt64))

/-- Token ids as an int64 tensor. -/
def ofIds (ids : Array Nat) : IO Tensor := do
  (← ofArr ⟨ids.map (·.toFloat)⟩ #[ids.size]).toKind int64Code

def i64 (n : Nat) : Int64 := n.toInt64

/-- An expert's weights, or an error. -/
def expert (w1 w3 w2 : Array Tensor) (e : Nat) : IO (Tensor × Tensor × Tensor) :=
  match w1[e]?, w3[e]?, w2[e]? with
  | some a, some b, some c => pure (a, b, c)
  | _, _, _ => throw (IO.userError s!"no weights for expert {e}")

/-- The MoE layer (see the module doc). -/
def moeLayer (rows E k : Nat) (h router : Tensor) (w1 w3 w2 : Array Tensor) : IO (Tensor × Tensor) := do
  let logits ← Tensor.linear h router
  let probs ← Ops.softmax logits 1 (-1)
  let (vals, idx) ← Ops.topk probs (i64 k) 1 true true
  let wts ← Ops.div vals (← Ops.sum_dim_intlist vals (some #[1]) true (-1))
  let wts ← Ops.reshape wts #[i64 (rows * k)]
  let chosen ← (← idx.toKind 7).toFloatArray
  let mut out ← Ops.zeros_like h
  for e in [0:E] do
    -- The rows routed to `e` and their slots, slot-major as Hugging Face's `torch.where`.
    let mut toks := #[]
    let mut slots := #[]
    for j in [0:k] do
      for r in [0:rows] do
        if chosen[r * k + j]!.toUInt64.toNat == e then
          toks := toks.push r
          slots := slots.push (r * k + j)
    if toks.isEmpty then continue
    let (a, b, c) ← expert w1 w3 w2 e
    let ti ← ofIds toks
    let x ← Ops.index_select h 0 ti
    let y ← Tensor.linear (← Tensor.mul (← Ops.silu (← Tensor.linear x a)) (← Tensor.linear x b)) c
    let ws ← Ops.reshape (← Ops.index_select wts 0 (← ofIds slots)) #[i64 toks.size, 1]
    out ← Ops.index_add out 0 ti (← Tensor.mul y ws)
  return (out, logits)

instance ops : Ops IO Tensor where
  embed _ ids E := do Ops.embedding E (← ofIds ids) (-1) false false
  linear _ _ _ W x := Tensor.linear x W
  rmsnorm eps _ d x w := Ops.rms_norm x #[i64 d] (some w) (some eps)
  rope theta rows n heads hd x := do
    let half := hd / 2
    let (cs, sn) := LMProof.Model.ropeTables theta n hd
    let c ← ofArr cs #[1, n, 1, half]
    let s ← ofArr sn #[1, n, 1, half]
    let x ← Ops.reshape x #[i64 (rows / n), i64 n, i64 heads, i64 hd]
    let x1 ← Ops.narrow x 3 0 (i64 half)
    let x2 ← Ops.narrow x 3 (i64 half) (i64 half)
    let y1 ← Tensor.sub (← Tensor.mul x1 c) (← Tensor.mul x2 s)
    let y2 ← Tensor.add (← Tensor.mul x2 c) (← Tensor.mul x1 s)
    Ops.reshape (← Ops.cat #[y1, y2] 3) #[i64 rows, i64 (heads * hd)]
  attention batch n nh nkv hd q k v := do
    let heads (t : Tensor) (h : Nat) : IO Tensor := do
      Ops.transpose (← Ops.reshape t #[i64 batch, i64 n, i64 h, i64 hd]) 1 2
    let q ← heads q nh
    let k ← Ops.repeat_interleave_self_int (← heads k nkv) (i64 (nh / nkv)) (some 1) none
    let v ← Ops.repeat_interleave_self_int (← heads v nkv) (i64 (nh / nkv)) (some 1) none
    let s ← Tensor.mulScalar (← Tensor.matmul q (← Ops.transpose k 2 3)) (1 / Float.sqrt hd.toFloat)
    let mask ← (← ofArr ⟨(Array.range (n * n)).map fun j => if j % n > j / n then 1 else 0⟩ #[n, n]).toKind boolCode
    let s ← Ops.masked_fill s mask (-1.0 / 0.0)
    let p ← Tensor.softmax s (-1)
    let o ← Ops.contiguous (← Ops.transpose (← Tensor.matmul p v) 1 2)
    Ops.reshape o #[i64 (batch * n), i64 (nh * hd)]
  swiglu g u := do Tensor.mul (← Ops.silu g) u
  add a b := Tensor.add a b
  scale k x := Tensor.mulScalar x k
  crossEntropy _ _ targets l := do
    Ops.reshape (← Ops.cross_entropy_loss l (← ofIds targets) none 1 (-100) 0.0) #[1]
  moe rows _ _ E k h router w1 w3 w2 := moeLayer rows E k h router w1 w3 w2

/-- Every parameter as a Float64 tensor of its shape, requiring gradients if
asked. -/
def params (c : LMProof.Model.Config) (ps : Array FloatArray) (grad := false) : IO (Array Tensor) :=
  (c.specs.zip ps).mapM fun ((_, shape), a) => do
    let t ← ofArr a shape.toArray
    if grad then t.setRequiresGrad true else pure t

end LMProof.Torch
