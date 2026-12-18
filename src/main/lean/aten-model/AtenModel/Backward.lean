import AtenModel.Decomp

/-!
# PyTorch's backward decompositions, over the model (tier M6)

Training runs the backward graph, and a compiler lowers it with the same table
of decompositions as the forward one: `tanh_backward`, `gelu_backward`,
`native_layer_norm_backward` and the rest are Python functions in
`torch/_decomp/decompositions.py`. This file writes 30 of them again, statement
by statement, over the model's Core ATen operations (`Decomp.Core`, plus the
three `*_scatter` operations the view backwards need), keeping the Python's
order of floating-point operations. Each cites the function and line it
follows, at PyTorch v2.15.

The check compares each with libtorch's eager backward: with the ATen backward
kernel itself where torchproof binds it, and otherwise with libtorch's autograd
(the forward op, then `sum(y · g)` and `backward()`, which hands the op's
backward exactly `g`).
-/

namespace AtenModel

namespace Decomp

namespace Backward

open Core

/-! ## Vocabulary -/

def zeros (s : List Nat) : T Float := T.tabulate s fun _ => 0.0
def land (a b : T Float) : R := a.zipWith (fun x y => Scalar.bool (Scalar.truthy x && Scalar.truthy y)) b
def lor (a b : T Float) : R := a.zipWith (fun x y => Scalar.bool (Scalar.truthy x || Scalar.truthy y)) b
def rsS (s : Float) (a : T Float) : T Float := rsubS s a
def sMul (s : Float) (a : T Float) : T Float := a.map (s * ·)

/-- `slice`'s argument rules: the axis, the clamped start, the length and the step. -/
def sliceBounds (sizes : List Nat) (dim : Int) (start stop : Option Int) (step : Int) :
    Except String (Nat × Nat × Nat × Nat) := do
  if sizes.isEmpty then throw "slice() cannot be applied to a 0-dim tensor."
  let d ← wrapDim dim sizes.length
  if step ≤ 0 then throw "slice step must be positive"
  let n : Int := sizes.getD d 0
  let s := start.getD 0
  let e := stop.getD n
  let s := if s < 0 then s + n else s
  let e := if e < 0 then e + n else e
  let s := if s < 0 then 0 else if s > n then n else s
  let e := if e < s then s else if e > n then n else e
  return (d, s.toNat, ((e - s + step - 1) / step).toNat, step.toNat)

/-- `aten.slice_scatter`: `self` with the slice replaced by `src`. -/
def sliceScatter (self src : T Float) (dim : Int) (start stop : Option Int) (step : Int) : R := do
  let (d, s, len, st) ← sliceBounds self.shape dim start stop step
  if src.shape != self.shape.set d len then
    throw s!"expected src to have a size equal to the slice of self. src size = {src.shape}, slice size = {self.shape.set d len}"
  return T.tabulate self.shape fun i =>
    let j := i.getD d 0
    if j ≥ s && (j - s) % st == 0 && (j - s) / st < len then src.get (i.set d ((j - s) / st)) else self.get i

/-- `aten.select_scatter`. -/
def selectScatter (self src : T Float) (dim index : Int) : R := do
  if self.shape.isEmpty then throw "select() cannot be applied to a 0-dim tensor."
  let d ← wrapDim dim self.shape.length
  let n : Int := self.shape.getD d 0
  if index < -n ∨ index ≥ n then throw s!"select(): index {index} out of range for tensor of size {self.shape} at dimension {d}"
  let k := (if index < 0 then index + n else index).toNat
  if src.shape != self.shape.eraseIdx d then
    throw s!"expected src to have a size equal to the slice of self. src size = {src.shape}, slice size = {self.shape.eraseIdx d}"
  return T.tabulate self.shape fun i => if i.getD d 0 == k then src.get (i.eraseIdx d) else self.get i

/-- `aten.diagonal_scatter`. -/
def diagonalScatter (self src : T Float) (offset dim1 dim2 : Int) : R := do
  let diag ← self.diagonal offset dim1 dim2
  if src.shape != diag.shape then
    throw s!"expected src to have a size equal to the slice of self. src size = {src.shape}, slice size = {diag.shape}"
  let r := self.shape.length
  let a ← wrapDim dim1 r
  let b ← wrapDim dim2 r
  let rest := (List.range r).filter fun k => k != a && k != b
  let len := diag.shape.getLast?.getD 0
  return T.tabulate self.shape fun i =>
    let ia : Int := i.getD a 0
    let ib : Int := i.getD b 0
    let j := if offset ≥ 0 then ia else ib
    if ib - ia == offset && j < len then src.get (rest.map (i.getD · 0) ++ [j.toNat]) else self.get i

