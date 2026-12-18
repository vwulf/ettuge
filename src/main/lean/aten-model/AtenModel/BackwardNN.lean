import AtenModel.Backward

/-!
# The rest of PyTorch's backward decompositions (tier M7)

M6 wrote 30 of the backward decompositions in `torch/_decomp/decompositions.py`.
This file writes the remaining ones that a CPU training step on Core ATen can
reach: the network-layer backwards (max pooling, reflection padding, `unfold`,
`col2im`, group and RMS normalisation), the losses (`nll_loss`, `nll_loss2d`,
`soft_margin_loss`) and the activations with extra state (`_prelu_kernel`,
`rrelu_with_noise`, `native_dropout`). As in M6, each follows the Python
statement by statement over the model's operations and cites its line, at
PyTorch v2.15.

Convolution and upsampling have no entry in the table: their backwards are
ATen kernels (`convolution_backward`, `upsample_*_backward`), and a compiler
either calls them or differentiates the forward decomposition. So there is no
Python to follow for them, and they are not here.
-/

namespace AtenModel

namespace Decomp

namespace Backward

open Core

/-! ## Activations with state -/

/-- `:316 _prelu_kernel_backward`: `(where(x > 0, g, w·g), where(x > 0, 0, x·g))`. -/
def preluKernelBackward (g x w : T Float) : Except String (T Float × T Float) := do
  let pos := cmpS (· > ·) x 0.0
  let inputGrad ← where_ pos g (← mul w g)
  let weightGrad ← where_ pos (sc 0.0) (← mul x g)
  return (inputGrad, weightGrad)

/-- `:329 rrelu_with_noise_backward`: in training, `g · noise` (the noise holds
the slope the forward drew, 1 where `x > 0`); otherwise `leaky_relu_backward`
with the mean slope. -/
def rreluWithNoiseBackward (g x noise : T Float) (lower upper : Float) (training : Bool) : R := do
  if training then mul g noise
  else leakyReluBackward g x ((lower + upper) / 2.0)

/-- `:1130 native_dropout_backward`: `grad_output * (mask * scale)`. -/
def nativeDropoutBackward (g mask : T Float) (scale : Float) : R := mul g (mulS mask scale)

/-! ## Losses -/

/-- `:710 soft_margin_loss_backward`: `target * g * (sigmoid(target * x) - 1)`, over `numel` for the mean. -/
def softMarginLossBackward (g x t : T Float) (reduction : Int) : R := do
  let gi ← mul (← mul t g) (subS (sigmoid (← mul t x)) 1.0)
  return if reduction == 1 then divS gi (numel x.shape).toFloat else gi

/-- `:501 _nll_loss_backward`, shared by `nll_loss_backward` and
`nll_loss2d_backward`: scatter `-1` at each target class, then scale by the
(weighted, unignored) gradient. -/
def nllLossBackwardCore (g x : T Float) (t : T Int) (w : Option (T Float)) (reduction ignore : Int)
    (totalWeight : Float) : R := do
  let r := x.shape.length
  let ch : Nat := if r < 2 then 0 else 1
  let g := if reduction == 1 then divS g totalWeight else g
  let t : T Int := if r == 1 && t.shape.length > 0 then ⟨[], #[t.data.getD 0 0]⟩ else t
  let t ← t.unsqueeze ch
  let keep : T Float := t.map fun k => Scalar.bool (k != ignore)
  let safe : T Int := t.map fun k => if k != ignore then k else 0
  let gi ← (zeros x.shape).scatterValue ch safe (-1.0)
  let g ← if r > g.shape.length && g.shape.length > 0 then g.unsqueeze ch else pure g
  let g ← match w with
    | none => pure g
    | some w => mul g (w.withShape ((List.replicate r 1).set ch (w.shape.getD 0 0)))
  let g ← where_ keep g (sc 0.0)
  mul gi g

