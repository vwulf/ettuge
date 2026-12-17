import AtenModel.Linalg

/-!
# PyTorch's decompositions, over the model (tier M5)

PyTorch lowers its 2,000-odd operators to about 180 Core ATen operators with a
table of decompositions, written in Python in `torch/_decomp/decompositions.py`,
`torch/_refs/__init__.py` and `torch/_refs/nn/functional/__init__.py`. Compilers
(`torch.compile`, `torch.export`, ExecuTorch) run the decomposed graph, not the
eager kernel, so a decomposition that computes something else changes what a
compiled model computes.

This file writes about fifty of those decompositions again, statement by
statement, over the model's own Core ATen operations (`Core` below: pointwise
maps, broadcasting `zipWith`, `where`, sums, `amax`, views, `index_select`).
Each one cites the Python function it follows, at PyTorch v2.15. The check then
runs every decomposition two ways:

* against libtorch's eager kernel, to see whether the decomposition computes
  what eager computes (and raises where eager raises);
* against the model's own operation from tiers M1 to M4, to see whether the
  model already *is* the decomposition, bit for bit.

The theorems at the end prove some of these equalities outright, for every
input, rather than sampling them.

The Python is followed as written, including the order of floating-point
operations: `a * 0.5 * (1 + erf(a * k))` is `((a·0.5)·(1 + erf(a·k)))` here
too, because that order is what a compiled graph rounds.
-/

namespace AtenModel

namespace Decomp

abbrev R := Except String (T Float)

/-! ## The Core ATen operations the decompositions are written in -/

namespace Core

/-- A 0-dimensional tensor: what `new_full((), v)` and a Python number in a
tensor expression become. -/
def sc (v : Float) : T Float := ⟨[], #[v]⟩

def add (a b : T Float) : R := a.zipWith (· + ·) b
def sub (a b : T Float) : R := a.zipWith (· - ·) b
def mul (a b : T Float) : R := a.zipWith (· * ·) b
def div (a b : T Float) : R := a.zipWith (· / ·) b
def addS (a : T Float) (s : Float) : T Float := a.map (· + s)
def subS (a : T Float) (s : Float) : T Float := a.map (· - s)
def mulS (a : T Float) (s : Float) : T Float := a.map (· * s)
def divS (a : T Float) (s : Float) : T Float := a.map (· / s)
/-- `s - a`, Python's `float - tensor` (`aten.rsub`). -/
def rsubS (s : Float) (a : T Float) : T Float := a.map (s - ·)

/-- `aten.where.self`: `c` nonzero picks `a`. All three broadcast. -/
def where_ (c a b : T Float) : R := T.zipWith3 (fun c x y => if Scalar.truthy c then x else y) c a b

def cmp (f : Float → Float → Bool) (a b : T Float) : R := a.zipWith (fun x y => Scalar.bool (f x y)) b
def cmpS (f : Float → Float → Bool) (a : T Float) (s : Float) : T Float := a.map fun x => Scalar.bool (f x s)

def abs (a : T Float) : T Float := a.map Float.abs
def neg (a : T Float) : T Float := a.map (- ·)
def exp (a : T Float) : T Float := a.map Float.exp
def expm1 (a : T Float) : T Float := a.map Scalar.expm1
def log (a : T Float) : T Float := a.map Float.log
def log1p (a : T Float) : T Float := a.map Scalar.log1p
def tanh (a : T Float) : T Float := a.map Float.tanh
def erf (a : T Float) : T Float := a.map Scalar.erf
def sigmoid (a : T Float) : T Float := a.map Scalar.sigmoid
def rsqrt (a : T Float) : T Float := a.map Scalar.rsqrt
def sign (a : T Float) : T Float := a.map Scalar.sign
def isnan (a : T Float) : T Float := a.map fun x => Scalar.bool x.isNaN
def isposinf (a : T Float) : T Float := a.map fun x => Scalar.bool (x == Scalar.inf)
def isneginf (a : T Float) : T Float := a.map fun x => Scalar.bool (x == -Scalar.inf)
def minimum (a b : T Float) : R := a.zipWith Scalar.minimum b
def maximum (a b : T Float) : R := a.zipWith Scalar.maximum b
def clamp (a : T Float) (lo hi : Float) : T Float := a.map (Scalar.clamp lo hi)
def clampMin (a : T Float) (lo : Float) : T Float := a.map (Scalar.clamp lo Scalar.inf)
def clampMax (a : T Float) (hi : Float) : T Float := a.map (Scalar.clamp (-Scalar.inf) hi)
/-- `aten.div.Tensor_mode` with `rounding_mode="floor"`. -/
def divFloor (a b : T Float) : R := a.zipWith Scalar.divFloor b

