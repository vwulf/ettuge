import ProofFormerTorch.Backend
import ProofFormer.Lower
import ProofFormer.ChebT
import ProofFormer.Train

/-!
# ProofFormer's instances, lowered onto libtorch

`ProofFormer.Lower` proves when a block over another container is a block over
vectors, and `ProofFormer.ChebT` writes the continuous block as a tensor program.
This file runs both on the libtorch backend, and trains a block with torch's
autograd on the same task as the tape (`ProofFormer.Train`):

* `treeBlock`: a block on a tree of tokens, as one `[n, d]` torch tensor of its
  leaves (`Shaped.toVec` is the lowering);
* `chebBlock`: the continuous block on `[n, d]` coefficient tensors, with the
  three constant `n × n` matrices loaded once;
* `trainTorch`: the teacher–student run of `ProofFormer.Train.train`, with
  gradients from torch's autograd and the AdamW step written in torch ops, in
  the same order of floating-point operations as the tape's.
-/

namespace ProofFormer.TorchBackend

open ProofFormer ProofFormer.Backend TorchProof

/-! ## Trees -/

/-- A block on a tree, on libtorch: lower the leaves (left to right) to one
`[n, d]` tensor, run the tensor block, and read the rows back. -/
def treeBlock {d k h : Nat} (blk : Block (Vec d) (Vec k) (Vec h) Float) (scale : Float)
    (t : Tree (Vec d Float)) : List (Vec d Float) :=
  let xs := Shaped.leavesVec t.shaped
  let bt : BlockT Torch d k h := BlockT.ofBlock blk
  let out : Vec t.shape.leaves.length (Vec d Float) :=
    toDense (T := Torch) (bt.run scale (ofDense (T := Torch) (s := [_, d]) xs))
  out.toList

/-! ## The continuous block -/

/-- `CSeq.block` on libtorch: the coefficients as an `[n, d]` tensor, through
`CSeq.blockT`. -/
def chebBlock {n d k h : Nat} (blk : Block (Vec d) (Vec k) (Vec h) Float) (scale : Float)
    (u : CSeq n d) : CSeq n d :=
  let t : BlockT Torch d k h := BlockT.ofBlock blk
  let m (x : Vec n (Vec n Float)) : Torch [n, n] := ofDense (T := Torch) (s := [n, n]) x
  CSeq.ofDense <| toDense (T := Torch)
    (CSeq.blockT t (m (CSeq.weightMat n)) (m (CSeq.evalMat n)) (m (CSeq.interpMat n)) scale
      (ofDense (T := Torch) (s := [n, d]) (CSeq.toDense u)))

/-! ## Training with torch's autograd -/

/-- Fresh libtorch leaves holding a block's weights from the flat CPU backend,
recording operations for autograd.

This is an `IO` action, not a pure function like the backend's operations, on
purpose: a leaf accumulates gradients in place, so two training runs must not
share one. (A pure `BlockT Torch` value built from constants is computed once
and shared, which is right for weights that are only read.) -/
def BlockT.leavesOfFlat {d k h : Nat} (b : BlockT Flat d k h) : IO (BlockT Torch d k h) := do
  let c {s : List Nat} (x : Flat s) : IO (Torch s) := do
    return ⟨← (← Tensor.ofFloatArray x.data (s.toArray.map (·.toUInt64))).setRequiresGrad true⟩
  return { wq := ← c b.wq, wk := ← c b.wk, wv := ← c b.wv, w₁ := ← c b.w₁, b₁ := ← c b.b₁,
           w₂ := ← c b.w₂, b₂ := ← c b.b₂ }

/-- Apply `f` to each of the seven parameter tensors. -/
def mapP {d k h : Nat} (f : Tensor → IO Tensor) (b : BlockT Torch d k h) : IO (BlockT Torch d k h) :=
  return { wq := ⟨← f b.wq.tensor⟩, wk := ⟨← f b.wk.tensor⟩, wv := ⟨← f b.wv.tensor⟩,
           w₁ := ⟨← f b.w₁.tensor⟩, b₁ := ⟨← f b.b₁.tensor⟩, w₂ := ⟨← f b.w₂.tensor⟩,
           b₂ := ⟨← f b.b₂.tensor⟩ }