/-! ## Activations -/

/-- `:128 tanh_backward`: `out_grad * (1 - y * y)`. -/
def tanhBackward (g y : T Float) : R := do mul g (rsS 1.0 (← mul y y))

/-- `:135 sigmoid_backward`: `out_grad * (y * (1 - y))`. -/
def sigmoidBackward (g y : T Float) : R := do mul g (← mul y (rsS 1.0 y))

/-- `:142 softplus_backward`: `where(x·β > threshold, g, g * z / (z + 1))`, `z = exp(x·β)`. -/
def softplusBackward (g x : T Float) (beta threshold : Float) : R := do
  let z := exp (mulS x beta)
  where_ (cmpS (· > ·) (mulS x beta) threshold) g (← div (← mul g z) (addS z 1.0))

/-- `:150 elu_backward`, from the input or (`is_result`) from the output. -/
def eluBackward (g : T Float) (alpha scale inputScale : Float) (isResult : Bool) (s : T Float) : R := do
  let negcoef := alpha * scale
  let poscoef := scale
  let negiptcoef := inputScale
  if isResult then
    where_ (cmpS (· ≤ ·) s 0.0) (← mul (mulS g negiptcoef) (addS s negcoef)) (mulS g poscoef)
  else
    where_ (cmpS (· ≤ ·) s 0.0) (← mul (mulS (mulS g negiptcoef) negcoef) (exp (mulS s negiptcoef))) (mulS g poscoef)

/-- `:199 hardsigmoid_backward`: `where((x > -3) & (x < 3), g * (1/6), 0)`. -/
def hardsigmoidBackward (g x : T Float) : R := do
  where_ (← land (cmpS (· > ·) x (-3.0)) (cmpS (· < ·) x 3.0)) (mulS g (1.0 / 6.0)) (sc 0.0)

/-- `:210 hardtanh_backward`: `where((x <= min) | (x >= max), 0, g)`. -/
def hardtanhBackward (g x : T Float) (lo hi : Float) : R := do
  where_ (← lor (cmpS (· ≤ ·) x lo) (cmpS (· ≥ ·) x hi)) (sc 0.0) g

/-- `:230 hardswish_backward`: `where(x <= -3, 0, where(x < 3, g * (x/3 + 0.5), g))`. -/
def hardswishBackward (g x : T Float) : R := do
  where_ (cmpS (· ≤ ·) x (-3.0)) (sc 0.0) (← where_ (cmpS (· < ·) x 3.0) (← mul g (addS (divS x 3.0) 0.5)) g)

/-- `:240 threshold_backward`: `where(x <= threshold, 0, g)`. -/
def thresholdBackward (g x : T Float) (t : Float) : R := where_ (cmpS (· ≤ ·) x t) (sc 0.0) g

/-- `:247 leaky_relu_backward`: `where(x > 0, g, g * slope)`. -/
def leakyReluBackward (g x : T Float) (slope : Float) : R := where_ (cmpS (· > ·) x 0.0) g (mulS g slope)

/-- `:256 gelu_backward`. -/
def geluBackward (g x : T Float) (approximate : String) : R := do
  let M_SQRT2 : Float := 1.41421356237309504880
  let M_SQRT1_2 : Float := 0.70710678118654752440
  let M_2_SQRTPI : Float := 1.12837916709551257390
  if approximate == "tanh" then
    let kBeta := M_SQRT2 * M_2_SQRTPI * 0.5
    let kKappa := 0.044715
    let xSq ← mul x x
    let xCube ← mul xSq x
    let inner := sMul kBeta (← add x (sMul kKappa xCube))
    let tanhInner := tanh inner
    let left := sMul 0.5 x
    let right := addS tanhInner 1.0
    let leftDerivative := sMul 0.5 right
    let tanhDerivative := rsS 1.0 (← mul tanhInner tanhInner)
    let innerDerivative := sMul kBeta (addS (sMul (3.0 * kKappa) xSq) 1.0)
    let rightDerivative ← mul (← mul left tanhDerivative) innerDerivative
    mul g (← add leftDerivative rightDerivative)
  else
    let kAlpha := M_SQRT1_2
    let kBeta := M_2_SQRTPI * M_SQRT1_2 * 0.5
    let cdf := sMul 0.5 (addS (erf (mulS x kAlpha)) 1.0)
    let pdf := sMul kBeta (exp (mulS (← mul x x) (-0.5)))
    mul g (← add cdf (← mul x pdf))

