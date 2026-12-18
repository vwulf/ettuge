import AtenModel.NN

/-!
# Backward kernels with no Python decomposition (tier M8)

M6 and M7 followed PyTorch's backward decompositions, the Python functions in
`torch/_decomp/decompositions.py`. Convolution and upsampling have none: their
backwards are ATen kernels (`convolution_backward`, `upsample_nearest*d_backward`,
`upsample_linear1d_backward`, `upsample_bilinear2d_backward`,
`upsample_trilinear3d_backward`), so there is no Python to follow. The
reference for them has to come from the model itself.

All of these forwards are linear in each input taken alone: convolution in its
input (weight fixed), in its weight (input fixed), and in its bias; upsampling in
its input. The derivative of a linear map is the map itself, so column `k` of
its Jacobian is the forward applied to the unit tensor `eₖ`, and the backward
of an output gradient `g` is `grad[k] = ⟨g, f(eₖ)⟩`. `vjp` computes exactly
that from the model's forward and nothing else; it is the reference the M8
check holds libtorch's kernels to.

The file also writes each backward directly, as the transpose of the forward's
index rule: walk the outputs in row-major order, and add `g[o]` times each
coefficient the forward read into the input entry it read it from. That is what
the ATen kernels do (in their own order), and what a training step on the model
would call. The check holds these to `vjp` as well.

Neither is exact against libtorch: sums are taken in a different order, so the
checks scale their tolerance by the size of the terms, as M3's do.
-/

namespace AtenModel

open T

namespace Kernel

/-! ## The derivative of a linear forward -/

/-- The unit tensor `eₖ` of shape `s`: 1 at row-major offset `k`, 0 elsewhere. -/
def basis (s : List Nat) (k : Nat) : T Float :=
  ⟨s, (Array.replicate (numel s) 0.0).set! k 1.0⟩

/-- `⟨a, b⟩`, left to right. -/
def dot (a b : Array Float) : Float := Id.run do
  let mut s := 0.0
  for k in [0:a.size] do s := s + a[k]! * b.getD k 0.0
  return s

/-- The backward of a linear forward `f` on inputs of shape `s`, at the output
gradient `g`: entry `k` is `⟨g, f(eₖ)⟩`, the `k`-th column of `f`'s Jacobian
(which is `f` itself) against `g`. -/
def vjp (f : T Float → Except String (T Float)) (s : List Nat) (g : T Float) : Except String (T Float) := do
  let mut d : Array Float := Array.mkEmpty (numel s)
  for k in [0:numel s] do
    let col ← f (basis s k)
    if col.shape != g.shape then
      throw s!"grad_output has shape {g.shape}, the forward's output has shape {col.shape}"
    d := d.push (dot col.data g.data)
  return ⟨s, d⟩

theorem basis_shape (s : List Nat) (k : Nat) : (basis s k).shape = s := rfl

theorem basis_wf (s : List Nat) (k : Nat) : (basis s k).WF := by
  simp [basis, WF]

/-! ## Convolution -/

/-- Add `v` at offset `k`. -/
@[inline] def bump (a : Array Float) (k : Nat) (v : Float) : Array Float :=
  a.modify k (· + v)

/-- `convolution_backward(grad_output, input, weight, bias_sizes, stride, padding,
dilation, transposed, output_padding, groups, output_mask)`, all three outputs:
`(grad_input, grad_weight, grad_bias)`. The transpose of `NN.convolution`'s index
rule: output `(b, co, o)` read `x[b, cIn, j] · w[…, kk]` for each tap, so it adds
`g · w` to `grad_input[b, cIn, j]` and `g · x` to `grad_weight[…, kk]`, and `g`
to `grad_bias[co]`. Taps in the padding read nothing and get nothing. -/
def convolutionBackward (g0 x0 w : T Float) (stride padding dilation : List Int) (transposed : Bool)
    (outPad : List Int) (groups : Int) : Except String (T Float × T Float × T Float) := do
  -- the forward's argument checks and output shape
  let y ← NN.convolution x0 w none stride padding dilation transposed outPad groups
  if g0.shape != y.shape then
    throw s!"grad_output has shape {g0.shape}, the convolution's output has shape {y.shape}"
  let k := w.shape.length - 2
  let (x, unb) ← NN.batched "conv" x0 k
  let g := if unb then g0.withShape (1 :: g0.shape) else g0
  let grp := groups.toNat
  let cin := x.shape.getD 1 0
  let (cout, cinG, coutG) :=
    if transposed then (w.shape.getD 1 0 * grp, cin / grp, w.shape.getD 1 0)
    else (w.shape.getD 0 0, cin / grp, w.shape.getD 0 0 / grp)
  let K := w.shape.drop 2
  let kIdx := (List.range (numel K)).map (unravel K)
  let S := x.shape.drop 2
  let inside := fun (j : List Int) => (List.range k).all fun a => 0 ≤ j.getD a 0 ∧ j.getD a 0 < (S.getD a 0 : Int)
  let mut gx := Array.replicate (numel x.shape) 0.0
  let mut gw := Array.replicate (numel w.shape) 0.0
  let mut gb := Array.replicate cout 0.0
  for oi in [0:numel g.shape] do
    let i := unravel g.shape oi
    let gv := g.data[oi]!
    let (bi, co, o) := (i.getD 0 0, i.getD 1 0, i.drop 2)
    gb := bump gb co gv
    let gp := co / coutG
    for ci in [0:cinG] do
      let cIn := gp * cinG + ci
      for kk in kIdx do
        let tap : Option (List Int) :=
          if transposed then
            let js := (List.range k).map fun a =>
              ((o.getD a 0 : Int) + padding.getD a 0 - (kk.getD a 0 : Int) * dilation.getD a 1)
            if (List.range k).all fun a => js.getD a 0 % stride.getD a 1 == 0 then
              some ((List.range k).map fun a => js.getD a 0 / stride.getD a 1)
            else none
          else
            some ((List.range k).map fun a =>
              (o.getD a 0 : Int) * stride.getD a 1 - padding.getD a 0 + (kk.getD a 0 : Int) * dilation.getD a 1)
        if let some j := tap then
          if inside j then
            let xi := bi :: cIn :: j.map Int.toNat
            let wi := if transposed then cIn :: (co % coutG) :: kk else co :: ci :: kk
            gx := bump gx (ravel x.shape xi) (gv * w.get wi)
            gw := bump gw (ravel w.shape wi) (gv * x.get xi)
  return (NN.unbatch unb ⟨x.shape, gx⟩, ⟨w.shape, gw⟩, ⟨[cout], gb⟩)