/-- `:564 nll_loss_backward`: its argument checks, then `_nll_loss_backward`. -/
def nllLossBackward (g x : T Float) (t : T Int) (w : Option (T Float)) (reduction ignore : Int)
    (totalWeight : Float) : R := do
  let r := x.shape.length
  if r > 2 then throw s!"input tensor should be 1D or 2D, got {r}D"
  if t.shape.length > 1 then throw s!"0D or 1D target tensor expected, multi-target not supported, got {t.shape.length}D"
  let noBatch := r == 1 && t.shape.isEmpty
  if !(noBatch || x.shape.head? == t.shape.head?) then throw s!"size mismatch (got input: {x.shape}, target: {t.shape})"
  if let some w := w then
    if numel w.shape != x.shape.getLast?.getD 0 then throw "weight tensor should be defined either for all or no classes"
  if reduction == 0 && r == 2 then
    if g.shape != [x.shape.getD 0 0] then
      throw s!"Expected a tensor of dimension 1 and tensor.size[0] == {x.shape.getD 0 0} but got: dimension {g.shape.length}"
  else if !(g.shape.length ≤ 1 && numel g.shape == 1) then
    throw s!"Expected a single element grad_output tensor, but got: {g.shape}"
  nllLossBackwardCore g x t w reduction ignore totalWeight

/-- `:615 nll_loss2d_backward`: `(N, C, H, W)` input, `(N, H, W)` target. -/
def nllLoss2dBackward (g x : T Float) (t : T Int) (w : Option (T Float)) (reduction ignore : Int)
    (totalWeight : Float) : R := do
  if x.shape.length != 4 then throw s!"only batches of spatial inputs supported (4D tensors), but got input of dimension: {x.shape.length}"
  if t.shape.length != 3 then throw s!"only batches of spatial targets supported (3D tensors) but got targets of dimension: {t.shape.length}"
  if !(x.shape.getD 0 0 == t.shape.getD 0 0 && x.shape.getD 2 0 == t.shape.getD 1 0 && x.shape.getD 3 0 == t.shape.getD 2 0) then
    throw s!"size mismatch (got input: {x.shape}, target: {t.shape}"
  nllLossBackwardCore g x t w reduction ignore totalWeight

/-! ## Normalisation -/

/-- `:1723 native_group_norm_backward`, all three outputs. `mean` and `rstd` are
the forward's, of shape `(N, group)`. -/
def groupNormBackward (g x mean rstd : T Float) (gamma : Option (T Float)) (N C HxW group : Nat) :
    Except String (T Float × T Float × T Float) := do
  if numel x.shape != N * C * HxW then throw s!"Expect input to have {N * C * HxW} elements"
  if mean.shape != [N, group] then throw s!"Expect mean to have shape ({N}, {group}, but got {mean.shape}"
  let cpg := C / group
  if C != cpg * group then
    throw s!"Expect number of channels {C} to be evenly-divisible by number of groups {group}"
  let i := Int.ofNat
  let ds ← sum (← (← mul g x).reshape [i N, i C, i HxW]) (some [2]) false
  let db ← sum (← g.reshape [i N, i C, i HxW]) (some [2]) false
  let s := 1.0 / (HxW * cpg).toFloat
  let (dsVal, dbVal, c1) ← match gamma with
    | some gm => do
      let gu ← gm.unsqueeze 0
      let dsv ← sum (← (← mul ds gu).reshape [i N, i group, i cpg]) (some [2]) false
      let dbv ← sum (← (← mul db gu).reshape [i N, i group, i cpg]) (some [2]) false
      pure (dsv, dbv, ← mul (← rstd.unsqueeze (-1)) (← gm.reshape [1, i group, i cpg]))
    | none => do
      let dsv ← sum (← ds.reshape [i N, i group, i cpg]) (some [2]) false
      let dbv ← sum (← db.reshape [i N, i group, i cpg]) (some [2]) false
      pure (dsv, dbv, ← mul (← rstd.unsqueeze (-1)) (T.tabulate [1, group, cpg] fun _ => 1.0))
  -- addcmul(-ds_val, db_val, mean) * rstd * rstd * rstd * s
  let c2 := mulS (← mul (← mul (← mul (← add (neg dsVal) (← mul dbVal mean)) rstd) rstd) rstd) s
  let c3 ← sub (← mul (neg c2) mean) (mulS (← mul dbVal rstd) s)
  let c1 ← c1.unsqueeze (-1)
  let c2 := c2.withShape (c2.shape ++ [1, 1])
  let c3 := c3.withShape (c3.shape ++ [1, 1])
  let dInput ← add (← add (← mul (← g.reshape [i N, i group, i cpg, i HxW]) c1)
    (← mul (← x.reshape [i N, i group, i cpg, i HxW]) c2)) c3
  let dInput := dInput.withShape x.shape
  let dGamma ← sum (← mul (← sub (← ds.reshape [i N, i group, i cpg])
    (← mul (← db.reshape [i N, i group, i cpg]) (← mean.unsqueeze (-1)))) (← rstd.unsqueeze (-1))) (some [0]) false
  let dGamma ← dGamma.reshape [i C]
  let dBias ← sum db (some [0]) false
  return (dInput, dGamma, dBias)