/-- `:288 mish_backward`. -/
def mishBackward (g x : T Float) : R := do
  let t := tanh (← where_ (cmpS (· > ·) x 20.0) x (log1p (exp x)))
  let s := sigmoid x
  let out ← mul (← mul x s) (rsS 1.0 (← mul t t))
  mul g (← add t out)

/-- `:305 silu_backward`: `g * σ * (1 + x * (1 - σ))`. -/
def siluBackward (g x : T Float) : R := do
  let s := sigmoid x
  mul (← mul g s) (addS (← mul x (rsS 1.0 s)) 1.0)

/-- `:350 log_sigmoid_backward`; `buffer` is `exp(-|x|)` from the forward, or empty. -/
def logSigmoidBackward (g x buffer : T Float) : R := do
  let inNeg := cmpS (· < ·) x 0.0
  let maxDeriv ← where_ inNeg (sc 1.0) (sc 0.0)
  let sgn ← where_ inNeg (sc 1.0) (sc (-1.0))
  let z := if numel buffer.shape > 0 then buffer else exp (neg (abs x))
  mul g (← sub maxDeriv (← mul sgn (← div z (addS z 1.0))))

/-- `:1249 logit_backward`. -/
def logitBackward (g x : T Float) (eps : Option Float) : R := do
  let q ← div g (← mul x (rsS 1.0 x))
  match eps with
  | some lo => where_ (← land (cmpS (· ≥ ·) x lo) (cmpS (· ≤ ·) x (1.0 - lo))) q (sc 0.0)
  | none => where_ (← land (cmpS (· ≥ ·) x 0.0) (cmpS (· ≤ ·) x 1.0)) q (sc Scalar.nan)

/-- `:542 glu_backward`. -/
def gluBackward (g x : T Float) (dim : Int) : R := do
  if x.shape.isEmpty then throw "glu does not support 0-dimensional tensors"
  let d ← wrapDim dim x.shape.length
  let nIn := x.shape.getD d 0
  if nIn % 2 != 0 then throw s!"Halving dimension must be even, but dimension {d} is size {nIn}"
  let h := nIn / 2
  let first ← x.narrow d 0 h
  let second ← x.narrow d h h
  let s := sigmoid second
  let gSecond ← mul (← mul (← mul (rsS 1.0 s) s) first) g
  let gFirst ← mul s g
  T.cat [gFirst, gSecond] d

/-! ## Losses -/

def lossNorm (x : T Float) (reduction : Int) (k : Float) : Float :=
  if reduction == 1 then k / (numel x.shape).toFloat else k

/-- `:409 mse_loss_backward`: `norm * (input - target) * grad_output`. -/
def mseLossBackward (g x t : T Float) (reduction : Int) : R := do
  mul (sMul (lossNorm x reduction 2.0) (← sub x t)) g

/-- `:442 smooth_l1_loss_backward`. -/
def smoothL1LossBackward (g x t : T Float) (reduction : Int) (beta : Float) : R := do
  let d ← sub x t
  let ng := sMul (lossNorm x reduction 1.0) g
  where_ (cmpS (· < ·) (abs d) beta) (divS (← mul ng d) beta) (← mul ng (sign d))

/-- `:473 huber_loss_backward`. -/
def huberLossBackward (g x t : T Float) (reduction : Int) (delta : Float) : R := do
  let norm := lossNorm x reduction 1.0
  let d ← sub x t
  where_ (cmpS (· < ·) d (-delta)) (mulS (sMul (-norm) g) delta)
    (← where_ (cmpS (· > ·) d delta) (mulS (sMul norm g) delta) (← mul (sMul norm d) g))

/-- `:679 binary_cross_entropy_backward`. -/
def bceBackward (g x t : T Float) (w : Option (T Float)) (reduction : Int) : R := do
  let mut r ← div (← mul g (← sub x t)) (clampMin (← mul x (rsS 1.0 x)) 1e-12)
  if let some w := w then r ← mul r w
  if reduction == 1 then r := divS r (numel x.shape).toFloat
  return r

/-! ## Views -/

/-- `:743 slice_backward`: zeros, then `slice_scatter`. -/
def sliceBackward (g : T Float) (sizes : List Nat) (dim start stop step : Int) : R :=
  sliceScatter (zeros sizes) g dim (some start) (some stop) step

/-- `:876 select_backward`. -/
def selectBackward (g : T Float) (sizes : List Nat) (dim index : Int) : R :=
  selectScatter (zeros sizes) g dim index

/-- `:883 diagonal_backward`. -/
def diagonalBackward (g : T Float) (sizes : List Nat) (offset dim1 dim2 : Int) : R :=
  diagonalScatter (zeros sizes) g offset dim1 dim2