/-- The reference: `convolution`'s derivative in each argument, from the model's
forward alone. The input and weight gradients differentiate the bias-free
convolution (the bias only shifts it); the bias gradient differentiates
`b ↦ convolution(0, 0, b)`. -/
def convolutionDerivative (g x w : T Float) (stride padding dilation : List Int) (transposed : Bool)
    (outPad : List Int) (groups : Int) : Except String (T Float × T Float × T Float) := do
  let conv := fun (x w : T Float) (b : Option (T Float)) =>
    NN.convolution x w b stride padding dilation transposed outPad groups
  let _ ← conv x w none
  let cout := if transposed then w.shape.getD 1 0 * groups.toNat else w.shape.getD 0 0
  let zx := ⟨x.shape, Array.replicate (numel x.shape) 0.0⟩
  let zw := ⟨w.shape, Array.replicate (numel w.shape) 0.0⟩
  let gx ← vjp (conv · w none) x.shape g
  let gw ← vjp (conv x · none) w.shape g
  let gb ← vjp (fun b => conv zx zw (some b)) [cout] g
  return (gx, gw, gb)

/-! ## Upsampling -/

/-- `upsample_nearest{1,2,3}d_backward`: each output entry sends its gradient to
the one input entry `NN.upsampleNearest` copied it from. -/
def upsampleNearestBackward (g : T Float) (k : Nat) (out inSize : List Int) : Except String (T Float) := do
  if inSize.length != k + 2 then throw s!"Expected input_size to have {k + 2} elements"
  let xs := inSize.map Int.toNat
  let y ← NN.upsampleNearest ⟨xs, Array.replicate (numel xs) 0.0⟩ k out
  if g.shape != y.shape then throw s!"grad_output has shape {g.shape}, expected {y.shape}"
  let S := xs.drop 2
  let O := out.map Int.toNat
  let mut gx := Array.replicate (numel xs) 0.0
  for oi in [0:numel g.shape] do
    let i := unravel g.shape oi
    let src := i.take 2 ++ (List.range k).map fun a => NN.nearestIdx (i.getD (a + 2) 0) (S.getD a 1) (O.getD a 1)
    gx := bump gx (ravel xs src) g.data[oi]!
  return ⟨xs, gx⟩

/-- `upsample_{linear1d,bilinear2d,trilinear3d}_backward`: each output entry sends
`weight · g` to each of the `2ᵏ` input entries `NN.upsampleLinear` mixed, with
the same weights. -/
def upsampleLinearBackward (g : T Float) (k : Nat) (out inSize : List Int) (alignCorners : Bool) :
    Except String (T Float) := do
  if inSize.length != k + 2 then throw s!"Expected input_size to have {k + 2} elements"
  let xs := inSize.map Int.toNat
  let y ← NN.upsampleLinear ⟨xs, Array.replicate (numel xs) 0.0⟩ k out alignCorners
  if g.shape != y.shape then throw s!"grad_output has shape {g.shape}, expected {y.shape}"
  let S := xs.drop 2
  let O := out.map Int.toNat
  let mut gx := Array.replicate (numel xs) 0.0
  for oi in [0:numel g.shape] do
    let i := unravel g.shape oi
    let taps := (List.range k).map fun a =>
      let n := S.getD a 1
      let src := NN.linearSource (i.getD (a + 2) 0) n (O.getD a 1) alignCorners
      let i0 := min src.floor.toUInt64.toNat (n - 1)
      let i1 := if i0 < n - 1 then i0 + 1 else i0
      let l1 := src - i0.toFloat
      [(i0, 1.0 - l1), (i1, l1)]
    let combos := taps.foldr (fun t acc => t.flatMap fun p => acc.map (p :: ·)) [[]]
    for c in combos do
      let wt := c.foldl (fun w p => w * p.2) 1.0
      gx := bump gx (ravel xs (i.take 2 ++ c.map (·.1))) (wt * g.data[oi]!)
  return ⟨xs, gx⟩

/-- The reference for both upsampling backwards: the derivative of the forward. -/
def upsampleDerivative (forward : T Float → Except String (T Float)) (g : T Float) (inSize : List Int) :
    Except String (T Float) :=
  vjp forward (inSize.map Int.toNat) g

end Kernel

end AtenModel