/-- `:2030 _fused_rms_norm_backward`. `rstd` is the forward's (leading axes,
then 1s). -/
def fusedRmsNormBackward (g x : T Float) (ns : List Nat) (rstd : T Float) (w : Option (T Float)) :
    Except String (T Float × Option (T Float)) := do
  let r := x.shape.length
  let axis := r - ns.length
  let inner : List Int := (List.range r).filter (· ≥ axis) |>.map Int.ofNat
  let outer : List Int := (List.range r).filter (· < axis) |>.map Int.ofNat
  let N := numel (x.shape.drop axis)
  let M := numel (x.shape.take axis)
  if M == 0 || N == 0 then
    return (zeros x.shape, w.map fun _ => zeros (x.shape.drop axis))
  let rstd := rstd.withShape (rstd.shape ++ List.replicate (r - rstd.shape.length) 1)
  let gxh ← match w with | some w => mul g w | none => pure g
  let xHat ← mul x rstd
  let sumVal ← sum (← mul xHat gxh) (some inner) true
  let dInput ← mul (← sub gxh (← mul (divS xHat N.toFloat) sumVal)) rstd
  let dWeight ← match w with
    | none => pure none
    | some _ => do
      let p ← mul g xHat
      some <$> (if outer.isEmpty then pure p else sum p (some outer) false)
  return (dInput, dWeight)

/-! ## Pooling, padding and windows -/

/-- `:6113 max_pool2d_with_indices_backward`: `scatter_add` of each plane's
gradients into the positions its indices name. The pooling geometry is not
needed: the indices carry it. -/
def maxPool2dWithIndicesBackward (g x : T Float) (idx : T Int) : R := do
  let batched := x.shape.length == 4
  let (x, g, idx) ← if batched then pure (x, g, idx)
    else pure (← x.unsqueeze 0, ← g.unsqueeze 0, ← idx.unsqueeze 0)
  let (b, c) := (x.shape.getD 0 0, x.shape.getD 1 0)
  let (h, w) := (x.shape.getD 2 0, x.shape.getD 3 0)
  let (oh, ow) := (g.shape.getD 2 0, g.shape.getD 3 0)
  let i := Int.ofNat
  let gFlat ← g.reshape [i (b * c), i (oh * ow)]
  let idxFlat ← idx.reshape [i (b * c), i (oh * ow)]
  let gi ← (zeros [b * c, h * w]).scatterAdd 1 idxFlat gFlat
  let gi ← gi.reshape [i b, i c, i h, i w]
  if batched then return gi else return gi.withShape (gi.shape.drop 1)