/-- `:1393 embedding_dense_backward` (no `scale_grad_by_freq`): accumulate each
row of `grad_output` into the weight row its index names, skipping invalid and
padding indices. -/
def embeddingDenseBackward (g : T Float) (idx : T Int) (numWeights : Nat) (paddingIdx : Int) : R := do
  let k := idx.shape.length
  if g.shape.take k != idx.shape then throw "grad_output and indices disagree"
  let tail := g.shape.drop k
  let m := numel tail
  let mut data := (zeros (numWeights :: tail)).data
  for p in [0:numel idx.shape] do
    let i := idx.data[p]!
    if 0 ≤ i && i < numWeights && i != paddingIdx then
      for q in [0:m] do
        let at_ := i.toNat * m + q
        data := data.set! at_ (data[at_]! + g.data[p * m + q]!)
  return ⟨numWeights :: tail, data⟩

/-! ## Softmax and normalisation -/

/-- `:901 _softmax_backward_data`: `g·y - y · sum(g·y, dim)`. -/
def softmaxBackward (g y : T Float) (dim : Int) : R := do
  let ng ← mul g y
  sub ng (← mul y (← sum ng (some [dim]) true))

/-- `:919 _log_softmax_backward_data`: `g - exp(y) · sum(g, dim)`. -/
def logSoftmaxBackward (g y : T Float) (dim : Int) : R := do
  sub g (← mul (exp y) (← sum g (some [dim]) true))

/-- `:1862 native_layer_norm_backward`, all three outputs. `mean` and `rstd` are
the forward's (shape: leading axes, then 1s). -/
def layerNormBackward (g x : T Float) (ns : List Nat) (mean rstd : T Float) (w b : Option (T Float)) :
    Except String (T Float × Option (T Float) × Option (T Float)) := do
  let r := x.shape.length
  let axis := r - ns.length
  let inner : List Int := (List.range r).filter (· ≥ axis) |>.map Int.ofNat
  let outer : List Int := (List.range r).filter (· < axis) |>.map Int.ofNat
  let N := numel (x.shape.drop axis)
  let M := numel (x.shape.take axis)
  if M == 0 || N == 0 then
    return (zeros x.shape, w.map fun _ => zeros (x.shape.drop axis), b.map fun _ => zeros (x.shape.drop axis))
  let xHat ← mul (← sub x mean) rstd
  let gxh ← match w with | some w => mul g w | none => pure g
  let a := mulS gxh N.toFloat
  let bb ← sum gxh (some inner) true
  let c2 ← sum (← mul gxh xHat) (some inner) true
  let c3 ← mul xHat c2
  let innerT ← sub (← sub a bb) c3
  let dInput ← mul (divS rstd N.toFloat) innerT
  let dWeight ← match w with
    | none => pure none
    | some _ => do
      let p ← mul g xHat
      some <$> (if outer.isEmpty then pure p else sum p (some outer) false)
  let dBias ← match b with
    | none => pure none
    | some _ => some <$> (if outer.isEmpty then pure g else sum g (some outer) false)
  return (dInput, dWeight, dBias)

/-- `:2628 native_batch_norm_backward`, training branch: `saveMean`, `saveInvstd`
are the forward's per-channel statistics. -/
def batchNormBackward (g x : T Float) (w : Option (T Float)) (saveMean saveInvstd : T Float) :
    Except String (T Float × T Float × T Float) := do
  let r := x.shape.length
  if r < 2 then throw s!"rank of the input must be at least 2, got {r}"
  let c := x.shape.getD 1 0
  let numFeatures := (numel x.shape).toFloat / c.toFloat
  let red : List Int := (List.range r).filter (· != 1) |>.map Int.ofNat
  let bc (t : T Float) : T Float := t.withShape (1 :: c :: List.replicate (r - 2) 1)
  let mean := bc saveMean
  let norm := 1.0 / numFeatures
  let gSum ← sum g (some red) false
  let xc ← sub x mean
  let dotP ← sum (← mul g xc) (some red) false
  let gradMean := bc (mulS gSum norm)
  let projScale := bc (← mul (mulS dotP norm) (← mul saveInvstd saveInvstd))
  let gradScale := match w with
    | none => mulS (bc saveInvstd) 1.0
    | some w => bc (match mul saveInvstd w with | .ok t => t | .error _ => saveInvstd)
  let proj ← mul xc projScale
  let gradInput ← mul (← sub (← sub g proj) gradMean) gradScale
  return (gradInput, ← mul dotP saveInvstd, gSum)

end Backward

end Decomp

end AtenModel