/-- Apply `f` to four blocks' parameters field by field, giving three blocks. -/
def zipP {d k h : Nat} (f : Tensor → Tensor → Tensor → Tensor → IO (Tensor × Tensor × Tensor))
    (a b c e : BlockT Torch d k h) : IO (BlockT Torch d k h × BlockT Torch d k h × BlockT Torch d k h) := do
  let (q₁, q₂, q₃) ← f a.wq.tensor b.wq.tensor c.wq.tensor e.wq.tensor
  let (k₁, k₂, k₃) ← f a.wk.tensor b.wk.tensor c.wk.tensor e.wk.tensor
  let (v₁, v₂, v₃) ← f a.wv.tensor b.wv.tensor c.wv.tensor e.wv.tensor
  let (x₁, x₂, x₃) ← f a.w₁.tensor b.w₁.tensor c.w₁.tensor e.w₁.tensor
  let (y₁, y₂, y₃) ← f a.b₁.tensor b.b₁.tensor c.b₁.tensor e.b₁.tensor
  let (z₁, z₂, z₃) ← f a.w₂.tensor b.w₂.tensor c.w₂.tensor e.w₂.tensor
  let (u₁, u₂, u₃) ← f a.b₂.tensor b.b₂.tensor c.b₂.tensor e.b₂.tensor
  let mk (q' k' v' x y z u : Tensor) : BlockT Torch d k h :=
    { wq := ⟨q'⟩, wk := ⟨k'⟩, wv := ⟨v'⟩, w₁ := ⟨x⟩, b₁ := ⟨y⟩, w₂ := ⟨z⟩, b₂ := ⟨u⟩ }
  return (mk q₁ k₁ v₁ x₁ y₁ z₁ u₁, mk q₂ k₂ v₂ x₂ y₂ z₂ u₂, mk q₃ k₃ v₃ x₃ y₃ z₃ u₃)

/-- The value of a 0-dimensional tensor. -/
def item (t : Tensor) : IO Float := return (← t.toFloatArray)[0]!

/-- Mean squared error of the block over a batch, as a torch scalar that keeps
the autograd graph: `(1/B) Σ_b mean((y_b - t_b)²)`, the tape's `batchGrad` loss. -/
def batchLoss {d k h n : Nat} (p : BlockT Torch d k h) (scale : Float)
    (data : Array (Tensor × Tensor)) : IO Tensor := do
  let mut acc ← Ops.zeros #[] f64 (-1)
  for (x, t) in data do
    let y := p.run scale (⟨x⟩ : Torch [n, d])
    let e ← y.tensor.sub t
    acc ← acc.add (← Ops.mean (← e.mul e) (-1))
  Ops.div_scalar acc data.size.toFloat

/-- AdamW state: first and second moments per parameter, and the step count. -/
structure AdamT (d k h : Nat) where
  m : BlockT Torch d k h
  v : BlockT Torch d k h
  t : Nat := 0

/-- One AdamW step, in the same floating-point operations as `Train.Adam.step`:
`m ← β₁m + (1-β₁)g`, `v ← β₂v + (1-β₂)g²`, `w ← w - lr·(m̂ / (√v̂ + ε) + wd·w)`.
The new weights are fresh leaves that require gradients. -/
def AdamT.step {d k h : Nat} (o : AdamT d k h) (w g : BlockT Torch d k h) (lr : Float)
    (β₁ : Float := 0.9) (β₂ : Float := 0.999) (ε : Float := 1e-8) (wd : Float := 0) :
    IO (AdamT d k h × BlockT Torch d k h) := do
  let t := o.t + 1
  let c₁ := 1 - Float.pow β₁ t.toFloat
  let c₂ := 1 - Float.pow β₂ t.toFloat
  let one (m v w g : Tensor) : IO (Tensor × Tensor × Tensor) := do
    let w ← w.detach
    let m ← (← Ops.mul_scalar m β₁).add (← Ops.mul_scalar g (1 - β₁))
    let v ← (← Ops.mul_scalar v β₂).add (← (← Ops.mul_scalar g (1 - β₂)).mul g)
    let u ← (← Ops.div_scalar m c₁).div (← Ops.add_scalar (← Ops.sqrt (← Ops.div_scalar v c₂)) ε)
    let u ← u.add (← Ops.mul_scalar w wd)
    let w ← w.sub (← Ops.mul_scalar u lr)
    return (m, v, ← w.setRequiresGrad true)
  let (m, v, w) ← zipP one o.m o.v w g
  return ({ m, v, t }, w)

open ProofFormer.Train in
/-- `Train.train` on libtorch: the same teacher, data, initial student and
optimiser, with gradients from torch's autograd. Returns the loss every `every`
steps. -/
def trainTorch (steps every : Nat) (lr : Float) : IO (List (Nat × Float)) := do
  let teacher := randBlock 1 1.0
  let data ← (batch 5 16).toArray.mapM fun x => do
    let xt ← Tensor.ofFloatArray x.data #[N.toUInt64, D.toUInt64]
    let tt ← Tensor.ofFloatArray (teacher.run scale x).data #[N.toUInt64, D.toUInt64]
    return (xt, tt)
  let w0 : BlockT Flat D K H := randBlock 2 0.5
  let mut w ← BlockT.leavesOfFlat w0
  let zero (t : Tensor) : IO Tensor := do Ops.zeros_like (← t.detach)
  let mut opt : AdamT D K H := { m := ← mapP zero w, v := ← mapP zero w }
  let mut log := #[]
  for s in [0:steps + 1] do
    let l ← batchLoss (n := N) w scale data
    if s % every == 0 then log := log.push (s, ← item l)
    if s < steps then
      l.backward
      let g ← mapP (fun t => t.grad) w
      let (o', w') ← opt.step w g lr
      opt := o'
      w := w'
  return log.toList

end ProofFormer.TorchBackend