def sum (a : T Float) (dims : Option (List Int)) (keepdim : Bool) : R := a.sum dims keepdim
def amax (a : T Float) (dims : List Int) (keepdim : Bool) : R := a.amax dims keepdim
def amin (a : T Float) (dims : List Int) (keepdim : Bool) : R := a.amin dims keepdim
/-- `prims.var`, the variance primitive. -/
def var (a : T Float) (dims : Option (List Int)) (c : Float) (keepdim : Bool) : R := a.varC dims c keepdim

/-- `arange(n)` as an index tensor. -/
def arangeI (n : Nat) : T Int := ⟨[n], ((List.range n).map Int.ofNat).toArray⟩

/-- Contiguous strides of a shape (what `a.stride()` is for the model's tensors):
each axis steps over the entries of the axes after it. -/
def strides : List Nat → List Int
  | [] => []
  | _ :: ds => (numel ds : Int) :: strides ds

end Core

open Core

/-! ## Activations -/

/-- `_decomp/decompositions.py:298 silu`: `self * sigmoid(self)`. -/
def silu (x : T Float) : R := mul x (sigmoid x)

/-- `_decomp/decompositions.py:192 hardsigmoid`: `clamp(clamp(self + 3, min=0), max=6) / 6`. -/
def hardsigmoid (x : T Float) : T Float := divS (clampMax (clampMin (addS x 3.0) 0.0) 6.0) 6.0

/-- `_refs/nn/functional/__init__.py:298 hardsigmoid`, a second decomposition of the
same operator: `clamp(a / 6 + 0.5, 0, 1)`. -/
def hardsigmoidRef (x : T Float) : T Float := clamp (addS (divS x 6.0) 0.5) 0.0 1.0

/-- `_decomp/decompositions.py:223 hardswish`: `self * clamp(clamp(self + 3, min=0), max=6) / 6`. -/
def hardswish (x : T Float) : R := do
  return divS (← mul x (clampMax (clampMin (addS x 3.0) 0.0) 6.0)) 6.0

/-- `_refs/nn/functional/__init__.py:1113 gelu`. -/
def gelu (x : T Float) (approximate : String) : R := do
  let M_SQRT2 : Float := 1.41421356237309504880
  let M_SQRT1_2 : Float := 0.70710678118654752440
  let M_2_SQRTPI : Float := 1.12837916709551257390
  if approximate == "tanh" then
    let kBeta := M_SQRT2 * M_2_SQRTPI * 0.5
    let kKappa := 0.044715
    let aCube ← mul (← mul x x) x
    let inner := mulS (← add x (mulS aCube kKappa)) kBeta
    mul (mulS x 0.5) (addS (tanh inner) 1.0)
  else if approximate == "none" then
    mul (mulS x 0.5) (addS (erf (mulS x M_SQRT1_2)) 1.0)
  else throw "approximate argument must be either none or tanh."

/-- `_refs/nn/functional/__init__.py:243 elu`:
`where(a > 0, scale * a, (alpha * scale) * expm1(a * input_scale))`. -/
def elu (x : T Float) (alpha scale inputScale : Float) : R :=
  where_ (cmpS (· > ·) x 0.0) (mulS x scale) (mulS (expm1 (mulS x inputScale)) (alpha * scale))

/-- `_refs/nn/functional/__init__.py:177 celu`: `where(a > 0, a, alpha * expm1(a / alpha))`. -/
def celu (x : T Float) (alpha : Float) : R := do
  if alpha == 0.0 then throw "ZeroDivisionError: alpha cannot be 0 for CELU"
  where_ (cmpS (· > ·) x 0.0) x (mulS (expm1 (divS x alpha)) alpha)

/-- `_refs/nn/functional/__init__.py:444 selu`: `scale * where(a > 0, a, alpha * expm1(a))`. -/
def selu (x : T Float) : R := do
  let alpha : Float := 1.6732632423543772848170429916717
  let scale : Float := 1.0507009873554804934193349852946
  return mulS (← where_ (cmpS (· > ·) x 0.0) x (mulS (expm1 x) alpha)) scale

/-- `_refs/nn/functional/__init__.py:498 softplus`:
`where(a·beta > threshold, a, log1p(exp(a·beta)) / beta)`. -/
def softplus (x : T Float) (beta threshold : Float) : R :=
  let scaled := mulS x beta
  where_ (cmpS (· > ·) scaled threshold) x (divS (log1p (exp scaled)) beta)

/-- `_refs/nn/functional/__init__.py:427 mish`: `a * tanh(softplus(a))`, `softplus`
with no `beta` (so no scaling) and threshold 20. -/
def mish (x : T Float) : R := do
  mul x (tanh (← where_ (cmpS (· > ·) x 20.0) x (log1p (exp x))))

/-- `_refs/nn/functional/__init__.py:403 leaky_relu`: `where(gt(a, 0), a, mul(a, slope))`. -/
def leakyRelu (x : T Float) (slope : Float) : R := where_ (cmpS (· > ·) x 0.0) x (mulS x slope)

/-- `_refs/nn/functional/__init__.py:530 hardshrink`: `where(abs(a) <= lambd, 0, a)`. -/
def hardshrink (x : T Float) (l : Float) : R := where_ (cmpS (· ≤ ·) (abs x) l) (sc 0.0) x

/-- `_refs/nn/functional/__init__.py:541 softshrink`:
`where(abs(a) > lambd, a - sign(a) * lambd, a * 0)`. -/
def softshrink (x : T Float) (l : Float) : R := do
  where_ (cmpS (· > ·) (abs x) l) (← sub x (mulS (sign x) l)) (mulS x 0.0)

/-- `_refs/nn/functional/__init__.py:946 threshold`: `where(a <= threshold, value, a)`. -/
def threshold (x : T Float) (t v : Float) : R := where_ (cmpS (· ≤ ·) x t) (sc v) x

/-- `_refs/nn/functional/__init__.py:1220 relu6`: `hardtanh(a, 0, 6)`, which is `clamp(a, 0, 6)`. -/
def relu6 (x : T Float) : T Float := clamp x 0.0 6.0

/-- `_decomp/decompositions.py:3595 log_sigmoid_forward`:
`minimum(0, self) - log1p(exp(-abs(self)))`. -/
def logSigmoid (x : T Float) : R := do
  sub (← minimum (sc 0.0) x) (log1p (exp (neg (abs x))))

/-- `_refs/nn/functional/__init__.py:1239 glu`: halve `dim` with `tensor_split`,
then `b * sigmoid(c)`. -/
def glu (x : T Float) (dim : Int) : R := do
  if x.shape.isEmpty then throw "glu does not support scalars because halving size must be even"
  let d ← wrapDim dim x.shape.length
  let n := x.shape.getD d 0
  if n % 2 != 0 then throw s!"Halving dimension must be even, but dimension {d} is size {n}"
  let b ← x.narrow d 0 (n / 2)
  let c ← x.narrow d (n / 2) (n / 2)
  mul b (sigmoid c)

/-! ## Pointwise -/

/-- `_refs/__init__.py:1933 xlogy`:
`where(isnan(b), nan, where(eq(a, 0), 0, mul(a, log(b))))`. -/
def xlogy (a b : T Float) : R := do
  let rhs ← where_ (cmpS (· == ·) a 0.0) (sc 0.0) (← mul a (log b))
  where_ (isnan b) (sc Scalar.nan) rhs

/-- `_refs/__init__.py:5659 lerp`: pick the endpoint nearer the weight, so the
result is exact at `w = 0` and `w = 1`. -/
def lerp (start «end» w : T Float) : R := do
  let mask := cmpS (· ≥ ·) (abs w) 0.5
  let coeff ← where_ mask (subS w 1.0) w
  let base ← where_ mask «end» start
  add (← mul coeff (← sub «end» start)) base

/-- `_refs/__init__.py:2007 addcmul`: `self + value * tensor1 * tensor2`. -/
def addcmul (s t1 t2 : T Float) (value : Float) : R := do add s (← mul (mulS t1 value) t2)

/-- `_refs/__init__.py:1980 addcdiv`: `self + value * tensor1 / tensor2`. -/
def addcdiv (s t1 t2 : T Float) (value : Float) : R := do add s (← div (mulS t1 value) t2)

/-- `_refs/__init__.py:947 nan_to_num`: three `where`s; ±∞ default to the
largest finite doubles. -/
def nanToNum (a : T Float) (nan posinf neginf : Option Float) : R := do
  let nan := nan.getD 0.0
  let posinf := posinf.getD Scalar.maxFinite
  let neginf := neginf.getD (-Scalar.maxFinite)
  let r ← where_ (isnan a) (sc nan) a
  let r ← where_ (isneginf a) (sc neginf) r
  where_ (isposinf a) (sc posinf) r

/-- `_decomp/decompositions.py:5962 floor_divide`: `div(self, other, rounding_mode="floor")`. -/
def floorDivide (a b : T Float) : R := divFloor a b

/-! ## Softmax and reductions -/

/-- `_decomp/decompositions.py _softmax_unbacked_safe_amax`: the max along `dim`,
padding an empty axis with one `-inf`. -/
def safeAmax (x : T Float) (dim : Int) : R := do
  if x.shape.isEmpty then return ← amax x [dim] true
  let d ← wrapDim dim x.shape.length
  if x.shape.getD d 0 > 0 then return ← amax x [dim] true
  let pad := x.shape.set d 1
  amax (← T.cat [x, T.tabulate pad fun _ => -Scalar.inf] dim) [dim] true

/-- `_decomp/decompositions.py:1304 _softmax`: `exp(x - max) / sum(exp(x - max))`. -/
def softmax (x : T Float) (dim : Int) : R := do
  let un := exp (← sub x (← safeAmax x dim))
  div un (← sum un (some [dim]) true)

/-- `_decomp/decompositions.py:1347 _log_softmax`: `shifted - log(sum(exp(shifted)))`. -/
def logSoftmax (x : T Float) (dim : Int) : R := do
  let shifted ← sub x (← safeAmax x dim)
  sub shifted (log (← sum (exp shifted) (some [dim]) true))

/-- `_refs/__init__.py:928 logsumexp`. -/
def logsumexp (x : T Float) (dims : List Int) (keepdim : Bool) : R := do
  if numel x.shape == 0 then return log (← sum (exp x) (some dims) keepdim)
  let maxes ← amax x dims true
  let maxes := maxes.map fun m => if m.abs == Scalar.inf then 0.0 else m
  let maxesSqueezed ← if keepdim then pure maxes else maxes.squeezeDims dims
  let result ← sum (exp (← sub x maxes)) (some dims) keepdim
  add (log result) maxesSqueezed

/-- `_refs/__init__.py:2689 mean`: `prims.sum`, then divide by the number of
entries reduced (1 for a 0-dimensional tensor). -/
def mean (x : T Float) (dims : Option (List Int)) (keepdim : Bool) : R := do
  let dims := match dims with | some [] => none | d => d
  let s ← sum x dims keepdim
  let red ← match dims with
    | none => pure (List.range x.shape.length)
    | some ds => wrapDims ds x.shape.length
  let nelem := if x.shape.isEmpty then 1 else (red.map (x.shape.getD · 1)).foldl (· * ·) 1
  return divS s nelem.toFloat

/-- `_refs/__init__.py:2764 var_mean`: `(var(a, dim, correction), mean(a, dim))`. -/
def varMean (x : T Float) (dims : Option (List Int)) (c : Float) (keepdim : Bool) :
    Except String (T Float × T Float) := do
  return (← var x dims c keepdim, ← mean x dims keepdim)

/-- `_decomp/decompositions.py:5709 nansum`: `sum(where(isnan(self), 0, self))`. -/
def nansum (x : T Float) (dims : Option (List Int)) (keepdim : Bool) : R := do
  sum (← where_ (isnan x) (sc 0.0) x) dims keepdim

/-- `_decomp/decompositions.py:5699 aminmax`: `(amin, amax)`. -/
def aminmax (x : T Float) (dim : Option Int) (keepdim : Bool) : Except String (T Float × T Float) := do
  let ds := match dim with | some d => [d] | none => []
  return (← amin x ds keepdim, ← amax x ds keepdim)

/-- `_decomp/decompositions.py:724 dist`: `norm(input - other, p)`. -/
def dist (a b : T Float) (p : Float) : R := do (← sub a b).norm p [] false

/-- `_refs/__init__.py:6839 count_nonzero`: `(self != 0).sum(dim)`. -/
def countNonzero (x : T Float) (dim : Option Int) : R := sum (cmpS (· != ·) x 0.0) (dim.map ([·])) false

/-! ## Products -/

/-- `_refs/__init__.py:6372 trace`: `sum(diag(self, 0))`. -/
def trace (x : T Float) : R := do
  if x.shape.length != 2 then throw s!"expected a matrix, but got tensor with dim {x.shape.length}"
  sum (← x.diagonal 0 0 1) none false

/-- `_refs/__init__.py:6880 dot` (after `_dot_check`): `(self * other).sum()`. -/
def dot (a b : T Float) : R := do
  if a.shape.length != 1 || b.shape.length != 1 then
    throw s!"1D tensors expected, but got {a.shape.length}D and {b.shape.length}D tensors"
  if a.shape != b.shape then throw "inconsistent tensor size"
  sum (← mul a b) none false

/-- `_decomp/decompositions.py:5219 mv`: `(self * vec).sum(dim=1)`. -/
def mv (a v : T Float) : R := do
  if a.shape.length != 2 || v.shape.length != 1 then
    throw s!"matrix @ vector expected, got {a.shape.length}, {v.shape.length}"
  if a.shape.getD 1 0 != v.shape.getD 0 0 then throw "size mismatch"
  sum (← mul a v) (some [1]) false

/-- `_decomp/decompositions.py:1639 addmm`: `alpha * mm`, then `+ beta * self.expand_as(out)`. -/
def addmm (s a b : T Float) (beta alpha : Float) : R := do
  let out := mulS (← Linalg.mm a b) alpha
  if beta == 0.0 then return out
  add out (mulS (← s.expand (out.shape.map Int.ofNat)) beta)

/-- `_decomp/decompositions.py:1695 _addmv_impl`: as `addmm`, but an empty
result returns `beta * self` unexpanded. -/
def addmv (s a v : T Float) (beta alpha : Float) : R := do
  let out := mulS (← Linalg.mv a v) alpha
  if beta == 0.0 then return out
  if numel out.shape == 0 then return mulS s beta
  add out (mulS (← s.expand (out.shape.map Int.ofNat)) beta)

/-- `_decomp/decompositions.py:5946 baddbmm`: `self * beta + bmm * alpha`, skipping
the multiplications by 1 and dropping `self` when `beta = 0`. -/
def baddbmm (s a b : T Float) (beta alpha : Float) : R := do
  let mut result ← Linalg.bmm a b
  if alpha != 1.0 then result := mulS result alpha
  if beta == 0.0 then return result
  let s := if beta != 1.0 then mulS s beta else s
  add s result

/-- `_refs/__init__.py:2784 addr`: `beta * self + alpha * outer(vec1, vec2)`. -/
def addr (s v1 v2 : T Float) (beta alpha : Float) : R := do
  if v1.shape.length != 1 then throw s!"addr: Expected 1-D argument vec1, but got {v1.shape.length}-D"
  if v2.shape.length != 1 then throw s!"addr: Expected 1-D argument vec2, but got {v2.shape.length}-D"
  let s ← s.expand [Int.ofNat (v1.shape.getD 0 0), Int.ofNat (v2.shape.getD 0 0)]
  let o ← Linalg.outer v1 v2
  if beta == 0.0 then return mulS o alpha
  add (mulS s beta) (mulS o alpha)

/-! ## Losses -/

/-- `_decomp/decompositions.py:372 apply_loss_reduction`: 1 is mean, 2 is sum,
anything else none. -/
def applyLossReduction (loss : T Float) (reduction : Int) : R :=
  if reduction == 1 then mean loss none false
  else if reduction == 2 then sum loss none false
  else pure loss

/-- `_decomp/decompositions.py:399 mse_loss`: `(self - target) ** 2`. -/
def mseLoss (x y : T Float) (reduction : Int) : R := do
  let d ← sub x y
  applyLossReduction (← mul d d) reduction

/-- `_refs/nn/functional/__init__.py:607 l1_loss`: `abs(input - target)`. -/
def l1Loss (x y : T Float) (reduction : Int) : R := do applyLossReduction (abs (← sub x y)) reduction

/-- `_decomp/decompositions.py:428 smooth_l1_loss`:
`where(l < beta, 0.5 * l**2 / beta, l - 0.5 * beta)` with `l = |self - target|`. -/
def smoothL1Loss (x y : T Float) (reduction : Int) (beta : Float) : R := do
  let l := abs (← sub x y)
  let loss ← where_ (cmpS (· < ·) l beta) (divS (mulS (← mul l l) 0.5) beta) (subS l (0.5 * beta))
  applyLossReduction loss reduction

/-- `_refs/nn/functional/__init__.py:901 huber_loss`:
`where(z < delta, 0.5 * z * z, delta * (z - 0.5 * delta))`. -/
def huberLoss (x y : T Float) (reduction : Int) (delta : Float) : R := do
  let z := abs (← sub x y)
  let loss ← where_ (cmpS (· < ·) z delta) (← mul (mulS z 0.5) z) (mulS (subS z (0.5 * delta)) delta)
  applyLossReduction loss reduction

/-- `_decomp/decompositions.py:657 binary_cross_entropy`, logs clamped at -100. -/
def binaryCrossEntropy (x y : T Float) (w : Option (T Float)) (reduction : Int) : R := do
  let lhs ← mul (subS y 1.0) (← maximum (log1p (neg x)) (sc (-100.0)))
  let rhs ← mul y (← maximum (log x) (sc (-100.0)))
  let mut loss ← sub lhs rhs
  if let some w := w then loss ← mul loss w
  applyLossReduction loss reduction

/-- `_refs/nn/functional/__init__.py:677 margin_ranking_loss`:
`clamp_min(-target * (input1 - input2) + margin, 0)`. -/
def marginRankingLoss (x1 x2 y : T Float) (margin : Float) (reduction : Int) : R := do
  if x1.shape.length != x2.shape.length || x1.shape.length != y.shape.length then
    throw "margin_ranking_loss : All input tensors should have same dimension"
  let loss := clampMin (addS (← mul (neg y) (← sub x1 x2)) margin) 0.0
  applyLossReduction loss reduction

/-- `_refs/nn/functional/__init__.py:717 hinge_embedding_loss`. -/
def hingeEmbeddingLoss (x y : T Float) (margin : Float) (reduction : Int) : R := do
  let marginClamp := clampMin (rsubS margin x) 0.0
  let outMargin ← where_ (cmpS (· != ·) y 1.0) marginClamp (sc 0.0)
  let outSelf ← where_ (cmpS (· != ·) y (-1.0)) x (sc 0.0)
  applyLossReduction (← add outMargin outSelf) reduction

/-! ## Normalisation -/

/-- `_decomp/decompositions.py:1975 _fused_rms_norm`:
`x * rsqrt(mean(x**2, dims, keepdim) + eps)`, then `* weight`. The shape check is
`rms_norm`'s, which runs before the fused kernel. -/
def rmsNorm (x : T Float) (ns : List Int) (w : Option (T Float)) (eps : Option Float) : R := do
  let k := ns.length
  let r := x.shape.length
  if k == 0 then throw "Expected normalized_shape to be at least 1-dimensional"
  if r < k || x.shape.drop (r - k) != ns.map Int.toNat then
    throw s!"Given normalized_shape={ns}, expected input with shape [*, {ns}], but got input of size{x.shape}"
  let dims : List Int := (List.range k).map fun (i : Nat) => (r : Int) - (i : Int) - 1
  let eps := eps.getD 2.220446049250313e-16
  let rr := rsqrt (addS (← mean (← mul x x) (some dims) true) eps)
  let out ← mul x rr
  match w with
  | some w => mul out w
  | none => pure out

/-- `_refs/__init__.py:3387 _normalize`: biased `var_mean` over `dims`, then
`(a - mean) * rsqrt(var + eps)`. Returns the output, the mean and `rstd`. -/
def normalize (a : T Float) (dims : List Int) (eps : Float) : Except String (T Float × T Float × T Float) := do
  let (v, m) ← varMean a (some dims) 0.0 true
  let rstd := rsqrt (addS v eps)
  return (← mul (← sub a m) rstd, m, rstd)

/-- `_refs/__init__.py:3609 native_layer_norm`. -/
def layerNorm (x : T Float) (ns : List Int) (w b : Option (T Float)) (eps : Float) :
    Except String (T Float × T Float × T Float) := do
  let k := ns.length
  let r := x.shape.length
  let nsN := ns.map Int.toNat
  if k == 0 then throw "Expected normalized_shape to be at least 1-dimensional"
  for t in [w, b] do
    if let some t := t then
      if t.shape != nsN then throw "Expected weight to be of same shape as normalized_shape"
  if r < k || x.shape.drop (r - k) != nsN || ns.any (· < 0) then
    throw s!"Given normalized_shape={ns}, expected input with shape [*, {ns}], but got input of size{x.shape}"
  let (out, m, rstd) ← normalize x ((List.range k).map fun i => Int.ofNat (r - k + i)) eps
  let out ← match w, b with
    | none, none => pure out
    | none, some b => add out b
    | some w, none => mul out w
    | some w, some b => do add (← mul out w) b
  return (out, m, rstd)

/-- `_decomp/decompositions.py native_batch_norm_helper`, training branch:
statistics over every axis but 1, then weight and bias reshaped to `(C, 1, …)`. -/
def batchNorm (x : T Float) (w b : Option (T Float)) (eps : Float) :
    Except String (T Float × T Float × T Float) := do
  let r := x.shape.length
  if r < 2 then throw "batch_norm: input must have at least 2 dimensions"
  let dims : List Int := 0 :: (List.range (r - 2)).map fun i => Int.ofNat (i + 2)
  let (v, m) ← varMean x (some dims) 0.0 true
  let rstd := rsqrt (addS v eps)
  let mut out ← mul (← sub x m) rstd
  let toDim (t : T Float) : T Float := t.withShape (t.shape ++ List.replicate (r - 1 - t.shape.length) 1)
  if let some w := w then out ← mul out (toDim w)
  if let some b := b then out ← add out (toDim b)
  return (out, ← m.squeezeDims dims, ← rstd.squeezeDims dims)

/-! ## Shapes and indexing -/

/-- One axis of `_refs/__init__.py:4292 roll`:
`index_select(dim, fmod(start + arange(size), size))` with `start = (size - shift) % size`. -/
def rollOne (a : T Float) (s : Int) (d : Nat) : R := do
  let size : Int := a.shape.getD d 0
  let start := (size - s) % size  -- Python's `%`, which is never negative here
  a.indexSelect d ((arangeI size.toNat).map fun i => (start + i) % size)

/-- `_refs/__init__.py:4292 roll`: no axes means the flattened tensor; several
axes roll the first, then the rest. -/
def roll (a : T Float) (shifts dims : List Int) : R := do
  let ds ← wrapDims dims a.shape.length
  if numel a.shape == 0 then return a
  if a.shape.isEmpty && !dims.isEmpty then
    throw s!"Dimension specified as {dims.headD 0} but tensor has no dimensions"
  match shifts, ds with
  | [s], [d] => rollOne a s d
  | [], _ => throw "`shifts` required"
  | [s], [] => return (← rollOne (← a.reshape [-1]) s 0).withShape a.shape
  | _, _ =>
    if shifts.length != ds.length then
      throw s!"shifts and dimensions must align. shifts: {shifts.length}, dims: {ds.length}"
    (shifts.zip ds).foldlM (fun x (s, d) => rollOne x s d) a

/-- `_refs/__init__.py:6397 triu` and `6414 tril`: a mask from
`arange(w)[None, :] - arange(h)[:, None]`, then `where(mask, a, 0)`. -/
def triangle (lower : Bool) (a : T Float) (k : Int) : R := do
  let r := a.shape.length
  if r < 2 then throw s!"{if lower then "tril" else "triu"}: input tensor must have at least 2 dimensions"
  let h := a.shape.getD (r - 2) 0
  let w := a.shape.getD (r - 1) 0
  let mask : T Float := T.tabulate [h, w] fun i =>
    let diff : Int := (i.getD 1 0 : Int) - (i.getD 0 0 : Int)
    Scalar.bool (if lower then diff ≤ k else diff ≥ k)
  where_ mask a (sc 0.0)

/-- `_decomp/decompositions.py:6098 take`: `self.reshape(-1)[index]`. -/
def take (x : T Float) (idx : T Int) : R := do (← x.reshape [-1]).index [some idx]

/-- `_decomp/decompositions.py:1371 embedding`: `index_select` for 0- and 1-D
indices, advanced indexing otherwise. -/
def embedding (w : T Float) (idx : T Int) : R := do
  if w.shape.length != 2 then throw s!"'weight' must be 2-D, got {w.shape.length}-D"
  if idx.shape.length ≤ 1 then
    let out ← w.indexSelect 0 idx
    if idx.shape.isEmpty then out.squeezeDims [0] else pure out
  else w.index [some idx]

/-- `_refs/__init__.py:3353 narrow`: an `as_strided` view starting
`stride(dim) * start` further into the storage. -/
def narrow (a : T Float) (dim start length : Int) : R := do
  if a.shape.isEmpty then throw "narrow() cannot be applied to a 0-dim tensor."
  if length < 0 then throw "narrow(): length must be non-negative."
  let d ← wrapDim dim a.shape.length
  let n : Int := a.shape.getD d 0
  if !(-n ≤ start && start ≤ n) then
    throw s!"start out of range (expected to be in range of [{-n}, {n}], but got {start})"
  let start := if start < 0 then start + n else start
  if start > n - length then throw s!"start ({start}) + length ({length}) exceeds dimension size ({n})."
  let st := strides a.shape
  let newShape := (a.shape.map Int.ofNat).set d length
  a.asStrided newShape st (st.getD d 0 * start)

/-- `_refs/__init__.py:5036 t`: `transpose(a, 0, 0 if a.ndim < 2 else 1)`. -/
def t (a : T Float) : R := do
  if a.shape.length > 2 then throw s!"t() expects a tensor with <= 2 dimensions, but self is {a.shape.length}D"
  a.transpose 0 (if a.shape.length < 2 then 0 else 1)

/-! ## Proofs

Floating-point arithmetic is opaque to core Lean (`Float.add` is a C function),
so no theorem here can say that two orders of rounding agree; the check does
that by running them. What can be proved is the index arithmetic, which is
where a view decomposition can go wrong. -/

namespace Proofs

open Core

/-- The storage offset `as_strided` reads for index `i` with strides `st`,
written exactly as `T.asStrided` computes it. -/
def offsetOf (i : List Nat) (st : List Int) : Int :=
  ((i.zip st).map fun (j, s) => (j : Int) * s).foldl (· + ·) 0

theorem foldl_add_shift (l : List Int) (a : Int) : l.foldl (· + ·) a = a + l.foldl (· + ·) 0 := by
  induction l generalizing a with
  | nil => simp
  | cons x xs ih => simp only [List.foldl_cons]; rw [ih (a + x), ih (0 + x)]; omega

/-- A contiguous tensor's own strides put index `i` at its row-major offset:
`as_strided(shape, stride(), 0)` is the identity view. -/
theorem offsetOf_strides : ∀ (s i : List Nat), i.length = s.length →
    offsetOf i (strides s) = (ravel s i : Int)
  | [], [], _ => rfl
  | _ :: ds, j :: is, h => by
    have ih := offsetOf_strides ds is (by simpa using h)
    simp only [offsetOf, strides, List.zip_cons_cons, List.map_cons, List.foldl_cons] at ih ⊢
    rw [foldl_add_shift, ih]
    simp [ravel]
  | [], _ :: _, h => by simp at h
  | _ :: _, [], h => by simp at h

theorem strides_getD : ∀ (s : List Nat) (d : Nat), d < s.length →
    (strides s).getD d 0 = (numel (s.drop (d + 1)) : Int)
  | _ :: _, 0, _ => by simp [strides]
  | _ :: ds, d + 1, h => by
    simp only [strides, List.getD_cons_succ, List.drop_succ_cons]
    exact strides_getD ds d (by simpa using h)
  | [], _, h => by simp at h

/-- Moving index `i` by `st` along axis `d` moves its row-major offset by `st`
times that axis's stride. -/
theorem ravel_shift : ∀ (s i : List Nat) (d st : Nat), i.length = s.length → d < s.length →
    ravel s (setAt i d (st + i.getD d 0 * 1)) = ravel s i + st * numel (s.drop (d + 1))
  | _ :: ds, j :: is, 0, _, _, _ => by
    simp only [setAt, List.set_cons_zero, ravel, List.getD_cons_zero, List.drop_succ_cons,
      List.drop_zero, Nat.mul_one, Nat.add_mul]
    omega
  | _ :: ds, j :: is, d + 1, st, h, hd => by
    have ih := ravel_shift ds is d st (by simpa using h) (by simpa using hd)
    simp only [setAt] at ih
    simp only [setAt, List.set_cons_succ, ravel, List.getD_cons_succ, List.drop_succ_cons, ih]
    omega
  | [], _, _, _, h, hd => by simp at hd
  | _ :: _, [], _, _, h, _ => by simp at h

/-- `narrow` as PyTorch decomposes it (`as_strided` from offset `stride(d)·start`)
reads, for every output index, the storage entry the model's `narrow` reads
(`sliceCore`, which takes index `i` to `i` with `start` added along `d`). -/
theorem narrow_reads_same (s i : List Nat) (d st : Nat) (hl : i.length = s.length) (hd : d < s.length) :
    (strides s).getD d 0 * st + offsetOf i (strides s) = (ravel s (setAt i d (st + i.getD d 0 * 1)) : Int) := by
  rw [strides_getD s d hd, offsetOf_strides s i hl, ravel_shift s i d st hl hd]
  push_cast
  rw [Int.mul_comm]
  omega

/-- On a matrix, the decomposition of `t` is the model's `t`. -/
theorem t_eq {x : T Float} (h : x.shape.length = 2) : Decomp.t x = x.t := by
  simp [Decomp.t, T.t, h]

end Proofs

end Decomp

end AtenModel