/-- `:5610 _reflection_pad_backward` (1-, 2- and 3-d). The gradient of an input
position is the gradient at its own (centre) position, then, in the order of
`itertools.product([-1, 0, 1], ...)`, the gradients at its reflections into
the left and right paddings, each loaded only where its index range holds. -/
def reflectionPadBackward (g x : T Float) (k : Nat) (pad : List Int) : R := do
  let r := x.shape.length
  if pad.length != 2 * k || r < k then throw s!"padding size is expected to be {2 * k}"
  let sp := x.shape.drop (r - k)
  let dhw : List Int := sp.map fun (h : Nat) => Int.ofNat h - 1
  let pl : List Int := (List.range k).map fun a => pad.getD (2 * (k - 1 - a)) 0
  let pr : List Int := (List.range k).map fun a => pad.getD (2 * (k - 1 - a) + 1) 0
  let gs := g.shape.drop (r - k)
  let load := fun (b : List Nat) (out : List Int) =>
    if (List.range k).all fun a => 0 ≤ out.getD a 0 ∧ out.getD a 0 < (gs.getD a 0 : Int) then
      g.get (b ++ out.map Int.toNat) else 0.0
  -- the areas in itertools order, without the centre
  let areas : List (List Int) :=
    ((List.range k).foldr (fun _ acc => [-1, 0, 1].flatMap fun v => acc.map (v :: ·)) [[]]).filter
      (· != List.replicate k 0)
  -- an area whose upper bound is below its lower bound on some axis is skipped
  let range := fun (a : Nat) (v : Int) => match v with
    | -1 => ((1 : Int), pl.getD a 0)
    | 1 => (dhw.getD a 0 - pr.getD a 0, dhw.getD a 0 - 1)
    | _ => ((0 : Int), dhw.getD a 0 + pl.getD a 0 + pr.getD a 0)
  let live := areas.filter fun ar => (List.range k).all fun a => let (lo, hi) := range a (ar.getD a 0); lo ≤ hi
  return T.tabulate x.shape fun i =>
    let b := i.take (r - k)
    let xyz : List Int := (i.drop (r - k)).map Int.ofNat
    let center := (List.range k).map fun a => xyz.getD a 0 + pl.getD a 0
    let inC := (List.range k).all fun a => 0 ≤ center.getD a 0 ∧ center.getD a 0 ≤ dhw.getD a 0 + pl.getD a 0 + pr.getD a 0
    let g0 := if inC then load b center else 0.0
    live.foldl (fun acc ar =>
      let outs := (List.range k).map fun a => match ar.getD a 0 with
        | -1 => pl.getD a 0 - xyz.getD a 0
        | 1 => 2 * dhw.getD a 0 + pl.getD a 0 - xyz.getD a 0
        | _ => center.getD a 0
      let cond := (List.range k).all fun a => match ar.getD a 0 with
        | 0 => 0 ≤ center.getD a 0 ∧ center.getD a 0 ≤ dhw.getD a 0 + pl.getD a 0 + pr.getD a 0
        | v => let (lo, hi) := range a v; lo ≤ xyz.getD a 0 ∧ xyz.getD a 0 ≤ hi
      acc + (if cond then load b outs else 0.0)) g0

/-- `:1145 unfold_backward`, by its vectorized `index_put` path (which every
gradient of `unfold`'s own shape takes): accumulate `grad`, with its window
axis moved next to `dim` and flattened into it, at the input positions the
windows cover. -/
def unfoldBackward (g : T Float) (inputSize : List Nat) (dim : Int) (size step : Nat) : R := do
  if step == 0 then throw s!"step is {step} but must be > 0"
  if inputSize.isEmpty then return ← g.squeezeDim 0  -- `torch.squeeze_copy(grad, 0)`
  let r := inputSize.length
  let d ← wrapDim dim r
  let n := inputSize.getD d 0
  let folds := if size > n then 0 else (n - size) / step + 1
  let idx : T Int := ⟨[folds * size], ((List.range folds).flatMap fun f =>
    (List.range size).map fun j => Int.ofNat (f * step + j)).toArray⟩
  let src ← (← g.movedim [-1] [Int.ofNat d + 1]).flatten d (d + 1)
  (zeros inputSize).indexPut ((List.replicate d none) ++ [some idx]) src true

/-- `:1032 col2im`, im2col's adjoint: view the columns as `(B, C, kh, kw, oh, ow)`,
permute to `(B, C, kh, oh, kw, ow)`, `index_put` them with accumulation into
the padded output at rows `ki·dil + oi·stride` and columns likewise, then crop
the padding. -/
def col2im (x0 : T Float) (outSize ks dl pd st : List Int) : R := do
  if [outSize, ks, dl, pd, st].any (·.length != 2) then throw "only 2D output_size supported"
  if ks.any (· ≤ 0) then throw s!"kernel_size should be greater than zero, but got {ks}"
  if dl.any (· ≤ 0) then throw s!"dilation should be greater than zero, but got {dl}"
  if pd.any (· < 0) then throw s!"padding should be greater than zero, but got {pd}"
  if st.any (· ≤ 0) then throw s!"stride should be greater than zero, but got {st}"
  if outSize.any (· ≤ 0) then throw s!"output_size should be greater than zero, but got {outSize}"
  let nd := x0.shape.length
  if !((nd == 2 || nd == 3) && (x0.shape.drop (nd - 2)).all (· != 0)) then
    throw s!"Expected 2D or 3D (batch mode) tensor for input with possible 0 batch size and non-zero dimensions, but got: {x0.shape}"
  let pk := (ks.getD 0 1 * ks.getD 1 1).toNat
  let rows := x0.shape.getD (nd - 2) 0
  if rows % pk != 0 then
    throw s!"Expected size of input's first non-batch dimension to be divisible by the product of kernel_size, but got input.shape[-2] = {rows} and kernel_size={ks}"
  let col := (List.range 2).map fun a =>
    1 + NN.fdiv (outSize.getD a 0 + 2 * pd.getD a 0 - dl.getD a 1 * (ks.getD a 1 - 1) - 1) (st.getD a 1)
  let L := col.getD 0 0 * col.getD 1 0
  if (x0.shape.getLast?.getD 0 : Int) != L then
    throw s!"Given output_size={outSize}, kernel_size={ks}, dilation={dl}, padding={pd}, stride={st}, expected input.size(-1) to be {L} but got {x0.shape.getLast?.getD 0}."
  if L ≤ 0 then throw s!"expected input.size(-1) to be {L} but got {x0.shape.getLast?.getD 0}."
  let x ← if nd == 3 then pure x0 else x0.unsqueeze 0
  let bsz := x.shape.getD 0 0
  let cc := x.shape.getD 1 0 / pk
  let x ← x.reshape [bsz, cc, ks.getD 0 1, ks.getD 1 1, col.getD 0 0, col.getD 1 0]
  let x ← x.permute [0, 1, 2, 4, 3, 5]
  -- `_im2col_col2im_indices_along_dim`: start `c·stride` plus kernel offset `k·dil`
  let indices := fun (a : Nat) (lead : List Nat) =>
    let (kk, cn) := ((ks.getD a 1).toNat, (col.getD a 0).toNat)
    (⟨[kk, cn] ++ lead, ((List.range kk).flatMap fun k => (List.range cn).map fun c =>
      Int.ofNat c * st.getD a 1 + Int.ofNat k * dl.getD a 1).toArray⟩ : T Int)
  let ir := indices 0 [1, 1]
  let ic := indices 1 []
  let padded := [outSize.getD 0 0 + 2 * pd.getD 0 0, outSize.getD 1 0 + 2 * pd.getD 1 0].map Int.toNat
  let out ← (zeros ([bsz, cc] ++ padded)).indexPut [none, none, some ir, some ic] x true
  let out ← out.constantPadNd [-pd.getD 1 0, -pd.getD 1 0, -pd.getD 0 0, -pd.getD 0 0] 0.0
  return if nd == 3 then out else out.withShape (out.shape.drop 1)

end Backward

end Decomp

end AtenModel
