import AtenModel
import TorchProof

/-!
# `aten-model-check`: the model against libtorch

Every case draws random inputs, runs the model and the libtorch operation (through
torchproof) on the same inputs, and compares:

* if the model raises an error, libtorch must raise one too, and the other way round;
* otherwise the shapes must be equal and every entry close: both NaN, equal, or
  within `atol + rtol·|torch|`.

Inputs mix ordinary values with the ones where libraries differ: ±0, ±∞, NaN,
halves (rounding), huge and subnormal numbers. Shapes include size-1 axes (for
broadcasting), 0-dimensional tensors and, rarely, empty axes. Arguments are
sometimes invalid on purpose, to check that both sides refuse them.

Tier M1 (elementwise, shape, factories), tier M2 (reductions, indexing, views),
tier M3 (softmax, norms, convolution, pooling, resampling, losses), tier M4
(linear algebra), tier M5 (PyTorch's decompositions, against eager libtorch
and against the model) and tier M6 (PyTorch's backward decompositions, against
libtorch's backward kernels) are all here. `aten-model-check [seeds]` runs each case for `seeds` seeds (default 40) and exits
non-zero on any disagreement.
-/

open AtenModel AtenModel.Scalar TorchProof

def rtol : Float := 1e-12
def atol : Float := 1e-14
def f64 : Int32 := 7
def cpu : Int32 := -1

/-! ## Random inputs -/

abbrev M := StateT StdGen IO

def nat (lo hi : Nat) : M Nat := modifyGet fun g => randNat g lo hi
def int (lo hi : Int) : M Int := do return lo + (← nat 0 (hi - lo).toNat)
def coin (p : Float) : M Bool := do return (← nat 0 9999).toFloat < p * 10000.0
def pick {α} [Inhabited α] (xs : List α) : M α := do return xs[← nat 0 (xs.length - 1)]!
def unit : M Float := do return (← nat 0 (2 ^ 53 - 1)).toFloat / (2 ^ 53 : Nat).toFloat

def specials : List Float :=
  [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 1.5, 2.5, -2.5, 3.0, inf, -inf, nan, 1e300, -1e300,
   4.9e-324, -2.2e-310, 1e-20, 710.0, -745.0]

/-- A value in `[lo, hi]`, or a special value one time in eight. -/
def value (lo hi : Float) : M Float := do
  if ← coin 0.125 then pick specials else return lo + (hi - lo) * (← unit)

def shape (maxRank := 4) : M (List Nat) := do
  let r ← nat 0 maxRank
  (List.range r).mapM fun _ => do if ← coin 0.03 then pure 0 else nat 1 4

def tensor (s : List Nat) (lo := -4.0) (hi := 4.0) : M (T Float) := do
  let mut d := #[]
  for _ in [0:numel s] do d := d.push (← value lo hi)
  return ⟨s, d⟩

/-- A shape that broadcasts to `o`: some leading axes dropped, some axes set to 1. -/
def subShape (o : List Nat) : M (List Nat) := do
  let k ← nat 0 o.length
  (o.drop (o.length - k)).mapM fun d => do if ← coin 0.3 then pure 1 else pure d

/-! ## Comparing -/

def toTorch (x : T Float) : IO Tensor :=
  Tensor.ofFloatArray ⟨x.data⟩ (x.shape.toArray.map (·.toUInt64))

def ofTorch (t : Tensor) : IO (T Float) := do
  return ⟨(← t.shape).toList.map (·.toNat), (← t.toFloatArray).data⟩

def toInts (xs : List Nat) : List Int := xs.map Int.ofNat

def ints (xs : List Int) : Array Int64 := xs.toArray.map Int.toInt64

inductive Outcome where
  | agree (maxErr : Float)
  | bothRaise
  | fail (msg : String)
  /-- A disagreement on inputs where it is documented and expected (tier M5's
  findings about PyTorch's decompositions). -/
  | known (what : String)

/-- `w` in scientific notation, two significant digits. -/
def sci (w : Float) : String :=
  if w == 0.0 then "0" else if w.isInf then "inf"
  else
    let e := w.log10.floor
    let m := ((w / (10.0 : Float) ^ e) * 10.0).round / 10.0
    let (m, e) := if m ≥ 10.0 then (m / 10.0, e + 1.0) else (m, e)
    let ms := toString m
    let ms := (ms.take (ms.length - 5))  -- "1.200000" → "1.2"
    s!"{ms}e{e.toInt64}"

def close (a b : Float) (extra : Float := 0.0) : Bool :=
  (a.isNaN && b.isNaN) || a == b || (a - b).abs ≤ atol + extra + rtol * b.abs

def err (a b : Float) : Float :=
  if (a.isNaN && b.isNaN) || a == b then 0.0 else (a - b).abs / (b.abs + 1e-300)

def compareT (m t : T Float) (at_ : List Nat → String := fun _ => "") (extra : Float := 0.0) :
    Except String Float := do
  if m.shape != t.shape then throw s!"shape: model {m.shape}, torch {t.shape}"
  if m.data.size != t.data.size then throw s!"size: model {m.data.size}, torch {t.data.size}"
  let mut worst := 0.0
  for k in [0:m.data.size] do
    let a := m.data[k]!
    let b := t.data[k]!
    if !close a b extra then
      let i := unravel m.shape k
      throw s!"entry {i}{at_ i}: model {a} ({a.toBits}), torch {b} ({b.toBits})"
    let e := err a b
    if e > worst then worst := e
  return worst

/-- libtorch's messages carry a C++ backtrace after the first line. -/
def firstLine (e : IO.Error) : String := ((toString e).splitOn "\n").headD ""

def compareList (model : Except String (List (T Float))) (torch : IO (Array Tensor)) (inputs : String)
    (at_ : List Nat → String := fun _ => "") (extra : Float := 0.0) : IO Outcome := do
  let tr ← torch.toBaseIO
  match model, tr with
  | .error _, .error _ => return .bothRaise
  | .error e, .ok _ => return .fail s!"model raises \"{e}\", torch returns; {inputs}"
  | .ok _, .error e => return .fail s!"torch raises \"{firstLine e}\", model returns; {inputs}"
  | .ok ms, .ok ts =>
    if ms.length != ts.size then return .fail s!"model gives {ms.length} tensors, torch {ts.size}; {inputs}"
    let mut worst := 0.0
    for (m, t) in ms.zip ts.toList do
      match compareT m (← ofTorch t) at_ extra with
      | .error e => return .fail s!"{e}; {inputs}"
      | .ok w => if w > worst then worst := w
    return .agree worst

def compare (model : Except String (T Float)) (torch : IO Tensor) (inputs : String)
    (at_ : List Nat → String := fun _ => "") (extra : Float := 0.0) : IO Outcome :=
  compareList (model.map ([·])) (do return #[← torch]) inputs at_ extra

/-- The inputs' entries that output index `i` reads. -/
def inputsAt (xs : List (T Float)) (i : List Nat) : String :=
  s!" (inputs {xs.map fun x => let v := x.bget i; s!"{v} ({v.toBits})"})"

def showT (x : T Float) : String :=
  if x.data.size ≤ 8 then s!"{x.shape} {x.data.toList}" else s!"{x.shape}"

/-! ## Cases -/

structure Case where
  name : String
  group : String
  run : M Outcome

/-- Replace the inputs a case leaves out (see `noNaN`, `noSubnormal`) by 1. -/
def avoiding (avoid : Float → Bool) (x : T Float) : T Float := { x with data := x.data.map fun v => if avoid v then 1.0 else v }

def unary (name : String) (f : Float → Float) (op : Tensor → IO Tensor)
    (lo := -4.0) (hi := 4.0) (avoid : Float → Bool := fun _ => false) : Case :=
  ⟨name, "elementwise", do
    let x := avoiding avoid (← tensor (← shape) lo hi)
    compare (pure (x.map f)) (do op (← toTorch x)) s!"x = {showT x}" (inputsAt [x])⟩

/-- Two broadcastable inputs, or (one time in ten) two unrelated shapes. -/
def operands (lo hi : Float) : M (T Float × T Float) := do
  let o ← shape
  let (s1, s2) ← if ← coin 0.1 then pure (← shape, ← shape) else pure (← subShape o, ← subShape o)
  return (← tensor s1 lo hi, ← tensor s2 lo hi)

def binary (name : String) (f : Float → Float → Float) (op : Tensor → Tensor → IO Tensor)
    (lo := -4.0) (hi := 4.0) (avoidY : Float → Bool := fun _ => false) : Case :=
  ⟨name, "elementwise", do
    let (x, y) ← operands lo hi
    let y := avoiding avoidY y
    compare (x.zipWith f y) (do op (← toTorch x) (← toTorch y)) s!"x = {showT x}, y = {showT y}" (inputsAt [x, y])⟩

def ternary (name : String) (f : Float → Float → Float → Float)
    (op : Tensor → Tensor → Tensor → IO Tensor) (lo := -4.0) (hi := 4.0) : Case :=
  ⟨name, "elementwise", do
    let o ← shape
    let x ← tensor (← subShape o) lo hi
    let y ← tensor (← subShape o) lo hi
    let z ← tensor (← subShape o) lo hi
    compare (T.zipWith3 f x y z) (do op (← toTorch x) (← toTorch y) (← toTorch z))
      s!"x = {showT x}, y = {showT y}, z = {showT z}" (inputsAt [x, y, z])⟩

/-- Lean can't see the sign of a NaN: `Float.toBits` canonicalises NaNs, so a
model of `signbit` or `copysign` at NaN can't be stated. Those cases skip NaN. -/
def noNaN (v : Float) : Bool := v.isNaN

/-- libtorch's vectorised `fmod` (SLEEF) returns NaN for a nonzero divisor below
2⁻¹⁰²², while its scalar loop (C's `fmod`) returns the exact remainder, so the
answer depends on where the entry falls in the tensor. The model is C's `fmod`;
the checks skip subnormal divisors. -/
def noSubnormal (v : Float) : Bool := v != 0.0 && v.abs < Float.ofBits 0x0010000000000000

/-- An operation with a scalar parameter drawn from `ps`. -/
def withScalar (name : String) (ps : List Float) (f : Float → Float → Float)
    (op : Tensor → Float → IO Tensor) (lo := -4.0) (hi := 4.0) : Case :=
  ⟨name, "elementwise", do
    let p ← pick ps
    let x ← tensor (← shape) lo hi
    compare (pure (x.map (f · p))) (do op (← toTorch x) p) s!"x = {showT x}, p = {p}" (inputsAt [x])⟩

def shapeCase (name : String) (body : T Float → M (Except String (T Float) × (Tensor → IO Tensor) × String))
    (maxRank := 4) (group := "shape") : Case :=
  ⟨name, group, do
    let x ← tensor (← shape maxRank)
    let (m, op, args) ← body x
    compare m (do op (← toTorch x)) s!"x : {x.shape}, {args}"⟩

def splitCase (name : String) (body : T Float → M (Except String (List (T Float)) × (Tensor → IO (Array Tensor)) × String)) : Case :=
  ⟨name, "shape", do
    let x ← tensor (← shape)
    let (m, op, args) ← body x
    compareList m (do op (← toTorch x)) s!"x : {x.shape}, {args}"⟩

def factory (name : String) (body : M (Except String (T Float) × IO Tensor × String)) : Case :=
  ⟨name, "factory", do
    let (m, op, args) ← body
    compare m op args⟩

/-- A dimension argument for rank `r`, out of range one time in twenty. -/
def dim (r : Nat) : M Int := do
  let r' : Int := max r 1
  if ← coin 0.05 then pick [r', -r' - 1] else int (-r') (r' - 1)

def perm (r : Nat) : M (List Nat) := do
  let mut xs := (List.range r).toArray
  for k in [0:r] do
    let j ← nat k (r - 1)
    xs := xs.swapIfInBounds k j
  return xs.toList

/-- Factor `n` into a shape of rank 1 to 3. -/
def factorShape (n : Nat) : M (List Nat) := do
  let divisors (m : Nat) := (List.range (m + 1)).filter fun d => d > 0 && m % d == 0
  if n == 0 then return [0, ← nat 1 3]
  let a ← pick (divisors n)
  let b ← pick (divisors (n / a))
  pick [[n], [a, n / a], [a, b, n / a / b]]

def holes (s : List Nat) : M (List Int) := do
  let s := toInts s
  if s.isEmpty then return s
  if ← coin 0.3 then let k ← nat 0 (s.length - 1); return s.set k (-1)
  if ← coin 0.05 then return s.set 0 (s.headD 0 + 1)  -- wrong size
  return s

def elementwise : List Case := [
  unary "abs" Float.abs Ops.abs,
  unary "neg" (- ·) Ops.neg,
  unary "sign" sign Ops.sign,
  unary "sgn" sign Ops.sgn,
  unary "signbit" (bool ∘ signbit) Ops.signbit (avoid := noNaN),
  unary "reciprocal" (1.0 / ·) Ops.reciprocal,
  unary "sqrt" Float.sqrt Ops.sqrt (lo := -1.0) (hi := 9.0),
  unary "rsqrt" rsqrt Ops.rsqrt (lo := -1.0) (hi := 9.0),
  unary "square" (fun x => x * x) Ops.square,
  unary "exp" Float.exp Ops.exp,
  unary "exp2" Float.exp2 Ops.exp2,
  unary "expm1" expm1 Ops.expm1,
  unary "log" Float.log Ops.log (lo := -1.0) (hi := 9.0),
  unary "log2" Float.log2 Ops.log2 (lo := -1.0) (hi := 9.0),
  unary "log10" Float.log10 Ops.log10 (lo := -1.0) (hi := 9.0),
  unary "log1p" log1p Ops.log1p (lo := -1.5) (hi := 3.0),
  unary "sin" Float.sin Ops.sin,
  unary "cos" Float.cos Ops.cos,
  unary "tan" Float.tan Ops.tan,
  unary "asin" Float.asin Ops.asin (lo := -1.2) (hi := 1.2),
  unary "acos" Float.acos Ops.acos (lo := -1.2) (hi := 1.2),
  unary "atan" Float.atan Ops.atan,
  unary "sinh" Float.sinh Ops.sinh,
  unary "cosh" Float.cosh Ops.cosh,
  unary "tanh" Float.tanh Ops.tanh,
  unary "asinh" Float.asinh Ops.asinh,
  unary "acosh" Float.acosh Ops.acosh (lo := 0.5) (hi := 6.0),
  unary "atanh" Float.atanh Ops.atanh (lo := -1.2) (hi := 1.2),
  unary "erf" erf Ops.erf,
  unary "erfc" erfc Ops.erfc (lo := -3.0) (hi := 12.0),
  unary "ceil" Float.ceil Ops.ceil,
  unary "floor" Float.floor Ops.floor,
  unary "round" roundEven Ops.round,
  unary "trunc" trunc Ops.trunc,
  unary "frac" frac Ops.frac,
  unary "sigmoid" sigmoid Ops.sigmoid,
  unary "relu" relu Ops.relu,
  unary "leaky_relu" (leakyRelu 0.01) Ops.leaky_relu,
  unary "hardtanh" (hardtanh (-1.0) 1.0) Ops.hardtanh,
  unary "elu" (elu 1.0) Ops.elu,
  unary "gelu" geluErf (Ops.gelu · "none"),
  unary "gelu_tanh" geluTanh (Ops.gelu · "tanh"),
  unary "silu" silu Ops.silu,
  unary "softplus" (softplus 1.0 20.0) Ops.softplus (lo := -30.0) (hi := 30.0),
  unary "mish" mish Ops.mish,
  unary "hardsigmoid" hardsigmoid Ops.hardsigmoid,
  unary "hardswish" hardswish Ops.hardswish,
  unary "logit" logit (Ops.logit · none) (lo := -0.2) (hi := 1.2),
  unary "sinc" sinc Ops.sinc,
  unary "deg2rad" deg2rad Ops.deg2rad (lo := -400.0) (hi := 400.0),
  unary "rad2deg" rad2deg Ops.rad2deg,
  unary "isnan" (bool ∘ Float.isNaN) Ops.isnan,
  unary "isinf" (bool ∘ Float.isInf) Ops.isinf,
  unary "isfinite" (bool ∘ Float.isFinite) Ops.isfinite,
  unary "nan_to_num" (nanToNum 0.0 maxFinite (-maxFinite)) (Ops.nan_to_num · none none none),
  unary "logical_not" (bool ∘ (! truthy ·)) Ops.logical_not,
  withScalar "pow.Tensor_Scalar" [2.0, 3.0, 0.5, -0.5, -1.0, -2.0, 1.7, 0.0, -3.0, 1.0] powScalar Ops.pow_tensor_scalar,
  ⟨"pow.Scalar", "elementwise", do
    let b ← pick [2.0, 0.5, -2.0, 0.0, 1.0, 10.0, -1.0]
    let x ← tensor (← shape)
    compare (pure (x.map (b ^ ·))) (do Ops.pow_scalar b (← toTorch x)) s!"base = {b}, x = {showT x}"⟩,
  ⟨"clamp", "elementwise", do
    let lo ← value (-3.0) 3.0
    let hi ← value (-3.0) 3.0
    let x ← tensor (← shape)
    compare (pure (x.map (clamp lo hi))) (do Ops.clamp (← toTorch x) lo hi) s!"x = {showT x}, [{lo}, {hi}]"⟩,
  withScalar "clamp_min" [-1.0, 0.0, 2.5] (fun x p => clamp p inf x) Ops.clamp_min,
  withScalar "clamp_max" [-1.0, 0.0, 2.5] (fun x p => clamp (-inf) p x) Ops.clamp_max,
  withScalar "remainder.Scalar" [2.0, -2.0, 0.3, -1.5, 0.0, inf] remainder Ops.remainder,
  withScalar "fmod.Scalar" [2.0, -2.0, 0.3, -1.5, 0.0, inf] fmod Ops.fmod,
  withScalar "div.Scalar_mode(trunc)" [2.0, -2.0, 0.3, 0.0] divTrunc (Ops.div_scalar_mode · · "trunc"),
  withScalar "div.Scalar_mode(floor)" [2.0, -2.0, 0.3, 0.0] divFloor (Ops.div_scalar_mode · · "floor"),
  withScalar "eq.Scalar" [0.0, 1.0, 2.5] (fun x p => bool (x == p)) Ops.eq,
  binary "add" (· + ·) Ops.add,
  binary "sub" (· - ·) Ops.sub,
  binary "mul" (· * ·) Ops.mul,
  binary "div" (· / ·) Ops.div,
  binary "div.Tensor_mode(trunc)" divTrunc (Ops.div_tensor_mode · · "trunc"),
  binary "div.Tensor_mode(floor)" divFloor (Ops.div_tensor_mode · · "floor") (avoidY := noSubnormal),
  binary "remainder" remainder Ops.remainder_tensor (avoidY := noSubnormal),
  binary "fmod" fmod Ops.fmod_tensor (avoidY := noSubnormal),
  binary "pow.Tensor_Tensor" (· ^ ·) Ops.pow,
  binary "float_power" (· ^ ·) Ops.float_power,
  binary "atan2" Float.atan2 Ops.atan2,
  binary "maximum" maximum Ops.maximum,
  binary "minimum" minimum Ops.minimum,
  binary "fmax" fmax Ops.fmax,
  binary "fmin" fmin Ops.fmin,
  binary "eq" (fun x y => bool (x == y)) Ops.eq_tensor,
  binary "ne" (fun x y => bool (x != y)) Ops.ne_tensor,
  binary "lt" (fun x y => bool (x < y)) Ops.lt_tensor,
  binary "le" (fun x y => bool (x ≤ y)) Ops.le_tensor,
  binary "gt" (fun x y => bool (x > y)) Ops.gt_tensor,
  binary "ge" (fun x y => bool (x ≥ y)) Ops.ge_tensor,
  binary "logical_and" (fun x y => bool (truthy x && truthy y)) Ops.logical_and,
  binary "logical_or" (fun x y => bool (truthy x || truthy y)) Ops.logical_or,
  binary "logical_xor" (fun x y => bool (truthy x != truthy y)) Ops.logical_xor,
  binary "copysign" copysign Ops.copysign (avoidY := noNaN),
  binary "hypot" hypot Ops.hypot,
  binary "xlogy" xlogy Ops.xlogy,
  binary "logaddexp" logaddexp Ops.logaddexp,
  binary "heaviside" heaviside Ops.heaviside,
  binary "nextafter" nextafter Ops.nextafter,
  ternary "where" (fun c x y => if truthy c then x else y)
    (fun c x y => do Ops.where_self (← Ops.ne c 0.0) x y),
  ternary "lerp" lerp Ops.lerp_tensor,
  ternary "addcmul" (fun a b c => a + b * c) Ops.addcmul,
  ternary "addcdiv" (fun a b c => a + b / c) Ops.addcdiv,
  ternary "clamp.Tensor" (fun x lo hi => clamp lo hi x) (fun x lo hi => Ops.clamp_tensor x (some lo) (some hi))
]

def shapeOps : List Case := [
  shapeCase "reshape" fun x => do
    let s ← holes (← factorShape (numel x.shape))
    return (x.reshape s, (Ops.reshape · (ints s)), s!"shape {s}"),
  shapeCase "view" fun x => do
    let s ← holes (← factorShape (numel x.shape))
    return (x.view s, (Ops.view · (ints s)), s!"shape {s}"),
  shapeCase "flatten" fun x => do
    let a ← dim x.shape.length
    let b ← dim x.shape.length
    return (x.flatten a b, (Ops.flatten · a.toInt64 b.toInt64), s!"{a}..{b}"),
  shapeCase "unflatten" fun x => do
    let d ← dim x.shape.length
    let n := match wrapDim d x.shape.length with | .ok k => x.shape.getD k 0 | .error _ => 1
    let s ← holes (← factorShape n)
    return (x.unflatten d s, (Ops.unflatten · d.toInt64 (ints s)), s!"dim {d}, sizes {s}"),
  shapeCase "squeeze" fun x => return (pure x.squeeze, Ops.squeeze, ""),
  shapeCase "squeeze.dim" fun x => do
    let d ← dim x.shape.length
    return (x.squeezeDim d, (Ops.squeeze_dim · d.toInt64), s!"dim {d}"),
  shapeCase "squeeze.dims" fun x => do
    let ds ← (List.range (← nat 0 2)).mapM fun _ => dim x.shape.length
    return (x.squeezeDims ds, (Ops.squeeze_dims · (ints ds)), s!"dims {ds}"),
  shapeCase "unsqueeze" fun x => do
    let d ← dim (x.shape.length + 1)
    return (x.unsqueeze d, (Ops.unsqueeze · d.toInt64), s!"dim {d}"),
  shapeCase "permute" fun x => do
    let p ← perm x.shape.length
    let p : List Int := toInts (if (← coin 0.1) && p.length ≥ 2 then p.set 0 (p.getD 1 0) else p)
    let p : List Int ← if ← coin 0.5 then pure (p.map fun d => d - (x.shape.length : Int)) else pure p
    return (x.permute p, (Ops.permute · (ints p)), s!"dims {p}"),
  shapeCase "transpose" fun x => do
    let a ← dim x.shape.length
    let b ← dim x.shape.length
    return (x.transpose a b, (Ops.transpose · a.toInt64 b.toInt64), s!"{a}, {b}"),
  shapeCase "t" (maxRank := 3) fun x => return (x.t, Ops.t, ""),
  shapeCase "movedim.int" fun x => do
    let a ← dim x.shape.length
    let b ← dim x.shape.length
    return (x.movedimInt a b, (Ops.movedim_int · a.toInt64 b.toInt64), s!"{a} → {b}"),
  shapeCase "movedim.intlist" fun x => do
    let r := x.shape.length
    let k ← nat 0 (min r 3)
    let src := toInts ((← perm r).take k)
    let dst := toInts ((← perm r).take k)
    return (x.movedim src dst, (Ops.movedim · (ints src) (ints dst)), s!"{src} → {dst}"),
  shapeCase "expand" fun x => do
    let lead ← (List.range (← nat 0 2)).mapM fun _ => nat 1 3
    let tail ← x.shape.mapM fun (d : Nat) => do
      if d == 1 then return Int.ofNat (← nat 1 3)
      else if ← coin 0.3 then return (-1 : Int)
      else if ← coin 0.05 then return Int.ofNat d + 1
      else return Int.ofNat d
    let s : List Int := toInts lead ++ tail
    return (x.expand s, (Ops.expand · (ints s) false), s!"sizes {s}"),
  shapeCase "broadcast_to" fun x => do
    let lead ← (List.range (← nat 0 2)).mapM fun _ => nat 1 3
    let tail ← x.shape.mapM fun (d : Nat) => do if d == 1 then nat 1 3 else pure d
    let s : List Int := toInts (lead ++ tail)
    return (x.broadcastTo s, (Ops.broadcast_to · (ints s)), s!"sizes {s}"),
  ⟨"cat", "shape", do
    let s ← shape
    let d ← dim s.length
    let k ← nat 1 3
    let dd := match wrapDim d s.length with | .ok k => k | .error _ => 0
    let xs ← (List.range k).mapM fun _ => do
      let n ← nat 0 3
      let s' := if s.isEmpty then s else s.set dd n
      let s' ← if ← coin 0.05 then pure (s'.map (· + 1)) else pure s'
      tensor s'
    compare (T.cat xs d) (do Ops.cat (← xs.toArray.mapM toTorch) d.toInt64)
      s!"shapes {xs.map (·.shape)}, dim {d}"⟩,
  ⟨"stack", "shape", do
    let s ← shape 3
    let d ← dim (s.length + 1)
    let k ← nat 1 3
    let xs ← (List.range k).mapM fun _ => do
      tensor (← if ← coin 0.05 then pure (s ++ [2]) else pure s)
    compare (T.stack xs d) (do Ops.stack (← xs.toArray.mapM toTorch) d.toInt64)
      s!"shapes {xs.map (·.shape)}, dim {d}"⟩,
  splitCase "split" fun x => do
    let d ← dim x.shape.length
    let sz ← int 0 4
    return (x.split sz d, (Ops.split · sz.toInt64 d.toInt64), s!"size {sz}, dim {d}"),
  splitCase "split_with_sizes" fun x => do
    let d ← dim x.shape.length
    let n := match wrapDim d x.shape.length with | .ok k => x.shape.getD k 0 | .error _ => 0
    let a ← nat 0 n
    let sizes : List Int := toInts (if ← coin 0.1 then [a, n - a + 1] else [a, n - a])
    return (x.splitWithSizes sizes d, (Ops.split_with_sizes · (ints sizes) d.toInt64), s!"sizes {sizes}, dim {d}"),
  splitCase "chunk" fun x => do
    let d ← dim x.shape.length
    let c ← int 0 5
    return (x.chunk c d, (Ops.chunk · c.toInt64 d.toInt64), s!"chunks {c}, dim {d}"),
  splitCase "unbind" fun x => do
    let d ← dim x.shape.length
    return (x.unbind d, (Ops.unbind · d.toInt64), s!"dim {d}"),
  shapeCase "narrow" fun x => do
    let d ← dim x.shape.length
    let st ← int (-3) 2
    let len ← if ← coin 0.05 then pure (-1) else int 0 2
    return (x.narrow d st len, (Ops.narrow · d.toInt64 st.toInt64 len.toInt64), s!"dim {d}, start {st}, length {len}"),
  shapeCase "select" fun x => do
    let d ← dim x.shape.length
    let i ← int (-5) 4
    return (x.select d i, (Ops.select · d.toInt64 i.toInt64), s!"dim {d}, index {i}"),
  shapeCase "slice" fun x => do
    let d ← dim x.shape.length
    let st : Option Int ← if ← coin 0.2 then pure none else some <$> int (-6) 6
    let en : Option Int ← if ← coin 0.2 then pure none else some <$> int (-6) 6
    let step ← int 0 3
    return (x.slice d st en step,
      (Ops.slice · d.toInt64 (st.map Int.toInt64) (en.map Int.toInt64) step.toInt64),
      s!"dim {d}, {st}:{en}:{step}"),
  shapeCase "flip" fun x => do
    let ds ← (List.range (← nat 0 3)).mapM fun _ => dim x.shape.length
    return (x.flip ds, (Ops.flip · (ints ds)), s!"dims {ds}"),
  shapeCase "roll" fun x => do
    if ← coin 0.3 then
      let sh ← int (-7) 7
      return (x.roll [sh] [], (Ops.roll · (ints [sh]) #[]), s!"shift {sh}, flattened")
    let k ← nat 1 2
    let ds ← (List.range k).mapM fun _ => dim x.shape.length
    let shs ← (List.range k).mapM fun _ => int (-7) 7
    return (x.roll shs ds, (Ops.roll · (ints shs) (ints ds)), s!"shifts {shs}, dims {ds}"),
  shapeCase "repeat" (maxRank := 3) fun x => do
    let k ← nat 0 (x.shape.length + 1)
    let reps ← (List.range k).mapM fun _ => int 0 3
    return (x.repeat reps, (Ops.repeat · (ints reps)), s!"repeats {reps}"),
  shapeCase "tile" (maxRank := 3) fun x => do
    let reps ← (List.range (← nat 0 4)).mapM fun _ => int 1 3
    return (x.tile reps, (Ops.tile · (ints reps)), s!"dims {reps}"),
  ⟨"constant_pad_nd", "shape", do
    let x ← tensor (← shape)
    let pad ← (List.range (2 * (← nat 0 (min x.shape.length 3)))).mapM fun _ => int (-2) 3
    -- tch's shim binds constant_pad_nd without its value argument, so the value is 0
    compare (x.constantPadNd pad 0.0) (do Ops.constant_pad_nd (← toTorch x) (ints pad))
      s!"x : {x.shape}, pad {pad}"⟩,
  shapeCase "tril" fun x => do
    let k ← int (-3) 3
    return (x.triangle true k 0.0, (Ops.tril · k.toInt64), s!"diagonal {k}"),
  shapeCase "triu" fun x => do
    let k ← int (-3) 3
    return (x.triangle false k 0.0, (Ops.triu · k.toInt64), s!"diagonal {k}"),
  shapeCase "diagonal" fun x => do
    let o ← int (-3) 3
    let a ← dim x.shape.length
    let b ← dim x.shape.length
    return (x.diagonal o a b, (Ops.diagonal · o.toInt64 a.toInt64 b.toInt64), s!"offset {o}, dims {a}, {b}")
]

def factories : List Case := [
  factory "full" do
    let s : List Int ← (← shape).mapM fun (d : Nat) => do if ← coin 0.03 then return (-1 : Int) else return Int.ofNat d
    let v ← value (-3.0) 3.0
    return (Factory.full s v, Ops.full (ints s) v f64 cpu, s!"{s}, {v}"),
  factory "zeros" do
    let s := toInts (← shape)
    return (Factory.full s 0.0, Ops.zeros (ints s) f64 cpu, s!"{s}"),
  factory "ones" do
    let s := toInts (← shape)
    return (Factory.full s 1.0, Ops.ones (ints s) f64 cpu, s!"{s}"),
  factory "eye" do
    let n ← int (-1) 5
    return (Factory.eye n n, Ops.eye n.toInt64 f64 cpu, s!"{n}"),
  factory "eye.m" do
    let n ← int 0 5
    let m ← int (-1) 5
    return (Factory.eye n m, Ops.eye_m n.toInt64 m.toInt64 f64 cpu, s!"{n}, {m}"),
  factory "arange" do
    let e ← pick [0.0, 1.0, 5.0, 7.5, -2.0]
    return (Factory.arange 0.0 e 1.0, Ops.arange e f64 cpu, s!"{e}"),
  factory "arange.start" do
    let a ← pick [0.0, -3.0, 1.5, 2.0]
    let e ← pick [0.0, 1.0, 5.0, 7.5, -2.0]
    return (Factory.arange a e 1.0, Ops.arange_start a e f64 cpu, s!"{a}, {e}"),
  factory "arange.start_step" do
    let a ← pick [0.0, -3.0, 1.5, 0.1]
    let e ← pick [0.0, 1.0, 5.0, 7.5, -2.0, 1.0]
    let st ← pick [1.0, 0.1, 0.3, -0.5, 2.0, -1.0, 0.0]
    return (Factory.arange a e st, Ops.arange_start_step a e st f64 cpu, s!"{a}, {e}, {st}"),
  factory "linspace" do
    let a ← value (-5.0) 5.0
    let e ← value (-5.0) 5.0
    let n ← int (-1) 9
    let a := if a.isNaN || a.isInf then 0.0 else a
    let e := if e.isNaN || e.isInf then 1.0 else e
    return (Factory.linspace a e n, Ops.linspace a e n.toInt64 f64 cpu, s!"{a}, {e}, {n}")
]

/-! ## Tier M2: reductions, scans, sorting, indexing, strided views -/

def i64 : Int32 := 4
def noDtype : Int32 := -1

def toTorchInt (x : T Int) : IO Tensor := do
  (← Tensor.ofFloatArray ⟨x.data.map Float.ofInt⟩ (x.shape.toArray.map (·.toUInt64))).toKind i64

def toTorchMask (x : T Float) : IO Tensor := do Ops.ne (← toTorch x) 0.0

/-- Values without the huge specials, for sums (whose rounding scales with them). -/
def tameSpecials : List Float := [0.0, -0.0, 1.0, -1.0, 0.5, -2.5, 3.0, inf, -inf, nan, 1e-20]

def tameTensor (s : List Nat) : M (T Float) := do
  let mut d := #[]
  for _ in [0:numel s] do
    let v ← if ← coin 0.1 then pick tameSpecials else do let u ← unit; pure (-4.0 + 8.0 * u)
    d := d.push v
  return ⟨s, d⟩

/-- Continuous values only, so no two entries tie (sorting positions are then unique). -/
def distinctTensor (s : List Nat) : M (T Float) := do
  let mut d := #[]
  for _ in [0:numel s] do d := d.push (-4.0 + 8.0 * (← unit))
  return ⟨s, d⟩

/-- The rounding a sum can pick up: a small multiple of the sum of |finite entries|. -/
def sumScale (x : T Float) (k := 1e-13) : Float :=
  k * (x.data.foldl (fun a v => if v.isFinite then a + v.abs else a) 0.0 + 1.0)

def sqScale (x : T Float) : Float :=
  1e-12 * (x.data.foldl (fun a v => if v.isFinite then a + v * v else a) 0.0 + 1.0)

def dimsArg (r : Nat) : M (Option (List Int)) := do
  if ← coin 0.2 then return none
  if ← coin 0.05 then return some []
  let k ← nat 1 (max 1 (min r 2))
  let ds ← (List.range k).mapM fun _ => dim r
  return some ds

def optInts (ds : Option (List Int)) : Option (Array Int64) := ds.map ints

def reduction (name : String) (model : T Float → Option (List Int) → Bool → Except String (T Float))
    (op : Tensor → Option (Array Int64) → Bool → IO Tensor) (scale : T Float → Float := sumScale) : Case :=
  ⟨name, "reduction", do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let kd ← coin 0.5
    compare (model x ds kd) (do op (← toTorch x) (optInts ds) kd) s!"x = {showT x}, dims {ds}, keepdim {kd}"
      (extra := scale x)⟩

def whole (name : String) (model : T Float → Except String (T Float)) (op : Tensor → IO Tensor)
    (scale : T Float → Float := sumScale) (gen : List Nat → M (T Float) := tameTensor) : Case :=
  ⟨name, "reduction", do
    let x ← gen (← shape)
    compare (model x) (do op (← toTorch x)) s!"x = {showT x}" (extra := scale x)⟩

def oneDim (name : String) (model : T Float → Int → Bool → Except String (T Float))
    (op : Tensor → Int64 → Bool → IO Tensor) (gen : List Nat → M (T Float) := tameTensor)
    (scale : T Float → Float := sumScale) : Case :=
  ⟨name, "reduction", do
    let x ← gen (← shape)
    let d ← dim x.shape.length
    let kd ← coin 0.5
    compare (model x d kd) (do op (← toTorch x) d.toInt64 kd) s!"x = {showT x}, dim {d}, keepdim {kd}"
      (extra := scale x)⟩

def pair (name : String) (model : T Float → Int → Bool → Except String (T Float × T Float))
    (op : Tensor → Int64 → Bool → IO (Tensor × Tensor)) (gen : List Nat → M (T Float) := tameTensor) : Case :=
  ⟨name, "reduction", do
    let x ← gen (← shape)
    let d ← dim x.shape.length
    let kd ← coin 0.5
    compareList ((model x d kd).map fun (a, b) => [a, b])
      (do let (a, b) ← op (← toTorch x) d.toInt64 kd; return #[a, b]) s!"x = {showT x}, dim {d}, keepdim {kd}"⟩

def scanCase (name : String) (model : T Float → Int → Except String (T Float)) (op : Tensor → Int64 → IO Tensor)
    (scale : T Float → Float := sumScale) : Case :=
  ⟨name, "reduction", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (model x d) (do op (← toTorch x) d.toInt64) s!"x = {showT x}, dim {d}" (extra := scale x)⟩

/-- `k` indices in `[lo, hi]`. -/
def indexVec (k : Nat) (lo hi : Int) : M (T Int) := do
  let vs ← (List.range k).mapM fun _ => int lo hi
  return ⟨[k], vs.toArray⟩

/-- An index tensor of shape `s` with values in `[0, n)`, one out of range in 20 cases. -/
def indexTensor (s : List Nat) (n : Nat) : M (T Int) := do
  let bad ← coin 0.05
  let mut d := #[]
  for _ in [0:numel s] do
    let v ← nat 0 (max n 1 - 1)
    d := d.push (Int.ofNat v)
  if bad && d.size > 0 then d := d.set! 0 (← pick [-1, (n : Int)])
  return ⟨s, d⟩

/-- An index tensor whose lines along `d` hold distinct values (so no two writes collide). -/
def distinctLines (s : List Nat) (d n : Nat) : M (T Int) := do
  let off ← nat 0 (max n 1 - 1)
  return T.tabulate s fun p => (((p.getD d 0) + off + 3 * (p.foldl (· + ·) 0 - p.getD d 0)) % max n 1 : Nat)

/-- For `gather`/`scatter`: a shape no larger than `s` (and than `src`), any size along `d`. -/
def smallerShape (s : List Nat) (d : Nat) (alongD : Nat) : M (List Nat) :=
  (List.range s.length).mapM fun a => if a == d then pure alongD else do nat (min 1 (s.getD a 0)) (s.getD a 0)

def mtensor (s : List Nat) : M (T Float) := tameTensor s

def m2Reductions : List Case := [
  reduction "sum.dim_IntList" (fun x d k => x.sum d k) (fun t d k => Ops.sum_dim_intlist t d k noDtype),
  whole "sum" (fun x => x.sum none false) (Ops.sum · noDtype),
  reduction "mean.dim" (fun x d k => x.mean d k) (fun t d k => Ops.mean_dim t d k noDtype),
  whole "mean" (fun x => x.mean none false) (Ops.mean · noDtype),
  reduction "nansum" (fun x d k => x.nansum d k) (fun t d k => Ops.nansum t d k noDtype),
  whole "prod" (fun x => x.prod none false) (Ops.prod · noDtype) (scale := fun _ => 0.0),
  oneDim "prod.dim_int" (fun x d k => x.prod (some d) k) (fun t d k => Ops.prod_dim_int t d k noDtype)
    (scale := fun _ => 0.0),
  reduction "amax" (fun x d k => x.amax (d.getD []) k) (fun t d k => Ops.amax t (d.getD #[]) k) (scale := fun _ => 0.0),
  reduction "amin" (fun x d k => x.amin (d.getD []) k) (fun t d k => Ops.amin t (d.getD #[]) k) (scale := fun _ => 0.0),
  whole "max" T.maxAll Ops.max (scale := fun _ => 0.0),
  whole "min" T.minAll Ops.min (scale := fun _ => 0.0),
  pair "max.dim" T.maxDim Ops.max_dim,
  pair "min.dim" T.minDim Ops.min_dim,
  ⟨"argmax", "reduction", do
    let x ← tameTensor (← shape)
    let d : Option Int ← if ← coin 0.3 then pure none else some <$> dim x.shape.length
    let kd ← coin 0.5
    compare (x.argmax d kd) (do Ops.argmax (← toTorch x) (d.map Int.toInt64) kd) s!"x = {showT x}, dim {d}, keepdim {kd}"⟩,
  ⟨"argmin", "reduction", do
    let x ← tameTensor (← shape)
    let d : Option Int ← if ← coin 0.3 then pure none else some <$> dim x.shape.length
    let kd ← coin 0.5
    compare (x.argmin d kd) (do Ops.argmin (← toTorch x) (d.map Int.toInt64) kd) s!"x = {showT x}, dim {d}, keepdim {kd}"⟩,
  ⟨"var.correction", "reduction", do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let c ← pick [0.0, 1.0, 2.0, 1.5]
    let kd ← coin 0.5
    compare (x.varC ds c kd) (do Ops.var_correction (← toTorch x) (optInts ds) c kd)
      s!"x = {showT x}, dims {ds}, correction {c}" (extra := sqScale x)⟩,
  ⟨"std.correction", "reduction", do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let c ← pick [0.0, 1.0, 2.0, 1.5]
    let kd ← coin 0.5
    compare (x.stdC ds c kd) (do Ops.std_correction (← toTorch x) (optInts ds) c kd)
      s!"x = {showT x}, dims {ds}, correction {c}" (extra := sqScale x)⟩,
  whole "var" (fun x => x.varC none 1.0 false) (Ops.var · true) (scale := sqScale),
  whole "std" (fun x => x.stdC none 1.0 false) (Ops.std · true) (scale := sqScale),
  reduction "logsumexp" (fun x d k => x.logsumexp (d.getD []) k) (fun t d k => Ops.logsumexp t (d.getD #[]) k),
  ⟨"norm.ScalarOpt_dim", "reduction", do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let p ← pick [1.0, 2.0, 3.0, 0.5, 0.0, inf, -inf]
    let kd ← coin 0.5
    compare (x.norm p (ds.getD []) kd) (do Ops.norm_scalaropt_dim (← toTorch x) p (ints (ds.getD [])) kd)
      s!"x = {showT x}, p {p}, dims {ds}" (extra := sqScale x)⟩,
  whole "norm" (fun x => x.norm 2.0 [] false) Ops.norm (scale := sqScale),
  whole "any" (fun x => x.any none false) Ops.any (scale := fun _ => 0.0),
  whole "all" (fun x => x.all none false) Ops.all (scale := fun _ => 0.0),
  oneDim "any.dim" (fun x d k => x.any (some d) k) Ops.any_dim (scale := fun _ => 0.0),
  oneDim "all.dim" (fun x d k => x.all (some d) k) Ops.all_dim (scale := fun _ => 0.0),
  ⟨"count_nonzero", "reduction", do
    let x ← tameTensor (← shape)
    let d : Option Int ← if ← coin 0.3 then pure none else some <$> dim x.shape.length
    compare (x.countNonzero d) (do Ops.count_nonzero (← toTorch x) (d.map Int.toInt64)) s!"x = {showT x}, dim {d}"⟩,
  scanCase "cumsum" T.cumsum (Ops.cumsum · · noDtype),
  scanCase "cumprod" T.cumprod (Ops.cumprod · · noDtype) (scale := fun _ => 0.0),
  scanCase "logcumsumexp" T.logcumsumexp Ops.logcumsumexp,
  ⟨"cummax", "reduction", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compareList ((x.cummax d).map fun (a, b) => [a, b]) (do let (a, b) ← Ops.cummax (← toTorch x) d.toInt64; return #[a, b])
      s!"x = {showT x}, dim {d}"⟩,
  ⟨"cummin", "reduction", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compareList ((x.cummin d).map fun (a, b) => [a, b]) (do let (a, b) ← Ops.cummin (← toTorch x) d.toInt64; return #[a, b])
      s!"x = {showT x}, dim {d}"⟩,
  ⟨"sort", "reduction", do
    let x ← distinctTensor (← shape)
    let d ← dim x.shape.length
    let desc ← coin 0.5
    compareList ((x.sort d desc).map fun (a, b) => [a, b]) (do let (a, b) ← Ops.sort (← toTorch x) d.toInt64 desc; return #[a, b])
      s!"x = {showT x}, dim {d}, descending {desc}"⟩,
  ⟨"topk", "reduction", do
    let x ← distinctTensor (← shape)
    let d ← dim x.shape.length
    let k ← int 0 3
    let largest ← coin 0.5
    compareList ((x.topk k d largest).map fun (a, b) => [a, b])
      (do let (a, b) ← Ops.topk (← toTorch x) k.toInt64 d.toInt64 largest true; return #[a, b])
      s!"x = {showT x}, k {k}, dim {d}, largest {largest}"⟩,
  ⟨"kthvalue", "reduction", do
    let x ← distinctTensor (← shape)
    let d ← dim x.shape.length
    let k ← int 0 4
    let kd ← coin 0.5
    compareList ((x.kthvalue k d kd).map fun (a, b) => [a, b])
      (do let (a, b) ← Ops.kthvalue (← toTorch x) k.toInt64 d.toInt64 kd; return #[a, b])
      s!"x = {showT x}, k {k}, dim {d}"⟩,
  pair "median.dim" T.medianDim Ops.median_dim (gen := distinctTensor),
  whole "median" T.medianAll Ops.median (scale := fun _ => 0.0) (gen := distinctTensor),
  ⟨"diff", "reduction", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let n ← int 0 3
    compare (x.diff n d) (do Ops.diff (← toTorch x) n.toInt64 d.toInt64 none none) s!"x = {showT x}, n {n}, dim {d}"
      (extra := sumScale x)⟩
]

def m2Indexing : List Case := [
  ⟨"index_select", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let n := match wrapDim d x.shape.length with | .ok a => x.shape.getD a 1 | .error _ => 1
    let idx ← indexTensor [← nat 0 4] n
    compare (x.indexSelect d idx) (do Ops.index_select (← toTorch x) d.toInt64 (← toTorchInt idx))
      s!"x : {x.shape}, dim {d}, index {idx.data}"⟩,
  ⟨"gather", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 3)
    let idx ← indexTensor s n
    compare (x.gather d idx) (do Ops.gather (← toTorch x) d.toInt64 (← toTorchInt idx) false)
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}"⟩,
  ⟨"scatter.src", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 n)
    let idx ← distinctLines s a n
    let src ← mtensor (s.map (· + 1))
    compare (x.scatter d idx src) (do Ops.scatter (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src))
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}"⟩,
  ⟨"scatter.value", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 3)
    let idx ← indexTensor s n
    let v ← pick [0.0, -1.5, 7.0]
    compare (x.scatterValue d idx v) (do Ops.scatter_value (← toTorch x) d.toInt64 (← toTorchInt idx) v)
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}, value {v}"⟩,
  ⟨"scatter_add", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 4)
    let idx ← indexTensor s n
    let src ← mtensor s
    compare (x.scatterAdd d idx src) (do Ops.scatter_add (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src))
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}" (extra := sumScale src + sumScale x)⟩,
  ⟨"scatter_reduce", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 4)
    let idx ← indexTensor s n
    let src ← mtensor s
    let red ← pick ["sum", "prod", "mean", "amax", "amin"]
    let incl ← coin 0.5
    compare (x.scatterReduce d idx src red incl)
      (do Ops._scatter_reduce (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src) red incl)
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}, reduce {red}, include_self {incl}"
      (extra := sumScale src + sumScale x)⟩,
  ⟨"scatter.reduce", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let s ← smallerShape x.shape a (← nat 0 4)
    let idx ← indexTensor s n
    let src ← mtensor s
    let red ← pick ["add", "multiply"]
    compare (x.scatterReduceLegacy d idx src red)
      (do Ops.scatter_reduce (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src) red)
      s!"x : {x.shape}, dim {d}, index {idx.shape} {idx.data}, reduce {red}" (extra := sumScale src + sumScale x)⟩,
  ⟨"index_add", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let k ← nat 0 4
    let idx ← indexTensor [k] n
    let src ← mtensor (if x.shape.isEmpty then [] else setAt x.shape a k)
    compare (x.indexAdd d idx src) (do Ops.index_add (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src))
      s!"x : {x.shape}, dim {d}, index {idx.data}" (extra := sumScale src + sumScale x)⟩,
  ⟨"index_copy", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let a := match wrapDim d x.shape.length with | .ok a => a | .error _ => 0
    let n := x.shape.getD a 1
    let k ← nat 0 n
    let p ← perm n
    let idx : T Int := ⟨[k], ((p.take k).map Int.ofNat).toArray⟩
    let src ← mtensor (if x.shape.isEmpty then [] else setAt x.shape a k)
    compare (x.indexCopy d idx src) (do Ops.index_copy (← toTorch x) d.toInt64 (← toTorchInt idx) (← toTorch src))
      s!"x : {x.shape}, dim {d}, index {idx.data}"⟩,
  ⟨"index_fill", "indexing", do
    let x ← mtensor (← shape)
    let d ← dim x.shape.length
    let n := match wrapDim d x.shape.length with | .ok a => x.shape.getD a 1 | .error _ => 1
    let idx ← indexVec (← nat 0 3) (-(n : Int) - 1) n
    compare (x.indexFill d idx 2.5) (do Ops.index_fill (← toTorch x) d.toInt64 (← toTorchInt idx) 2.5)
      s!"x : {x.shape}, dim {d}, index {idx.data}"⟩,
  ⟨"masked_fill", "indexing", do
    let x ← mtensor (← shape)
    let ms ← if ← coin 0.1 then shape else subShape x.shape
    let m ← mtensor ms
    compare (x.maskedFill m (-9.0)) (do Ops.masked_fill (← toTorch x) (← toTorchMask m) (-9.0))
      s!"x : {x.shape}, mask {showT m}"⟩,
  ⟨"masked_select", "indexing", do
    let o ← shape
    let x ← mtensor (← subShape o)
    let m ← mtensor (← if ← coin 0.1 then shape else subShape o)
    compare (x.maskedSelect m) (do Ops.masked_select (← toTorch x) (← toTorchMask m))
      s!"x : {x.shape}, mask {showT m}"⟩,
  ⟨"take", "indexing", do
    let x ← mtensor (← shape)
    let n := numel x.shape
    let idx ← (do let s ← shape 2; let vs ← (List.range (numel s)).mapM fun _ => int (-(n : Int) - 1) n; return (⟨s, vs.toArray⟩ : T Int))
    compare (x.take idx) (do Ops.take (← toTorch x) (← toTorchInt idx)) s!"x : {x.shape}, index {idx.shape} {idx.data}"⟩,
  ⟨"put(accumulate)", "indexing", do
    let x ← mtensor (← shape)
    let n := numel x.shape
    let k ← nat 0 5
    let idx ← indexVec k (-(n : Int)) (n - 1)
    let src ← mtensor [k]
    compare (x.put idx src true) (do Ops.put (← toTorch x) (← toTorchInt idx) (← toTorch src) true)
      s!"x : {x.shape}, index {idx.data}" (extra := sumScale src + sumScale x)⟩,
  ⟨"put", "indexing", do
    let x ← mtensor (← shape)
    let n := numel x.shape
    let p ← perm n
    let k ← nat 0 (min n 5)
    let idx : T Int := ⟨[k], ((p.take k).map Int.ofNat).toArray⟩
    let src ← mtensor [k]
    compare (x.put idx src false) (do Ops.put (← toTorch x) (← toTorchInt idx) (← toTorch src) false)
      s!"x : {x.shape}, index {idx.data}"⟩,
  ⟨"index.Tensor", "indexing", do
    let x ← mtensor (← shape)
    let r := x.shape.length
    let b ← shape 2
    let ix : List (Option (T Int)) ← (List.range (← nat 1 (max r 1))).mapM fun a => do
      if ← coin 0.4 then return none
      let n := x.shape.getD a 1
      let s ← subShape b
      let vs ← (List.range (numel s)).mapM fun _ => int (-(n : Int)) (n - 1)
      return some ⟨s, vs.toArray⟩
    let ix := if ix.all (·.isNone) then (some ⟨[1], #[0]⟩) :: ix.drop 1 else ix
    compare (x.index ix) (do Ops.index (← toTorch x) (← ix.toArray.mapM fun o => o.mapM toTorchInt))
      s!"x : {x.shape}, indices {ix.map (·.map fun t => (t.shape, t.data))}"⟩,
  ⟨"index_put(accumulate)", "indexing", do
    let x ← mtensor (← shape)
    let r := x.shape.length
    let b ← shape 2
    let ix : List (Option (T Int)) ← (List.range (← nat 1 (max r 1))).mapM fun a => do
      if ← coin 0.4 then return none
      let n := x.shape.getD a 1
      let s ← subShape b
      let vs ← (List.range (numel s)).mapM fun _ => int (-(n : Int)) (n - 1)
      return some ⟨s, vs.toArray⟩
    let ix := if ix.all (·.isNone) then (some ⟨[1], #[0]⟩) :: ix.drop 1 else ix
    let vals ← mtensor (← if ← coin 0.5 then pure [] else shape 1)
    compare (x.indexPut ix vals true)
      (do Ops.index_put (← toTorch x) (← ix.toArray.mapM fun o => o.mapM toTorchInt) (← toTorch vals) true)
      s!"x : {x.shape}, indices {ix.map (·.map fun t => (t.shape, t.data))}, values {vals.shape}"
      (extra := sumScale vals * 10.0 + sumScale x)⟩,
  ⟨"as_strided", "view", do
    let x ← mtensor [← nat 0 24]
    let r ← nat 0 3
    let size ← (List.range r).mapM fun _ => int 0 3
    let stride ← (List.range r).mapM fun _ => int 0 5
    let off ← int 0 4
    compare (x.asStrided size stride off) (do Ops.as_strided (← toTorch x) (ints size) (ints stride) (some off.toInt64))
      s!"storage {numel x.shape}, size {size}, stride {stride}, offset {off}"⟩,
  shapeCase "unfold" (group := "view") fun x => do
    let d ← dim x.shape.length
    let sz ← if ← coin 0.05 then pure (-1) else int 0 2
    let st ← if ← coin 0.05 then pure 0 else int 1 3
    return (x.unfold d sz st, (Ops.unfold · d.toInt64 sz.toInt64 st.toInt64), s!"dim {d}, size {sz}, step {st}"),
  shapeCase "narrow_copy" (group := "view") fun x => do
    let d ← dim x.shape.length
    let st ← int (-3) 2
    let len ← if ← coin 0.05 then pure (-1) else int 0 2
    return (x.narrow d st len, (Ops.narrow_copy · d.toInt64 st.toInt64 len.toInt64), s!"dim {d}, start {st}, length {len}")
]

/-! ## Tier M3: softmax, normalisation, convolution, pooling, resampling, losses -/

section M3
open NN

def contTensor (s : List Nat) : M (T Float) := distinctTensor s

def maxAbs (x : T Float) : Float := x.data.foldl (fun a v => if v.isFinite then max a v.abs else a) 0.0

/-- Tolerance for a sum of products of `x`'s and `w`'s entries. -/
def prodScale (x w : T Float) : Float := 1e-13 * (sumScale x 1.0) * (maxAbs w + 1.0)

def optT (o : Option (T Float)) : IO (Option Tensor) := o.mapM toTorch

def maybe (p : Float) (m : M α) : M (Option α) := do if ← coin p then some <$> m else pure none

/-- An `(N, C, *S)` or (one time in five) `(C, *S)` input with `k` spatial axes. -/
def spatialInput (k : Nat) (maxS := 6) (c : Option Nat := none) : M (T Float) := do
  let n ← nat 1 2
  let c ← match c with | some c => pure c | none => nat 1 3
  let S ← (List.range k).mapM fun _ => nat 1 maxS
  contTensor (if ← coin 0.2 then c :: S else n :: c :: S)

def ks (k : Nat) (lo hi : Nat) : M (List Int) := (List.range k).mapM fun _ => do return Int.ofNat (← nat lo hi)

def m3Cases : List Case := [
  ⟨"softmax", "nn", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (softmax x d) (do Ops.softmax (← toTorch x) d.toInt64 noDtype) s!"x = {showT x}, dim {d}" (extra := 1e-15)⟩,
  ⟨"log_softmax", "nn", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (logSoftmax x d) (do Ops.log_softmax (← toTorch x) d.toInt64 noDtype) s!"x = {showT x}, dim {d}" (extra := 1e-14)⟩,
  ⟨"_softmax", "nn", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (softmax x d) (do Ops._softmax (← toTorch x) d.toInt64 false) s!"x = {showT x}, dim {d}" (extra := 1e-15)⟩,
  ⟨"_log_softmax", "nn", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (logSoftmax x d) (do Ops._log_softmax (← toTorch x) d.toInt64 false) s!"x = {showT x}, dim {d}" (extra := 1e-14)⟩,
  ⟨"layer_norm", "nn", do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns : List Int := toInts (x.shape.drop (r - k))
    let ns ← if ← coin 0.05 then pure (ns.map (· + 1)) else pure ns
    let w ← maybe 0.6 (contTensor (ns.map Int.toNat))
    let b ← maybe 0.6 (contTensor (ns.map Int.toNat))
    let eps ← pick [1e-5, 0.1]
    compare (layerNorm x ns w b eps) (do Ops.layer_norm (← toTorch x) (ints ns) (← optT w) (← optT b) eps false)
      s!"x : {x.shape}, normalized_shape {ns}, eps {eps}" (extra := 1e-11)⟩,
  ⟨"native_layer_norm", "nn", do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns : List Int := toInts (x.shape.drop (r - k))
    let w ← maybe 0.5 (contTensor (ns.map Int.toNat))
    compareList ((layerNormAll x ns w none 1e-5).map fun (a, b, c) => [a, b, c])
      (do let (a, b, c) ← Ops.native_layer_norm (← toTorch x) (ints ns) (← optT w) none 1e-5; return #[a, b, c])
      s!"x : {x.shape}, normalized_shape {ns}" (extra := 1e-11)⟩,
  ⟨"rms_norm", "nn", do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns : List Int := toInts (x.shape.drop (r - k))
    let w ← maybe 0.6 (contTensor (ns.map Int.toNat))
    let eps ← pick [none, some 1e-6]
    compare (rmsNorm x ns w eps) (do Ops.rms_norm (← toTorch x) (ints ns) (← optT w) eps)
      s!"x : {x.shape}, normalized_shape {ns}, eps {eps}" (extra := 1e-12)⟩,
  ⟨"batch_norm(training)", "nn", do
    let x ← spatialInput (← nat 0 2)
    let x := if x.shape.length < 2 then x.withShape (1 :: x.shape) else x
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    compare (batchNorm x w b none none true 1e-5)
      (do Ops.batch_norm (← toTorch x) (← optT w) (← optT b) none none true 0.1 1e-5 false)
      s!"x : {x.shape}" (extra := 1e-10)⟩,
  ⟨"batch_norm(eval)", "nn", do
    let x ← spatialInput (← nat 0 2)
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    let rm ← contTensor [c]
    let rv := (← contTensor [c]).map fun v => v.abs + 0.1
    compare (batchNorm x w b (some rm) (some rv) false 1e-5)
      (do Ops.batch_norm (← toTorch x) (← optT w) (← optT b) (some (← toTorch rm)) (some (← toTorch rv)) false 0.1 1e-5 false)
      s!"x : {x.shape}" (extra := 1e-12)⟩,
  ⟨"group_norm", "nn", do
    let g ← nat 1 3
    let x ← spatialInput (← nat 0 2) (c := some (g * (← nat 1 2)))
    let x := if x.shape.length < 2 then x.withShape (1 :: x.shape) else x
    let g' : Int ← if ← coin 0.05 then pure (g + 1 : Nat) else pure (g : Nat)
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    compare (groupNorm x g' w b 1e-5) (do Ops.group_norm (← toTorch x) g'.toInt64 (← optT w) (← optT b) 1e-5 false)
      s!"x : {x.shape}, groups {g'}" (extra := 1e-10)⟩,
  ⟨"instance_norm", "nn", do
    let x ← spatialInput (← nat 1 2)
    let x := if x.shape.length < 3 then x.withShape (1 :: x.shape) else x
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    compare (instanceNorm x w b 1e-5) (do Ops.instance_norm (← toTorch x) (← optT w) (← optT b) none none true 0.1 1e-5 false)
      s!"x : {x.shape}" (extra := 1e-10)⟩
]

/-- A convolution case with `k` spatial axes. -/
def convCase (name : String) (k : Nat) (transposed : Bool)
    (op : Tensor → Tensor → Option Tensor → Array Int64 → Array Int64 → Array Int64 → Array Int64 → Int64 → IO Tensor)
    (batchedOnly := false) : Case :=
  ⟨name, "nn", do
    let g ← nat 1 2
    let cin := g * (← nat 1 2)
    let coutG ← nat 1 2
    let x ← spatialInput k (maxS := 5) (c := some cin)
    let K ← (List.range k).mapM fun _ => nat 1 3
    let w ← contTensor (if transposed then cin :: coutG :: K else (g * coutG) :: (cin / g) :: K)
    let cout := g * coutG
    let b ← maybe 0.5 (contTensor [cout])
    let st ← ks k 1 2
    let pd ← ks k 0 2
    let dl ← ks k 1 2
    let op' ← if transposed then (List.range k).mapM fun a => do
        let s := st.getD a 1; let d := dl.getD a 1
        if ← coin 0.05 then pure (max s d) else int 0 (max s d - 1)
      else pure (List.replicate k 0)
    compare (convolution x w b st pd dl transposed op' g (allowUnbatched := !batchedOnly))
      (do op (← toTorch x) (← toTorch w) (← optT b) (ints st) (ints pd) (ints dl) (ints op') (Int.ofNat g).toInt64)
      s!"x : {x.shape}, w : {w.shape}, stride {st}, pad {pd}, dilation {dl}, out_pad {op'}, groups {g}"
      (extra := prodScale x w)⟩

def poolGeom (k : Nat) : M (List Int × List Int × List Int × List Int × Bool) := do
  let kk ← ks k 1 3
  let st : List Int ← if ← coin 0.2 then pure [] else ks k 1 3
  let pd ← (List.range k).mapM fun a => do
    if ← coin 0.05 then pure (kk.getD a 1) else int 0 (kk.getD a 1 / 2)
  let dl ← ks k 1 2
  return (kk, st, pd, dl, ← coin 0.4)

def maxPoolCase (k : Nat) (op : Tensor → Array Int64 → Array Int64 → Array Int64 → Array Int64 → Bool → IO Tensor) : Case :=
  ⟨s!"max_pool{k}d", "nn", do
    let x ← spatialInput k
    let x ← pure ({ x with data := ← x.data.mapM fun v => do if ← coin 0.03 then pick [nan, inf, -inf] else pure v })
    let (kk, st, pd, dl, ceil) ← poolGeom k
    compare ((maxPool x k kk st pd dl ceil).map (·.1)) (do op (← toTorch x) (ints kk) (ints st) (ints pd) (ints dl) ceil)
      s!"x : {x.shape}, kernel {kk}, stride {st}, pad {pd}, dilation {dl}, ceil {ceil}"⟩

def avgPoolCase (k : Nat) (op : Tensor → Array Int64 → Array Int64 → Array Int64 → Bool → Bool → Option Int64 → IO Tensor) : Case :=
  ⟨s!"avg_pool{k}d", "nn", do
    let x ← spatialInput k
    let (kk, st, pd, _, ceil) ← poolGeom k
    let cp ← coin 0.5
    let dv : Option Int ← if k == 1 then pure none else maybe 0.2 (int 1 4)
    compare (avgPool x k kk st pd ceil cp dv) (do op (← toTorch x) (ints kk) (ints st) (ints pd) ceil cp (dv.map Int.toInt64))
      s!"x : {x.shape}, kernel {kk}, stride {st}, pad {pd}, ceil {ceil}, count_include_pad {cp}, divisor {dv}"
      (extra := sumScale x)⟩

def m3Conv : List Case := [
  convCase "conv1d" 1 false fun x w b s p d _ g => Ops.conv1d x w b s p d g,
  convCase "conv2d" 2 false fun x w b s p d _ g => Ops.conv2d x w b s p d g,
  convCase "conv3d" 3 false fun x w b s p d _ g => Ops.conv3d x w b s p d g,
  convCase "conv_transpose1d" 1 true fun x w b s p d o g => Ops.conv_transpose1d x w b s p o g d,
  convCase "conv_transpose2d" 2 true fun x w b s p d o g => Ops.conv_transpose2d x w b s p o g d,
  convCase "conv_transpose3d" 3 true fun x w b s p d o g => Ops.conv_transpose3d x w b s p o g d,
  convCase "convolution" 2 false (fun x w b s p d o g => Ops.convolution x w b s p d false o g) (batchedOnly := true),
  convCase "convolution(transposed)" 1 true (fun x w b s p d o g => Ops.convolution x w b s p d true o g) (batchedOnly := true),
  maxPoolCase 1 Ops.max_pool1d,
  maxPoolCase 2 Ops.max_pool2d,
  maxPoolCase 3 Ops.max_pool3d,
  ⟨"max_pool2d_with_indices", "nn", do
    let x ← spatialInput 2
    let (kk, st, pd, dl, ceil) ← poolGeom 2
    compareList ((maxPool x 2 kk st pd dl ceil).map fun (a, b) => [a, b])
      (do let (a, b) ← Ops.max_pool2d_with_indices (← toTorch x) (ints kk) (ints st) (ints pd) (ints dl) ceil; return #[a, b])
      s!"x : {x.shape}, kernel {kk}, stride {st}, pad {pd}, dilation {dl}, ceil {ceil}"⟩,
  avgPoolCase 1 fun x k s p c cp _ => Ops.avg_pool1d x k s p c cp,
  avgPoolCase 2 Ops.avg_pool2d,
  avgPoolCase 3 Ops.avg_pool3d,
  ⟨"adaptive_avg_pool1d", "nn", do
    let x ← spatialInput 1
    let o ← ks 1 1 5
    compare ((adaptivePool false x 1 o).map (·.1)) (do Ops.adaptive_avg_pool1d (← toTorch x) (ints o))
      s!"x : {x.shape}, out {o}" (extra := sumScale x)⟩,
  ⟨"adaptive_avg_pool2d", "nn", do
    let x ← spatialInput 2
    let o ← ks 2 1 5
    compare ((adaptivePool false x 2 o).map (·.1)) (do Ops.adaptive_avg_pool2d (← toTorch x) (ints o))
      s!"x : {x.shape}, out {o}" (extra := sumScale x)⟩,
  ⟨"adaptive_max_pool1d", "nn", do
    let x ← spatialInput 1
    let o ← ks 1 1 5
    compareList ((adaptivePool true x 1 o).map fun (a, b) => [a, b])
      (do let (a, b) ← Ops.adaptive_max_pool1d (← toTorch x) (ints o); return #[a, b]) s!"x : {x.shape}, out {o}"⟩,
  ⟨"adaptive_max_pool2d", "nn", do
    let x ← spatialInput 2
    let o ← ks 2 1 5
    compareList ((adaptivePool true x 2 o).map fun (a, b) => [a, b])
      (do let (a, b) ← Ops.adaptive_max_pool2d (← toTorch x) (ints o); return #[a, b]) s!"x : {x.shape}, out {o}"⟩
]

def padCase (name : String) (reflect : Bool) (k : Nat) (op : Tensor → Array Int64 → IO Tensor) : Case :=
  ⟨name, "nn", do
    let x ← spatialInput k
    let pad ← (List.range (2 * k)).mapM fun _ => int (-1) 4
    compare (padMode reflect x k pad) (do op (← toTorch x) (ints pad)) s!"x : {x.shape}, pad {pad}"⟩

def m3Resample : List Case := [
  padCase "reflection_pad1d" true 1 Ops.reflection_pad1d,
  padCase "reflection_pad2d" true 2 Ops.reflection_pad2d,
  padCase "replication_pad1d" false 1 Ops.replication_pad1d,
  padCase "replication_pad2d" false 2 Ops.replication_pad2d,
  ⟨"upsample_nearest1d", "nn", do
    let x ← spatialInput 1
    let x := if x.shape.length == 2 then x.withShape (1 :: x.shape) else x
    let o ← ks 1 1 13
    compare (upsampleNearest x 1 o) (do Ops.upsample_nearest1d (← toTorch x) (ints o) none) s!"x : {x.shape}, out {o}"⟩,
  ⟨"upsample_nearest2d", "nn", do
    let x ← spatialInput 2
    let x := if x.shape.length == 3 then x.withShape (1 :: x.shape) else x
    let o ← ks 2 1 13
    compare (upsampleNearest x 2 o) (do Ops.upsample_nearest2d (← toTorch x) (ints o) none none) s!"x : {x.shape}, out {o}"⟩,
  ⟨"upsample_linear1d", "nn", do
    let x ← spatialInput 1
    let x := if x.shape.length == 2 then x.withShape (1 :: x.shape) else x
    let o ← ks 1 1 13
    let ac ← coin 0.5
    compare (upsampleLinear x 1 o ac) (do Ops.upsample_linear1d (← toTorch x) (ints o) ac none)
      s!"x : {x.shape}, out {o}, align_corners {ac}" (extra := 1e-14)⟩,
  ⟨"upsample_bilinear2d", "nn", do
    let x ← spatialInput 2
    let x := if x.shape.length == 3 then x.withShape (1 :: x.shape) else x
    let o ← ks 2 1 13
    let ac ← coin 0.5
    compare (upsampleLinear x 2 o ac) (do Ops.upsample_bilinear2d (← toTorch x) (ints o) ac none none)
      s!"x : {x.shape}, out {o}, align_corners {ac}" (extra := 1e-14)⟩,
  ⟨"pixel_shuffle", "nn", do
    let r ← nat 1 3
    let c ← pick [r * r, 2 * r * r, r * r + 1]
    let x ← contTensor ((← shape 1) ++ [c, ← nat 1 3, ← nat 1 3])
    compare (pixelShuffle x r) (do Ops.pixel_shuffle (← toTorch x) (Int.ofNat r).toInt64) s!"x : {x.shape}, r {r}"⟩,
  ⟨"pixel_unshuffle", "nn", do
    let r ← nat 1 3
    let x ← contTensor ((← shape 1) ++ [← nat 1 2, r * (← nat 1 2), r * (← nat 1 2) + (if ← coin 0.05 then 1 else 0)])
    compare (pixelUnshuffle x r) (do Ops.pixel_unshuffle (← toTorch x) (Int.ofNat r).toInt64) s!"x : {x.shape}, r {r}"⟩,
  ⟨"im2col", "nn", do
    let x ← spatialInput 2
    let (kk, st, pd, dl, _) ← poolGeom 2
    let st := if st.isEmpty then [1, 1] else st
    compare (im2col x kk dl pd st) (do Ops.im2col (← toTorch x) (ints kk) (ints dl) (ints pd) (ints st))
      s!"x : {x.shape}, kernel {kk}, dilation {dl}, pad {pd}, stride {st}"⟩,
  ⟨"glu", "nn", do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    compare (glu x d) (do Ops.glu (← toTorch x) d.toInt64) s!"x = {showT x}, dim {d}" (extra := 1e-15)⟩,
  ⟨"cosine_similarity", "nn", do
    let o ← shape 3
    let a ← contTensor (← subShape o)
    let b ← contTensor (← subShape o)
    let d ← dim (max a.shape.length b.shape.length)
    compare (cosineSimilarity a b d 1e-8) (do Ops.cosine_similarity (← toTorch a) (← toTorch b) d.toInt64 1e-8)
      s!"a : {a.shape}, b : {b.shape}, dim {d}" (extra := 1e-14)⟩,
  ⟨"pdist", "nn", do
    let x ← contTensor [← nat 1 5, ← nat 1 4]
    let p ← pick [1.0, 2.0, 3.0, 0.5, 0.0, inf]
    compare (pdist x p) (do Ops.pdist (← toTorch x) p) s!"x : {x.shape}, p {p}" (extra := 1e-13)⟩,
  ⟨"cdist", "nn", do
    let m ← nat 1 4
    let a ← contTensor [← nat 1 4, m]
    let b ← contTensor [← nat 1 4, if ← coin 0.05 then m + 1 else m]
    let p ← pick [1.0, 2.0, 3.0, 0.0, inf]
    compare (cdist a b p) (do Ops.cdist (← toTorch a) (← toTorch b) p none) s!"a : {a.shape}, b : {b.shape}, p {p}"
      (extra := 1e-12)⟩,
  ⟨"embedding", "nn", do
    let w ← contTensor [← nat 1 5, ← nat 1 3]
    let idx ← indexTensor (← shape 2) (w.shape.getD 0 1)
    compare (embedding w idx) (do Ops.embedding (← toTorch w) (← toTorchInt idx) (-1) false false)
      s!"w : {w.shape}, idx {idx.shape} {idx.data}"⟩,
  ⟨"one_hot", "nn", do
    let idx ← indexTensor (← shape 2) 4
    let c ← pick [-1, 4, 5, 3]
    compare (oneHot idx c) (do Ops.one_hot (← toTorchInt idx) c.toInt64) s!"idx {idx.shape} {idx.data}, classes {c}"⟩
]

def lossCase (name : String) (model : T Float → T Float → Int → Except String (T Float))
    (op : Tensor → Tensor → Int64 → IO Tensor) : Case :=
  ⟨name, "loss", do
    let s ← shape 3
    let x ← tameTensor s
    let y ← tameTensor (if ← coin 0.05 then s ++ [2] else s)
    let red ← int 0 2
    compare (model x y red) (do op (← toTorch x) (← toTorch y) red.toInt64) s!"x = {showT x}, y = {showT y}, reduction {red}"
      (extra := sumScale x + sumScale y)⟩

def m3Losses : List Case := [
  lossCase "mse_loss" mse Ops.mse_loss,
  lossCase "l1_loss" l1 Ops.l1_loss,
  lossCase "smooth_l1_loss" (smoothL1 1.0) (Ops.smooth_l1_loss · · · 1.0),
  lossCase "huber_loss" (huber 1.5) (Ops.huber_loss · · · 1.5),
  ⟨"binary_cross_entropy", "loss", do
    let s ← shape 3
    let x := (← contTensor s).map fun v => if v < -3.9 then 1.5 else (v + 4.0) / 8.0
    let y := (← contTensor s).map fun v => (v + 4.0) / 8.0
    let w ← maybe 0.4 (contTensor (← subShape s))
    let red ← int 0 2
    compare (bce x y w red) (do Ops.binary_cross_entropy (← toTorch x) (← toTorch y) (← optT w) red.toInt64)
      s!"x = {showT x}, reduction {red}" (extra := 1e-12 * (numel s).toFloat)⟩,
  ⟨"binary_cross_entropy_with_logits", "loss", do
    let s ← shape 3
    let x ← tameTensor s
    let y := (← contTensor s).map fun v => (v + 4.0) / 8.0
    let w ← maybe 0.4 (contTensor (← subShape s))
    let pw ← maybe 0.4 (contTensor (← subShape s))
    let red ← int 0 2
    compare (bceLogits x y w pw red)
      (do Ops.binary_cross_entropy_with_logits (← toTorch x) (← toTorch y) (← optT w) (← optT pw) red.toInt64)
      s!"x = {showT x}, reduction {red}" (inputsAt [x, y]) (extra := 1e-12 * (numel s).toFloat * 10.0)⟩,
  ⟨"kl_div", "loss", do
    let s ← shape 3
    let x ← contTensor s
    let lt ← coin 0.5
    let y ← if lt then contTensor s else (·.map Float.abs) <$> tameTensor s
    let red ← int 0 2
    compare (klDiv x y red lt) (do Ops.kl_div (← toTorch x) (← toTorch y) red.toInt64 lt)
      s!"x = {showT x}, y = {showT y}, reduction {red}, log_target {lt}" (extra := sumScale x * 10.0 + sumScale y * 10.0)⟩,
  ⟨"nll_loss", "loss", do
    let c ← nat 1 4
    let n ← nat 1 4
    let unb ← coin 0.2
    let x ← contTensor (if unb then [c] else [n, c])
    let ign ← pick [-100, 0, 1]
    let t ← indexTensor (if unb then [] else [n]) c
    let w ← maybe 0.5 ((·.map Float.abs) <$> contTensor [c])
    let red ← int 0 2
    compare (nllLoss x t w red ign) (do Ops.nll_loss (← toTorch x) (← toTorchInt t) (← optT w) red.toInt64 ign.toInt64)
      s!"x : {x.shape}, t {t.data}, ignore {ign}, reduction {red}" (extra := 1e-13)⟩,
  ⟨"cross_entropy_loss", "loss", do
    let c ← nat 1 4
    let n ← nat 1 4
    let unb ← coin 0.2
    let x ← contTensor (if unb then [c] else [n, c])
    let ign ← pick [-100, 0, 1]
    let t ← indexTensor (if unb then [] else [n]) c
    let w ← maybe 0.5 ((·.map Float.abs) <$> contTensor [c])
    let red ← int 0 2
    let ls ← pick [0.0, 0.1, 0.5]
    compare (crossEntropy x t w red ign ls)
      (do Ops.cross_entropy_loss (← toTorch x) (← toTorchInt t) (← optT w) red.toInt64 ign.toInt64 ls)
      s!"x : {x.shape}, t {t.data}, ignore {ign}, reduction {red}, smoothing {ls}" (extra := 1e-12)⟩
]

end M3

/-! ## Tier M4: linear algebra -/

section M4
open Linalg

def dimN (lo := 1) : M Nat := do if ← coin 0.04 then pure 0 else nat lo 4

/-- Batch axes for a batch of matrices: up to two, small, rarely empty. -/
def batchS : M (List Nat) := do
  let r ← nat 0 2
  (List.range r).mapM fun _ => do if ← coin 0.03 then pure 0 else nat 1 3

def matT (s : List Nat) : M (T Float) := distinctTensor s

/-- Tolerance for sums of `k` products of `a`'s and `b`'s entries. -/
def prodTol (a b : T Float) (k : Nat) : Float := 1e-14 * (k.toFloat + 1.0) * (maxAbs a + 1.0) * (maxAbs b + 1.0)

def matMax (a : Mat Float) : Float := a.foldl (fun s r => r.foldl (fun t v => if v.isFinite then max t v.abs else t) s) 0.0

/-- A condition number for the batch: `n·max|A|·max|A⁻¹|`, over the invertible matrices. -/
def kappa (a : T Float) : Float :=
  let n := colsOf a.shape
  (batchIdx (batchOf a.shape)).foldl (fun acc b =>
    let am := matAt a b
    match invMat am n with
    | some ai => max acc (n.toFloat * (matMax am + 1e-300) * matMax ai)
    | none => acc) 1.0

/-- A matrix with one column zeroed (so a pivot is exactly zero) a time in `p`. -/
def maybeSingular (a : T Float) (p : Float) : M (T Float) := do
  let n := colsOf a.shape
  if n == 0 || !(← coin p) then return a
  let j ← nat 0 (n - 1)
  return T.tabulate a.shape fun i => if i.getLast! == j then 0.0 else a.get i

/-- `B·Bᵀ + I` per batch: symmetric positive definite, exactly symmetric. -/
def spd (batch : List Nat) (n : Nat) : M (T Float) := do
  let b ← matT (batch ++ [n, n])
  return ofMats batch n n fun bi =>
    let bm := matAt b bi
    let p := bm.mul (bm.transpose n n) n n n
    Mat.build n n fun i j => p.get i j + (if i == j then 1.0 else 0.0)

/-- Overwrite the strict upper (or lower) triangle with junk the operation must ignore. -/
def junkTriangle (a : T Float) (upper : Bool) : M (T Float) := do
  let j ← matT a.shape
  return T.tabulate a.shape fun i =>
    let (r, c) := (i.getD (i.length - 2) 0, i.getLast!)
    if (if upper then r < c else c < r) then j.get i else a.get i

def toTorchI32 (x : T Float) : IO Tensor := do (← toTorch x).toKind 3

/-- Flip each column of the model's `m` to point the same way as torch's `t`. -/
def colSigns (m t : T Float) : T Float :=
  let (r, c) := (rowsOf m.shape, colsOf m.shape)
  ofVecs (batchOf m.shape) c fun b => (List.range c).toArray.map fun j =>
    let d := (List.range r).foldl (fun acc i => acc + m.get (b ++ [i, j]) * t.get (b ++ [i, j])) 0.0
    if d < 0.0 then -1.0 else 1.0

def applySigns (x sg : T Float) : T Float :=
  T.tabulate x.shape fun i => x.get i * sg.get (i.take (i.length - 2) ++ [i.getLast!])

/-- Compare after `align` (which sees torch's outputs) has fixed the model's free signs. -/
def compareAligned (model : Except String (List (T Float))) (torch : IO (Array Tensor)) (inputs : String)
    (align : List (T Float) → List (T Float) → List (T Float)) (extra : Float := 0.0) : IO Outcome := do
  let tr ← torch.toBaseIO
  match model, tr with
  | .error _, .error _ => return .bothRaise
  | .error e, .ok _ => return .fail s!"model raises \"{e}\", torch returns; {inputs}"
  | .ok _, .error e => return .fail s!"torch raises \"{firstLine e}\", model returns; {inputs}"
  | .ok ms, .ok ts =>
    let ts ← ts.toList.mapM ofTorch
    if ms.length != ts.length then return .fail s!"model gives {ms.length} tensors, torch {ts.length}; {inputs}"
    let ms := align ms ts
    let mut worst := 0.0
    for (m, t) in ms.zip ts do
      match compareT m t (extra := extra) with
      | .error e => return .fail s!"{e}; {inputs}"
      | .ok w => if w > worst then worst := w
    return .agree worst

/-- The smallest gap between neighbouring values along the last axis (for eigen- and singular vectors). -/
def minGap (v : T Float) : Float :=
  let k := v.shape.getLast?.getD 0
  (batchIdx (v.shape.dropLast)).foldl (fun acc b =>
    (List.range (k - 1)).foldl (fun a i => min a (v.get (b ++ [i + 1]) - v.get (b ++ [i])).abs) acc) inf

/-- `(σ_max/σ_min)²`, from the model's singular values: how far a least-squares solution can move. -/
def pinvScale (a : T Float) : Float :=
  match svdvals a with
  | .error _ => 1.0
  | .ok s =>
    let k := s.shape.getLast?.getD 0
    if k == 0 then 1.0 else
    (batchIdx (s.shape.dropLast)).foldl (fun acc b =>
      let r := s.get (b ++ [0]) / (s.get (b ++ [k - 1]) + 1e-300); max acc (r * r)) 1.0

def vecTol (a : T Float) (vals : T Float) : Float :=
  let s := maxAbs a + 1.0
  1e-13 * s * (1.0 + s / (minGap vals + 1e-300))

def m4Products : List Case := [
  ⟨"mm", "linalg", do
    let (m, k, n) := (← dimN, ← dimN, ← dimN)
    let k2 ← if ← coin 0.1 then dimN else pure k
    let a ← tameTensor (← if ← coin 0.05 then shape 3 else pure [m, k])
    let b ← tameTensor [k2, n]
    compare (mm a b) (do Ops.mm (← toTorch a) (← toTorch b)) s!"a {showT a}, b {showT b}" (extra := prodTol a b k)⟩,
  ⟨"bmm", "linalg", do
    let (bs, m, k, n) := (← dimN, ← dimN, ← dimN, ← dimN)
    let k2 ← if ← coin 0.1 then dimN else pure k
    let b2 ← if ← coin 0.1 then dimN else pure bs
    let a ← tameTensor [bs, m, k]
    let b ← tameTensor [b2, k2, n]
    compare (bmm a b) (do Ops.bmm (← toTorch a) (← toTorch b)) s!"a {a.shape}, b {b.shape}" (extra := prodTol a b k)⟩,
  ⟨"matmul", "linalg", do
    let (m, k, n) := (← dimN, ← dimN, ← dimN)
    let k2 ← if ← coin 0.05 then dimN else pure k
    let bo ← shape 2
    let dx ← nat 0 4
    let dy ← nat 0 4
    let side (d : Nat) (core : List Nat) (vec : List Nat) : M (List Nat) := do
      if d == 0 then return [] else if d == 1 then return vec
      else return (← subShape bo).take (d - 2) ++ core
    let a ← tameTensor (← side dx [m, k] [k])
    let b ← tameTensor (← side dy [k2, n] [k2])
    compare (matmul a b) (do Ops.matmul (← toTorch a) (← toTorch b)) s!"a {a.shape}, b {b.shape}" (extra := prodTol a b k)⟩,
  ⟨"mv", "linalg", do
    let (m, k) := (← dimN, ← dimN)
    let k2 ← if ← coin 0.1 then dimN else pure k
    let a ← tameTensor [m, k]
    let v ← tameTensor (← if ← coin 0.05 then pure [k2, 1] else pure [k2])
    compare (mv a v) (do Ops.mv (← toTorch a) (← toTorch v)) s!"a {a.shape}, v {v.shape}" (extra := prodTol a v k)⟩,
  ⟨"dot", "linalg", do
    let k ← dimN 0
    let a ← tameTensor (← if ← coin 0.05 then shape 2 else pure [k])
    let b ← tameTensor (← if ← coin 0.1 then pure [← dimN 0] else pure [k])
    compare (dot a b) (do Ops.dot (← toTorch a) (← toTorch b)) s!"a {showT a}, b {showT b}" (extra := prodTol a b k)⟩,
  ⟨"vdot", "linalg", do
    let k ← dimN 0
    let a ← tameTensor [k]
    let b ← tameTensor (← if ← coin 0.1 then pure [← dimN 0] else pure [k])
    compare (dot a b) (do Ops.vdot (← toTorch a) (← toTorch b)) s!"a {showT a}, b {showT b}" (extra := prodTol a b k)⟩,
  ⟨"inner", "linalg", do
    let k ← dimN 0
    let ra ← nat 0 3
    let rb ← nat 0 3
    let mk (r : Nat) : M (List Nat) := do
      if r == 0 then return [] else return (← (List.range (r - 1)).mapM fun _ => nat 1 3) ++ [k]
    let a ← tameTensor (← mk ra)
    let b ← tameTensor (← if ← coin 0.05 then shape 2 else mk rb)
    compare (inner a b) (do Ops.inner (← toTorch a) (← toTorch b)) s!"a {a.shape}, b {b.shape}" (extra := prodTol a b k)⟩,
  ⟨"outer", "linalg", do
    let a ← tameTensor (← if ← coin 0.05 then shape 2 else pure [← dimN 0])
    let b ← tameTensor [← dimN 0]
    compare (outer a b) (do Ops.outer (← toTorch a) (← toTorch b)) s!"a {a.shape}, b {b.shape}"⟩,
  ⟨"addmm", "linalg", do
    let (m, k, n) := (← dimN, ← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m, n])
    let a ← tameTensor [m, k]
    let b ← tameTensor [k, n]
    compare (addmm s a b) (do Ops.addmm (← toTorch s) (← toTorch a) (← toTorch b))
      s!"self {s.shape}, a {a.shape}, b {b.shape}" (extra := prodTol a b k + 1e-14 * maxAbs s)⟩,
  ⟨"addmv", "linalg", do
    let (m, k) := (← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m])
    let a ← tameTensor [m, k]
    let v ← tameTensor [k]
    compare (addmv s a v) (do Ops.addmv (← toTorch s) (← toTorch a) (← toTorch v))
      s!"self {s.shape}, a {a.shape}, v {v.shape}" (extra := prodTol a v k + 1e-14 * maxAbs s)⟩,
  ⟨"addr", "linalg", do
    let (m, n) := (← dimN 0, ← dimN 0)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m, n])
    let a ← tameTensor [m]
    let b ← tameTensor [n]
    compare (addr s a b) (do Ops.addr (← toTorch s) (← toTorch a) (← toTorch b))
      s!"self {s.shape}, a {a.shape}, b {b.shape}"⟩,
  ⟨"addbmm", "linalg", do
    let (bs, m, k, n) := (← dimN, ← dimN, ← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m, n])
    let a ← tameTensor [bs, m, k]
    let b ← tameTensor [bs, k, n]
    compare (addbmm s a b) (do Ops.addbmm (← toTorch s) (← toTorch a) (← toTorch b))
      s!"self {s.shape}, a {a.shape}, b {b.shape}" (extra := prodTol a b (k * bs) + 1e-14 * maxAbs s)⟩,
  ⟨"baddbmm", "linalg", do
    let (bs, m, k, n) := (← dimN, ← dimN, ← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [bs, m, n])
    let a ← tameTensor [bs, m, k]
    let b ← tameTensor [bs, k, n]
    let beta ← pick [0.0, 1.0, 0.5]
    let alpha ← pick [1.0, -2.0]
    compare (baddbmm s a b beta alpha) (do Ops.baddbmm (← toTorch s) (← toTorch a) (← toTorch b) beta alpha)
      s!"self {s.shape}, a {a.shape}, b {b.shape}, beta {beta}, alpha {alpha}"
      (extra := 2.0 * prodTol a b k + 1e-14 * maxAbs s)⟩,
  ⟨"kron", "linalg", do
    let a ← tameTensor (← shape 3)
    let b ← tameTensor (← shape 3)
    compare (kron a b) (do Ops.kron (← toTorch a) (← toTorch b)) s!"a {a.shape}, b {b.shape}"⟩,
  ⟨"trace", "linalg", do
    let x ← tameTensor (← if ← coin 0.1 then shape 3 else pure [← dimN 0, ← dimN 0])
    compare (trace x) (do Ops.trace (← toTorch x)) s!"x {showT x}" (extra := sumScale x)⟩,
  ⟨"tensordot", "linalg", do
    let a ← tameTensor (← shape 3)
    let ra := a.shape.length
    let k ← nat 0 ra
    let da := ((← perm ra).take k)
    let rb ← nat k (k + 2)
    let db := (← perm rb).take k
    let mut bs : List Nat := ← (List.range rb).mapM fun _ => nat 1 3
    for (d1, d2) in da.zip db do
      let s := a.shape.getD d1 0
      let s' ← if ← coin 0.1 then pure 1 else if ← coin 0.05 then nat 0 4 else pure s
      bs := bs.set d2 s'
    let b ← tameTensor bs
    let da' := da.map Int.ofNat
    let db' := db.map Int.ofNat
    compare (tensordot a b da' db') (do Ops.tensordot (← toTorch a) (← toTorch b) (ints da') (ints db'))
      s!"a {a.shape}, b {b.shape}, dims {da} {db}" (extra := prodTol a b (numel a.shape))⟩,
  ⟨"einsum", "linalg", do
    let eq ← pick ["ij,jk->ik", "ij,jk", "bij,bjk->bik", "ii->i", "ii", "ij->ji", "i,i->", "i,j->ij",
      "ijk,ik->j", "ij,ij->ij", "ab,cd->abcd", "ij->", "ijk->kji", "i,i,i->i", "bn,anm,bm->ba"]
    let letters := (eq.toList.filter Char.isAlpha).eraseDups
    let mut sz : List (Char × Nat) := []
    for c in letters do sz := sz ++ [(c, ← nat 1 3)]
    let lhs := ((eq.splitOn "->").headD eq).splitOn ","
    let mut ops : List (T Float) := []
    for t in lhs do
      let s ← t.toList.mapM fun c => do
        if ← coin 0.05 then nat 1 4 else pure ((sz.lookup c).getD 1)
      ops := ops ++ [← distinctTensor s]
    let n := sz.foldl (fun p (_, d) => p * d) 1
    let tol := 1e-14 * n.toFloat * ops.foldl (fun p x => p * (maxAbs x + 1.0)) 1.0
    compare (einsum eq ops) (do Ops.einsum eq (← ops.toArray.mapM toTorch) none)
      s!"{eq} on {ops.map (·.shape)}" (extra := tol)⟩,
  ⟨"linalg_vecdot", "linalg", do
    let o ← shape 3
    let x ← tameTensor (← subShape o)
    let y ← tameTensor (← subShape o)
    let d ← dim (max x.shape.length y.shape.length)
    compare (vecdot x y d) (do Ops.linalg_vecdot (← toTorch x) (← toTorch y) d.toInt64)
      s!"x {x.shape}, y {y.shape}, dim {d}" (extra := prodTol x y 4)⟩,
  ⟨"linalg_cross", "linalg", do
    let r ← nat 1 3
    let d ← nat 0 (r - 1)
    let o ← (List.range r).mapM fun i => if i == d then pure 3 else nat 1 3
    let sx ← (List.range r).mapM fun i => do if i != d && (← coin 0.3) then pure 1 else pure (o.getD i 1)
    let sy ← (List.range r).mapM fun i => do if i != d && (← coin 0.3) then pure 1 else pure (o.getD i 1)
    let sy ← if ← coin 0.05 then pure (sy.set d 2) else pure sy
    let x ← tameTensor sx
    let y ← tameTensor (← if ← coin 0.05 then pure (sy.drop 1) else pure sy)
    let di : Int := if ← coin 0.5 then Int.ofNat d else Int.ofNat d - r
    compare (cross x y di) (do Ops.linalg_cross (← toTorch x) (← toTorch y) di.toInt64)
      s!"x {x.shape}, y {y.shape}, dim {di}" (extra := prodTol x y 2)⟩,
  ⟨"linalg_multi_dot", "linalg", do
    let cnt ← nat 1 4
    let sizes ← (List.range (cnt + 1)).mapM fun _ => dimN
    let mut ts : List (T Float) := []
    for i in [0:cnt] do
      let (r, c) := (sizes.getD i 1, sizes.getD (i + 1) 1)
      let c1 ← coin 0.3
      let c2 ← coin 0.3
      let s := if i == 0 && c1 then [c]
        else if i == cnt - 1 && i > 0 && c2 then [r] else [r, c]
      ts := ts ++ [← distinctTensor s]
    let tol := 1e-13 * ts.foldl (fun p x => p * (maxAbs x + 1.0) * 4.0) 1.0
    compare (multiDot ts) (do Ops.linalg_multi_dot (← ts.toArray.mapM toTorch))
      s!"{ts.map (·.shape)}" (extra := tol)⟩,
  ⟨"chain_matmul", "linalg", do
    let cnt ← nat 1 3
    let sizes ← (List.range (cnt + 1)).mapM fun _ => dimN
    let ts ← (List.range cnt).mapM fun i => distinctTensor [sizes.getD i 1, sizes.getD (i + 1) 1]
    let tol := 1e-13 * ts.foldl (fun p x => p * (maxAbs x + 1.0) * 4.0) 1.0
    compare (chainMatmul ts) (do Ops.chain_matmul (← ts.toArray.mapM toTorch))
      s!"{ts.map (·.shape)}" (extra := tol)⟩,
  ⟨"linalg_matrix_power", "linalg", do
    let n ← dimN
    let a0 ← matT ((← batchS) ++ [n, if ← coin 0.05 then n + 1 else n])
    let a := a0.map (· / 4.0)
    let k ← int (-3) 6
    let r := matrixPower a k
    let big := match r with | .ok r => maxAbs r | .error _ => 0.0
    let tol := 1e-13 * (k.natAbs.toFloat + 1.0) * (big + 1.0) * (if k < 0 then kappa a else 1.0)
    compare r (do Ops.linalg_matrix_power (← toTorch a) k.toInt64) s!"A {a.shape}, n {k}" (extra := tol)⟩,
  ⟨"linalg_vander", "linalg", do
    let x ← distinctTensor (← if ← coin 0.05 then pure [] else pure ((← subShape [3]) ++ [← dimN]))
    let n ← maybe 0.6 (int 0 5)
    let r := vander x n
    let big := match r with | .ok r => maxAbs r | .error _ => 0.0
    compare r (do Ops.linalg_vander (← toTorch x) (n.map Int.toInt64)) s!"x {x.shape}, N {n}" (extra := 1e-14 * big)⟩
]

def m4Factor : List Case := [
  ⟨"linalg_lu_factor", "linalg", do
    let a ← maybeSingular (← matT ((← batchS) ++ [← dimN, ← dimN])) 0.15
    let piv ← coin 0.95
    compareList ((fun (l, p) => [l, p]) <$> luFactorT a piv true)
      (do let (l, p) ← Ops.linalg_lu_factor (← toTorch a) piv; return #[l, p])
      s!"A {showT a}, pivot {piv}" (extra := 1e-14 * kappa a * (maxAbs a + 1.0))⟩,
  ⟨"linalg_lu", "linalg", do
    let a ← maybeSingular (← matT ((← batchS) ++ [← dimN, ← dimN])) 0.15
    compareList ((fun (p, l, u) => [p, l, u]) <$> lu a true)
      (do let (p, l, u) ← Ops.linalg_lu (← toTorch a) true; return #[p, l, u])
      s!"A {showT a}" (extra := 1e-14 * kappa a * (maxAbs a + 1.0))⟩,
  ⟨"linalg_lu_solve", "linalg", do
    let n ← dimN
    let batch ← batchS
    let a ← matT (batch ++ [n, n])
    let (left, adj) := (← coin 0.6, ← coin 0.5)
    let k ← dimN
    let b ← matT ((← subShape batch) ++ (if left then [n, k] else [k, n]))
    match luFactorT a true false with
    | .error _ => return .bothRaise
    | .ok (luT, piv) =>
      let r := luSolveT' luT piv b left adj
      let tol := 1e-13 * kappa a * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0)
      compare r (do Ops.linalg_lu_solve (← toTorch luT) (← toTorchI32 piv) (← toTorch b) left adj)
        s!"A {a.shape}, B {b.shape}, left {left}, adjoint {adj}" (extra := tol)⟩,
  ⟨"linalg_det", "linalg", do
    let n ← dimN
    let a ← maybeSingular (← matT ((← batchS) ++ [n, if ← coin 0.05 then n + 1 else n])) 0.15
    compare (det a) (do Ops.linalg_det (← toTorch a)) s!"A {showT a}"
      (extra := 1e-13 * (maxAbs a + 1.0) ^ n.toFloat * (n.toFloat + 1.0) ^ n.toFloat)⟩,
  ⟨"linalg_slogdet", "linalg", do
    let n ← dimN
    let a ← maybeSingular (← matT ((← batchS) ++ [n, n])) 0.15
    compareList ((fun (s, l) => [s, l]) <$> slogdet a)
      (do let (s, l) ← Ops.linalg_slogdet (← toTorch a); return #[s, l])
      s!"A {showT a}" (extra := 1e-13 * kappa a)⟩,
  ⟨"linalg_inv", "linalg", do
    let n ← dimN
    let a ← maybeSingular (← matT ((← batchS) ++ [n, if ← coin 0.05 then n + 1 else n])) 0.1
    let r := inv a
    let tol := 1e-14 * kappa a * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0)
    compare r (do Ops.linalg_inv (← toTorch a)) s!"A {showT a}" (extra := tol)⟩,
  ⟨"linalg_solve", "linalg", do
    let n ← dimN
    let batch ← batchS
    let a ← maybeSingular (← matT (batch ++ [n, n])) 0.1
    let left ← coin 0.7
    let k ← dimN
    let bs ← pick [0, 1, 2, 2, 2]
    let b ← matT (← match bs with
      | 0 => pure [n]
      | 1 => pure (batch ++ [n])
      | _ => do pure ((← subShape batch) ++ (if left then [n, k] else [k, n])))
    let r := solve a b left
    let tol := 1e-13 * kappa a * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0)
    compare r (do Ops.linalg_solve (← toTorch a) (← toTorch b) left)
      s!"A {a.shape}, B {b.shape}, left {left}" (extra := tol)⟩,
  ⟨"linalg_solve_triangular", "linalg", do
    let n ← dimN
    let batch ← batchS
    let a0 ← matT (batch ++ [n, n])
    let a := T.tabulate a0.shape fun i => let v := a0.get i; if i.getLast! == i.getD (i.length - 2) 0 then v.abs + 1.0 else v
    let (upper, left, unit) := (← coin 0.5, ← coin 0.6, ← coin 0.2)
    let k ← dimN
    let b ← matT ((← subShape batch) ++ (if left then [n, k] else [k, n]))
    let r := solveTriangular a b upper left unit
    let tol := 1e-13 * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0) * (maxAbs a + 1.0) ^ n.toFloat
    compare r (do Ops.linalg_solve_triangular (← toTorch a) (← toTorch b) upper left unit)
      s!"A {a.shape}, B {b.shape}, upper {upper}, left {left}, unit {unit}" (extra := tol)⟩,
  ⟨"triangular_solve", "linalg", do
    let n ← dimN
    let batch ← batchS
    let a0 ← matT (batch ++ [n, n])
    let a := T.tabulate a0.shape fun i => let v := a0.get i; if i.getLast! == i.getD (i.length - 2) 0 then v.abs + 1.0 else v
    let (upper, tr, unit) := (← coin 0.5, ← coin 0.4, ← coin 0.2)
    let b ← matT ((← subShape batch) ++ [n, ← dimN])
    let r := triangularSolve b a upper tr unit
    let tol := 1e-13 * ((match r with | .ok r => maxAbs r.1 | .error _ => 0.0) + 1.0) * (maxAbs a + 1.0) ^ n.toFloat
    compareList ((fun (x, y) => [x, y]) <$> r)
      (do let (x, y) ← Ops.triangular_solve (← toTorch b) (← toTorch a) upper tr unit; return #[x, y])
      s!"b {b.shape}, A {a.shape}, upper {upper}, transpose {tr}, unit {unit}" (extra := tol)⟩,
  ⟨"linalg_cholesky", "linalg", do
    let n ← dimN
    let batch ← batchS
    let upper ← coin 0.5
    let a ← if ← coin 0.8 then spd batch n else matT (batch ++ [n, n])
    let a ← if ← coin 0.3 then junkTriangle a (!upper) else pure a
    compare (cholesky a upper) (do Ops.linalg_cholesky (← toTorch a) upper)
      s!"A {showT a}, upper {upper}" (extra := 1e-13 * (maxAbs a + 1.0))⟩,
  ⟨"cholesky_solve", "linalg", do
    let n ← dimN
    let batch ← batchS
    let l0 ← matT (batch ++ [n, n])
    let l := T.tabulate l0.shape fun i => let v := l0.get i; if i.getLast! == i.getD (i.length - 2) 0 then v.abs + 1.0 else v
    let upper ← coin 0.5
    let b ← matT ((← subShape batch) ++ [n, ← dimN])
    let r := choleskySolve b l upper
    let tol := 1e-13 * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0) * (maxAbs l + 1.0) ^ (2 * n).toFloat
    compare r (do Ops.cholesky_solve (← toTorch b) (← toTorch l) upper)
      s!"B {b.shape}, L {l.shape}, upper {upper}" (extra := tol)⟩,
  ⟨"cholesky_inverse", "linalg", do
    let n ← dimN
    let l0 ← matT ((← batchS) ++ [n, n])
    let l := T.tabulate l0.shape fun i =>
      let v := l0.get i; if i.getLast! == i.getD (i.length - 2) 0 then v.abs + 1.0 else v
    let upper ← coin 0.5
    let r := choleskyInverse l upper
    let tol := 1e-13 * ((match r with | .ok r => maxAbs r | .error _ => 0.0) + 1.0) * (maxAbs l + 1.0) ^ (2 * n).toFloat
    compare r (do Ops.cholesky_inverse (← toTorch l) upper) s!"L {l.shape}, upper {upper}" (extra := tol)⟩,
  ⟨"linalg_qr", "linalg", do
    let a ← matT ((← batchS) ++ [← dimN, ← dimN])
    let mode ← pick ["reduced", "complete", "r", "reduced", "bogus"]
    compareList ((fun (q, r) => [q, r]) <$> qr a mode)
      (do let (q, r) ← Ops.linalg_qr (← toTorch a) mode; return #[q, r])
      s!"A {showT a}, mode {mode}" (extra := 1e-13 * (maxAbs a + 1.0) * 4.0)⟩,
  ⟨"linalg_householder_product", "linalg", do
    let batch ← batchS
    let n ← dimN
    let m ← if ← coin 0.05 then pure (n - 1) else nat n 5
    let k ← if ← coin 0.05 then pure (n + 1) else nat 0 n
    let a ← matT (batch ++ [m, n])
    let tau := (← distinctTensor (batch ++ [k])).map fun v => (v + 4.0) / 4.0
    compare (householderProduct a tau) (do Ops.linalg_householder_product (← toTorch a) (← toTorch tau))
      s!"A {a.shape}, tau {showT tau}" (extra := 1e-13 * ((maxAbs a + 1.0) * 2.0) ^ (2 * k).toFloat)⟩,
  ⟨"linalg_eigh", "linalg", do
    let n ← dimN
    let a ← matT ((← batchS) ++ [n, if ← coin 0.03 then n + 1 else n])
    let uplo ← pick ["L", "U", "L", "U", "X"]
    let r := eigh a uplo
    let tol := match r with | .ok (w, _) => vecTol a w | .error _ => 0.0
    compareAligned ((fun (w, v) => [w, v]) <$> r)
      (do let (w, v) ← Ops.linalg_eigh (← toTorch a) uplo; return #[w, v])
      s!"A {showT a}, UPLO {uplo}"
      (fun ms ts => match ms, ts with
        | [w, v], [_, tv] => [w, applySigns v (colSigns v tv)]
        | _, _ => ms) (extra := tol)⟩,
  ⟨"linalg_eigvalsh", "linalg", do
    let n ← dimN
    let a ← matT ((← batchS) ++ [n, n])
    let uplo ← pick ["L", "U"]
    compare ((·.1) <$> eigh a uplo) (do Ops.linalg_eigvalsh (← toTorch a) uplo) s!"A {showT a}, UPLO {uplo}"
      (extra := 1e-13 * (maxAbs a + 1.0) * 4.0)⟩,
  ⟨"svd", "linalg", do
    let a ← matT ((← batchS) ++ [← dimN, ← dimN])
    let r := svd a
    let tol := match r with | .ok (_, s, _) => vecTol a (s.map (- ·)) | .error _ => 0.0
    compareAligned ((fun (u, s, v) => [u, s, v]) <$> r)
      (do let (u, s, v) ← Ops.svd (← toTorch a) true true; return #[u, s, v])
      s!"A {showT a}"
      (fun ms ts => match ms, ts with
        | [u, s, v], [_, _, tv] => let sg := colSigns v tv; [applySigns u sg, s, applySigns v sg]
        | _, _ => ms) (extra := tol)⟩,
  ⟨"svd(compute_uv=False)", "linalg", do
    let a ← matT ((← batchS) ++ [← dimN, ← dimN])
    compare (svdvals a) (do let (_, s, _) ← Ops.svd (← toTorch a) true false; return s) s!"A {showT a}"
      (extra := 1e-13 * (maxAbs a + 1.0) * 4.0)⟩,
  ⟨"linalg_pinv", "linalg", do
    let batch ← batchS
    let herm ← coin 0.3
    let (m, n) := (← dimN, ← dimN)
    let a ← matT (batch ++ (if herm then [n, n] else [m, n]))
    let rc ← pick [1e-15, 1e-15, 0.1, 0.5]
    let r := pinv a rc herm
    let big := match r with | .ok r => maxAbs r | .error _ => 0.0
    let tol := 1e-12 * (big + 1.0) * (big + 1.0) * (maxAbs a + 1.0)
    compare r (do Ops.linalg_pinv (← toTorch a) rc herm) s!"A {showT a}, rcond {rc}, hermitian {herm}" (extra := tol)⟩,
  ⟨"linalg_matrix_rank", "linalg", do
    let batch ← batchS
    let herm ← coin 0.3
    let (m, n) := (← dimN, ← dimN)
    let r ← nat 0 (min m n)
    let (m, n) := if herm then (n, n) else (m, n)
    let b ← matT (batch ++ [m, r])
    let c ← matT (batch ++ [r, n])
    let a := ofMats batch m n fun bi => (matAt b bi).mul (matAt c bi) m r n
    let a := if herm then ofMats batch n n fun bi =>
        let am := matAt a bi; Mat.build n n fun i j => am.get i j + am.get j i else a
    let tol ← pick [1e-8, 0.5, 3.0]
    compare (matrixRank a tol herm) (do (← Ops.linalg_matrix_rank (← toTorch a) tol herm).toKind f64)
      s!"A {showT a}, tol {tol}, hermitian {herm}"⟩,
  ⟨"linalg_norm", "linalg", do
    let x ← distinctTensor (← if ← coin 0.7 then pure [← dimN 0, ← dimN 0] else shape 3)
    let ord ← pick [1.0, -1.0, 2.0, -2.0, inf, -inf, 3.0, 0.5]
    let r := x.shape.length
    let d ← if ← coin 0.4 then pure none else do
      if ← coin 0.4 then pure (some [← dim r]) else pure (some [← dim r, ← dim r])
    let keep ← coin 0.3
    compare (linalgNorm x ord d keep) (do Ops.linalg_norm (← toTorch x) ord (d.map ints) keep noDtype)
      s!"x {showT x}, ord {ord}, dim {d}, keepdim {keep}" (extra := 1e-13 * (sumScale x 1.0))⟩,
  ⟨"linalg_norm(str)", "linalg", do
    let x ← distinctTensor (← if ← coin 0.7 then pure [← dimN 0, ← dimN 0] else shape 3)
    let ord ← pick ["fro", "nuc", "fro", "nuc", "bad"]
    let r := x.shape.length
    let d ← if ← coin 0.4 then pure none else pure (some [← dim r, ← dim r])
    let keep ← coin 0.3
    compare (linalgNormStr x ord d keep) (do Ops.linalg_norm_ord_str (← toTorch x) ord (d.map ints) keep noDtype)
      s!"x {showT x}, ord {ord}, dim {d}, keepdim {keep}" (extra := 1e-13 * (sumScale x 1.0))⟩,
  ⟨"linalg_cond", "linalg", do
    let n ← dimN
    let sq ← coin 0.7
    let n2 ← dimN
    let p ← pick [2.0, -2.0, 1.0, -1.0, inf, -inf, 3.0]
    -- A singular matrix's σ_min is 0 in exact arithmetic but rounding noise in
    -- LAPACK, so the 2-norm condition of one is not comparable; the others give +∞.
    let a ← maybeSingular (← matT ((← batchS) ++ [n, if sq then n else n2])) (if p.abs == 2.0 then 0.0 else 0.1)
    let r := cond a p
    let big := match r with | .ok r => maxAbs r | .error _ => 0.0
    compare r (do Ops.linalg_cond (← toTorch a) p) s!"A {showT a}, p {p}" (extra := 1e-12 * big * (big + 1.0))⟩,
  ⟨"linalg_lstsq", "linalg", do
    let batch ← batchS
    let (m, n) := (← dimN, ← dimN)
    let a ← matT (batch ++ [m, n])
    let vector ← coin 0.3
    let k ← dimN
    let b ← matT (batch ++ (if vector then [m] else [m, k]))
    let rc ← maybe 0.2 (pick [1e-10, 1e-3])
    let r := lstsq a b rc
    let big := match r with | .ok r => maxAbs r.1 | .error _ => 0.0
    let tol := 1e-12 * (big + 1.0) * (pinvScale a)
    compareList ((fun (x, res, rk, sv) => [x, res, rk, sv]) <$> r)
      (do let (x, res, rk, sv) ← Ops.linalg_lstsq (← toTorch a) (← toTorch b) rc "gelsy"
          return #[x, res, ← rk.toKind f64, sv])
      s!"A {showT a}, B {b.shape}, rcond {rc}" (extra := tol)⟩,
  ⟨"linalg_matrix_exp", "linalg", do
    let n ← dimN
    let a0 ← matT ((← batchS) ++ [n, if ← coin 0.03 then n + 1 else n])
    let sc ← pick [0.05, 0.25, 0.5]
    let a := a0.map (· * sc)
    let r := matrixExp a
    let big := match r with | .ok r => maxAbs r | .error _ => 0.0
    compare r (do Ops.linalg_matrix_exp (← toTorch a)) s!"A {showT a}" (extra := 1e-13 * (big + 1.0) * 8.0)⟩
]

end M4

/-! ## Tier M5: PyTorch's decompositions

Each decomposition from `AtenModel/Decomp.lean` runs twice: against libtorch's
eager kernel (group `decomp`), and against the model's own operation from tiers
M1 to M4 where there is one (group `decomp≡model`). A maximum relative error of
0 means bit for bit. -/

section M5

/-- One draw of a decomposition case: the decomposition's outputs, eager
libtorch's, the model's own (if it has the operation), the inputs, and any
extra tolerance for sums. -/
structure Draw where
  decomp : Except String (List (T Float))
  torch : IO (Array Tensor)
  model : Option (Except String (List (T Float)))
  inputs : String
  extra : Float := 0.0
  /-- Set when the inputs fall where the decomposition is known to differ from
  eager libtorch (and so from the model, which follows eager). -/
  known : Option String := none
  /-- What to show about the inputs at a disagreeing output index. -/
  at_ : List Nat → String := fun _ => ""

/-- The decomposition against the model: both raise, or the same shapes and
close entries. Only the outputs the model has are compared. -/
def compareModel (d m : Except String (List (T Float))) (inputs : String) : Outcome :=
  match d, m with
  | .error _, .error _ => .bothRaise
  | .error e, .ok _ => .fail s!"decomposition raises \"{e}\", model returns; {inputs}"
  | .ok _, .error e => .fail s!"model raises \"{e}\", decomposition returns; {inputs}"
  | .ok ds, .ok ms => Id.run do
    let mut worst := 0.0
    for (a, b) in ds.zip ms do
      match compareT a b with
      | .error e => return .fail s!"{e}; {inputs}"
      | .ok w => if w > worst then worst := w
    return .agree worst

def asKnown (k : Option String) : Outcome → Outcome
  | .fail m => match k with | some w => .known w | none => .fail m
  | o => o

def decompCases (name : String) (draw : M Draw) : List Case :=
  [⟨name, "decomp", do
      let r ← draw
      return asKnown r.known (← compareList r.decomp r.torch r.inputs (extra := r.extra))⟩,
   ⟨name ++ " ≡ model", "decomp≡model", do
      let r ← draw
      match r.model with
      | some m => return asKnown r.known (compareModel r.decomp m r.inputs)
      | none => return .agree 0.0⟩]

/-- A decomposition with no model counterpart: only the eager comparison. -/
def decompOnly (name : String) (draw : M Draw) : List Case := (decompCases name draw).take 1

def one (r : Except String (T Float)) : Except String (List (T Float)) := r.map ([·])
def two (r : Except String (T Float × T Float)) : Except String (List (T Float)) := r.map fun (a, b) => [a, b]
def three (r : Except String (T Float × T Float × T Float)) : Except String (List (T Float)) :=
  r.map fun (a, b, c) => [a, b, c]
def t1 (t : IO Tensor) : IO (Array Tensor) := do return #[← t]
def t2 (t : IO (Tensor × Tensor)) : IO (Array Tensor) := do let (a, b) ← t; return #[a, b]
def t3 (t : IO (Tensor × Tensor × Tensor)) : IO (Array Tensor) := do let (a, b, c) ← t; return #[a, b, c]

/-- An activation: one input with every special value. -/
def act (name : String) (d : T Float → Except String (T Float)) (op : Tensor → IO Tensor)
    (model : Option (Float → Float)) (lo := -4.0) (hi := 4.0) : List Case :=
  let draw : M Draw := do
    let x ← tensor (← shape) lo hi
    return { decomp := one (d x), torch := t1 (do op (← toTorch x)),
             model := model.map fun f => one (pure (x.map f)), inputs := s!"x = {showT x}" }
  if model.isSome then decompCases name draw else decompOnly name draw

def m5Activations : List Case :=
  act "silu" Decomp.silu Ops.silu (some silu) ++
  act "hardsigmoid" (pure ∘ Decomp.hardsigmoid) Ops.hardsigmoid (some hardsigmoid) ++
  act "hardsigmoid (refs)" (pure ∘ Decomp.hardsigmoidRef) Ops.hardsigmoid (some hardsigmoid) ++
  act "hardswish" Decomp.hardswish Ops.hardswish (some hardswish) ++
  act "gelu" (Decomp.gelu · "none") (Ops.gelu · "none") (some geluErf) ++
  act "gelu(tanh)" (Decomp.gelu · "tanh") (Ops.gelu · "tanh") (some geluTanh) ++
  act "elu" (Decomp.elu · 1.0 1.0 1.0) Ops.elu (some (elu 1.0)) ++
  act "celu" (Decomp.celu · 1.0) Ops.celu none ++
  act "selu" Decomp.selu Ops.selu none ++
  act "softplus" (Decomp.softplus · 1.0 20.0) Ops.softplus (some (softplus 1.0 20.0)) (lo := -30.0) (hi := 30.0) ++
  act "mish" Decomp.mish Ops.mish (some mish) ++
  act "leaky_relu" (Decomp.leakyRelu · 0.01) Ops.leaky_relu (some (leakyRelu 0.01)) ++
  act "hardshrink" (Decomp.hardshrink · 0.5) Ops.hardshrink none ++
  act "softshrink" (Decomp.softshrink · 0.5) Ops.softshrink none ++
  act "threshold" (Decomp.threshold · 0.5 (-2.0)) (Ops.threshold · 0.5 (-2.0)) none ++
  act "relu6" (pure ∘ Decomp.relu6) Ops.relu6 (some (hardtanh 0.0 6.0)) ++
  act "log_sigmoid" Decomp.logSigmoid Ops.log_sigmoid none ++
  decompCases "glu" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    return { decomp := one (Decomp.glu x d), torch := t1 (do Ops.glu (← toTorch x) d.toInt64),
             model := some (one (NN.glu x d)), inputs := s!"x = {showT x}, dim {d}" })

def m5Pointwise : List Case :=
  decompCases "xlogy" (do
    let (x, y) ← operands (-4.0) 4.0
    return { decomp := one (Decomp.xlogy x y), torch := t1 (do Ops.xlogy (← toTorch x) (← toTorch y)),
             model := some (one (x.zipWith xlogy y)), inputs := s!"x = {showT x}, y = {showT y}" }) ++
  decompCases "lerp.Tensor" (do
    let o ← shape
    let a ← tensor (← subShape o)
    let b ← tensor (← subShape o)
    let w ← tensor (← subShape o)
    return { decomp := one (Decomp.lerp a b w),
             torch := t1 (do Ops.lerp_tensor (← toTorch a) (← toTorch b) (← toTorch w)),
             model := some (one (T.zipWith3 lerp a b w)), inputs := s!"a = {showT a}, b = {showT b}, w = {showT w}" }) ++
  decompCases "lerp.Scalar" (do
    let o ← shape
    let a ← tensor (← subShape o)
    let b ← tensor (← subShape o)
    let w ← pick [0.0, 0.25, 0.5, 0.75, 1.0, -0.5, 2.0]
    return { decomp := one (Decomp.lerp a b (Decomp.Core.sc w)),
             torch := t1 (do Ops.lerp (← toTorch a) (← toTorch b) w),
             model := some (one (a.zipWith (fun x y => lerp x y w) b)), inputs := s!"a = {showT a}, b = {showT b}, w = {w}" }) ++
  decompCases "addcmul" (do
    let o ← shape
    let (x, y, z) := (← tensor (← subShape o), ← tensor (← subShape o), ← tensor (← subShape o))
    return { decomp := one (Decomp.addcmul x y z 1.0), torch := t1 (do Ops.addcmul (← toTorch x) (← toTorch y) (← toTorch z)),
             model := some (one (T.zipWith3 (fun a b c => a + b * c) x y z)), inputs := s!"{showT x}, {showT y}, {showT z}" }) ++
  decompCases "addcdiv" (do
    let o ← shape
    let (x, y, z) := (← tensor (← subShape o), ← tensor (← subShape o), ← tensor (← subShape o))
    return { decomp := one (Decomp.addcdiv x y z 1.0), torch := t1 (do Ops.addcdiv (← toTorch x) (← toTorch y) (← toTorch z)),
             model := some (one (T.zipWith3 (fun a b c => a + b / c) x y z)), inputs := s!"{showT x}, {showT y}, {showT z}" }) ++
  decompCases "nan_to_num" (do
    let x ← tensor (← shape)
    let n ← pick [none, some 7.0]
    let p ← pick [none, some 1e10]
    let q ← pick [none, some (-3.0)]
    return { decomp := one (Decomp.nanToNum x n p q), torch := t1 (do Ops.nan_to_num (← toTorch x) n p q),
             model := some (one (pure (x.map (nanToNum (n.getD 0.0) (p.getD maxFinite) (q.getD (-maxFinite)))))),
             inputs := s!"x = {showT x}, {n} {p} {q}" }) ++
  decompCases "floor_divide" (do
    let (x, y) ← operands (-4.0) 4.0
    return { decomp := one (Decomp.floorDivide x y), torch := t1 (do Ops.floor_divide (← toTorch x) (← toTorch y)),
             model := some (one (x.zipWith divFloor y)), inputs := s!"x = {showT x}, y = {showT y}" })

def m5Reductions : List Case :=
  decompCases "_softmax" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    return { decomp := one (Decomp.softmax x d), torch := t1 (do Ops._softmax (← toTorch x) d.toInt64 false),
             model := some (one (NN.softmax x d)), inputs := s!"x = {showT x}, dim {d}", extra := 1e-15 }) ++
  decompCases "_log_softmax" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    return { decomp := one (Decomp.logSoftmax x d), torch := t1 (do Ops._log_softmax (← toTorch x) d.toInt64 false),
             model := some (one (NN.logSoftmax x d)), inputs := s!"x = {showT x}, dim {d}", extra := 1e-14 }) ++
  decompCases "logsumexp" (do
    let x ← tameTensor (← shape)
    let ds := (← dimsArg x.shape.length).getD []
    let kd ← coin 0.5
    return { decomp := one (Decomp.logsumexp x ds kd), torch := t1 (do Ops.logsumexp (← toTorch x) (ints ds) kd),
             model := some (one (x.logsumexp ds kd)), inputs := s!"x = {showT x}, dims {ds}, keepdim {kd}", extra := sumScale x,
             known := if ds.isEmpty && !kd && !x.shape.isEmpty && numel x.shape != 0 then
               some "dim=[] without keepdim: eager raises (its output is 0-dim, the max it adds back is not); the decomposition returns a [1, …, 1] tensor"
               else none }) ++
  decompCases "mean.dim" (do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let kd ← coin 0.5
    return { decomp := one (Decomp.mean x ds kd), torch := t1 (do Ops.mean_dim (← toTorch x) (optInts ds) kd noDtype),
             model := some (one (x.mean ds kd)), inputs := s!"x = {showT x}, dims {ds}, keepdim {kd}", extra := sumScale x }) ++
  decompCases "var_mean" (do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let c ← pick [0.0, 1.0]
    let kd ← coin 0.5
    return { decomp := two (Decomp.varMean x ds c kd), torch := t2 (do Ops.var_mean_correction (← toTorch x) (optInts ds) c kd),
             model := some (two (do return (← x.varC ds c kd, ← x.mean ds kd))),
             inputs := s!"x = {showT x}, dims {ds}, correction {c}", extra := sqScale x,
             known := if x.data.any (·.isInf) then
               some "±inf in a reduced group: eager var_mean's Welford update makes the mean NaN; the decomposition's mean is sum/n = ±inf, as eager mean gives"
               else none }) ++
  decompCases "nansum" (do
    let x ← tameTensor (← shape)
    let ds ← dimsArg x.shape.length
    let kd ← coin 0.5
    return { decomp := one (Decomp.nansum x ds kd), torch := t1 (do Ops.nansum (← toTorch x) (optInts ds) kd noDtype),
             model := some (one (x.nansum ds kd)), inputs := s!"x = {showT x}, dims {ds}, keepdim {kd}", extra := sumScale x }) ++
  decompOnly "aminmax" (do
    let x ← tameTensor (← shape)
    let d : Option Int ← if ← coin 0.3 then pure none else some <$> dim x.shape.length
    let kd ← coin 0.5
    return { decomp := two (Decomp.aminmax x d kd), torch := t2 (do Ops.aminmax (← toTorch x) (d.map Int.toInt64) kd),
             model := none, inputs := s!"x = {showT x}, dim {d}, keepdim {kd}" }) ++
  decompOnly "dist" (do
    let o ← shape
    let (s1, s2) ← if ← coin 0.1 then pure (← shape, ← shape) else pure (← subShape o, ← subShape o)
    let x ← tameTensor s1
    let y ← tameTensor s2
    return { decomp := one (Decomp.dist x y 2.0), torch := t1 (do Ops.dist (← toTorch x) (← toTorch y)),
             model := none, inputs := s!"x = {showT x}, y = {showT y}", extra := sqScale x + sqScale y }) ++
  decompCases "count_nonzero" (do
    let x ← tameTensor (← shape)
    let d : Option Int ← if ← coin 0.3 then pure none else some <$> dim x.shape.length
    return { decomp := one (Decomp.countNonzero x d), torch := t1 (do Ops.count_nonzero (← toTorch x) (d.map Int.toInt64)),
             model := some (one (x.countNonzero d)), inputs := s!"x = {showT x}, dim {d}" })

def m5Products : List Case :=
  decompCases "trace" (do
    let x ← tameTensor (← if ← coin 0.1 then shape 3 else pure [← dimN 0, ← dimN 0])
    return { decomp := one (Decomp.trace x), torch := t1 (do Ops.trace (← toTorch x)),
             model := some (one (Linalg.trace x)), inputs := s!"x {showT x}", extra := sumScale x }) ++
  decompCases "dot" (do
    let k ← dimN 0
    let a ← tameTensor (← if ← coin 0.05 then shape 2 else pure [k])
    let b ← tameTensor (← if ← coin 0.1 then pure [← dimN 0] else pure [k])
    return { decomp := one (Decomp.dot a b), torch := t1 (do Ops.dot (← toTorch a) (← toTorch b)),
             model := some (one (Linalg.dot a b)), inputs := s!"a {showT a}, b {showT b}", extra := prodTol a b k }) ++
  decompCases "mv" (do
    let (m, k) := (← dimN, ← dimN)
    let k2 ← if ← coin 0.1 then dimN else pure k
    let a ← tameTensor [m, k]
    let v ← tameTensor (← if ← coin 0.05 then pure [k2, 1] else pure [k2])
    return { decomp := one (Decomp.mv a v), torch := t1 (do Ops.mv (← toTorch a) (← toTorch v)),
             model := some (one (Linalg.mv a v)), inputs := s!"a {a.shape}, v {v.shape}", extra := prodTol a v k }) ++
  decompCases "addmm" (do
    let (m, k, n) := (← dimN, ← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m, n])
    let a ← tameTensor [m, k]
    let b ← tameTensor [k, n]
    return { decomp := one (Decomp.addmm s a b 1.0 1.0), torch := t1 (do Ops.addmm (← toTorch s) (← toTorch a) (← toTorch b)),
             model := some (one (Linalg.addmm s a b)), inputs := s!"self {s.shape}, a {a.shape}, b {b.shape}",
             extra := prodTol a b k + 1e-14 * maxAbs s }) ++
  decompCases "addmv" (do
    let (m, k) := (← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m])
    let a ← tameTensor [m, k]
    let v ← tameTensor [k]
    return { decomp := one (Decomp.addmv s a v 1.0 1.0), torch := t1 (do Ops.addmv (← toTorch s) (← toTorch a) (← toTorch v)),
             model := some (one (Linalg.addmv s a v)), inputs := s!"self {s.shape}, a {a.shape}, v {v.shape}",
             extra := prodTol a v k + 1e-14 * maxAbs s,
             known :=
               if m == 0 && (match broadcastShapes s.shape [0] with | .ok o => o != [0] | .error _ => true) then
                 some "an empty result (mat is 0×k) and a self that is not a vector of 0 or 1: eager raises; the decomposition returns beta·self"
               else if k == 0 && m > 0 && s.shape != [m] then
                 some "an empty inner dimension (mat is m×0): eager returns self as it is; the decomposition broadcasts it to [m]"
               else none }) ++
  decompCases "baddbmm" (do
    let (bs, m, k, n) := (← dimN, ← dimN, ← dimN, ← dimN)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [bs, m, n])
    let a ← tameTensor [bs, m, k]
    let b ← tameTensor [bs, k, n]
    let beta ← pick [0.0, 1.0, 0.5]
    let alpha ← pick [1.0, -2.0]
    return { decomp := one (Decomp.baddbmm s a b beta alpha),
             torch := t1 (do Ops.baddbmm (← toTorch s) (← toTorch a) (← toTorch b) beta alpha),
             model := some (one (Linalg.baddbmm s a b beta alpha)),
             inputs := s!"self {s.shape}, a {a.shape}, b {b.shape}, beta {beta}, alpha {alpha}",
             extra := 2.0 * prodTol a b k + 1e-14 * maxAbs s,
             known := if (match broadcastShapes s.shape [bs, m, n] with | .ok o => o != [bs, m, n] | .error _ => true) then
               some "self that does not expand to bmm's shape: eager raises; the decomposition broadcasts self against it, or drops it when beta = 0"
               else none }) ++
  decompCases "addr" (do
    let (m, n) := (← dimN 0, ← dimN 0)
    let s ← tameTensor (← if ← coin 0.05 then shape 2 else subShape [m, n])
    let a ← tameTensor [m]
    let b ← tameTensor [n]
    return { decomp := one (Decomp.addr s a b 1.0 1.0), torch := t1 (do Ops.addr (← toTorch s) (← toTorch a) (← toTorch b)),
             model := some (one (Linalg.addr s a b)), inputs := s!"self {s.shape}, a {a.shape}, b {b.shape}" })

def lossDraw (d : T Float → T Float → Int → Except String (T Float)) (op : Tensor → Tensor → Int64 → IO Tensor)
    (model : Option (T Float → T Float → Int → Except String (T Float))) : M Draw := do
  let s ← shape 3
  let x ← tameTensor s
  let y ← tameTensor (if ← coin 0.05 then s ++ [2] else s)
  let red ← int 0 2
  return { decomp := one (d x y red), torch := t1 (do op (← toTorch x) (← toTorch y) red.toInt64),
           model := model.map fun f => one (f x y red),
           inputs := s!"x = {showT x}, y = {showT y}, reduction {red}", extra := sumScale x + sumScale y }

def m5Losses : List Case :=
  decompCases "mse_loss" (lossDraw Decomp.mseLoss Ops.mse_loss (some NN.mse)) ++
  decompCases "l1_loss" (lossDraw Decomp.l1Loss Ops.l1_loss (some NN.l1)) ++
  decompCases "smooth_l1_loss" (lossDraw (Decomp.smoothL1Loss · · · 1.0) (Ops.smooth_l1_loss · · · 1.0) (some (NN.smoothL1 1.0))) ++
  decompCases "huber_loss" (lossDraw (Decomp.huberLoss · · · 1.5) (Ops.huber_loss · · · 1.5) (some (NN.huber 1.5))) ++
  decompCases "binary_cross_entropy" (do
    let s ← shape 3
    let x := (← contTensor s).map fun v => if v < -3.9 then 1.5 else (v + 4.0) / 8.0
    let y := (← contTensor s).map fun v => (v + 4.0) / 8.0
    let w ← maybe 0.4 (contTensor (← subShape s))
    let red ← int 0 2
    return { decomp := one (Decomp.binaryCrossEntropy x y w red),
             torch := t1 (do Ops.binary_cross_entropy (← toTorch x) (← toTorch y) (← optT w) red.toInt64),
             model := some (one (NN.bce x y w red)), inputs := s!"x = {showT x}, reduction {red}",
             extra := 1e-12 * (numel s).toFloat,
             known := if x.data.any (fun v => v < 0.0 || v > 1.0) then
               some "input outside [0, 1]: eager raises; the decomposition has no check and returns NaN"
               else none }) ++
  decompOnly "margin_ranking_loss" (do
    let s ← shape 3
    let a ← tameTensor s
    let b ← tameTensor s
    let y ← tameTensor (← if ← coin 0.05 then pure (s ++ [1]) else if ← coin 0.2 then subShape s else pure s)
    let y := y.map fun v => if v < 0.0 then -1.0 else 1.0
    let red ← int 0 2
    return { decomp := one (Decomp.marginRankingLoss a b y 0.5 red),
             torch := t1 (do Ops.margin_ranking_loss (← toTorch a) (← toTorch b) (← toTorch y) 0.5 red.toInt64),
             model := none, inputs := s!"a = {showT a}, b = {showT b}, y = {showT y}, reduction {red}",
             extra := sumScale a + sumScale b,
             known := if y.shape.length != a.shape.length then
               some "target of a different rank: the reference raises, as Python's F.margin_ranking_loss does; aten broadcasts"
               else none }) ++
  decompOnly "hinge_embedding_loss" (do
    let s ← shape 3
    let x ← tameTensor s
    let y ← tameTensor (← subShape s)
    let y := y.map fun v => if v < -1.0 then -1.0 else if v > 1.0 then 1.0 else v
    let red ← int 0 2
    return { decomp := one (Decomp.hingeEmbeddingLoss x y 1.0 red),
             torch := t1 (do Ops.hinge_embedding_loss (← toTorch x) (← toTorch y) 1.0 red.toInt64),
             model := none, inputs := s!"x = {showT x}, y = {showT y}, reduction {red}", extra := sumScale x })

def m5Norms : List Case :=
  decompCases "_fused_rms_norm" (do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns : List Int := toInts (x.shape.drop (r - k))
    let w ← maybe 0.6 (contTensor (ns.map Int.toNat))
    let eps ← pick [none, some 1e-6]
    return { decomp := one (Decomp.rmsNorm x ns w eps), torch := t1 (do Ops.rms_norm (← toTorch x) (ints ns) (← optT w) eps),
             model := some (one (NN.rmsNorm x ns w eps)), inputs := s!"x : {x.shape}, normalized_shape {ns}, eps {eps}",
             extra := 1e-12 }) ++
  decompCases "native_layer_norm" (do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns : List Int := toInts (x.shape.drop (r - k))
    let ns ← if ← coin 0.05 then pure (ns.map (· + 1)) else pure ns
    let w ← maybe 0.5 (contTensor (ns.map Int.toNat))
    let b ← maybe 0.5 (contTensor (ns.map Int.toNat))
    return { decomp := three (Decomp.layerNorm x ns w b 1e-5),
             torch := t3 (do Ops.native_layer_norm (← toTorch x) (ints ns) (← optT w) (← optT b) 1e-5),
             model := some (three (NN.layerNormAll x ns w b 1e-5)), inputs := s!"x : {x.shape}, normalized_shape {ns}",
             extra := 1e-11,
             known := if numel (ns.map Int.toNat) == 0 then
               some "an empty normalized shape: eager's saved mean is 0; the decomposition's is 0/0 = NaN"
               else none }) ++
  decompCases "native_batch_norm(training)" (do
    let x ← spatialInput (← nat 0 2)
    let x := if x.shape.length < 2 then x.withShape (1 :: x.shape) else x
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    return { decomp := three (Decomp.batchNorm x w b 1e-5),
             torch := t3 (do Ops.native_batch_norm (← toTorch x) (← optT w) (← optT b) none none true 0.1 1e-5),
             model := some (one (NN.batchNorm x w b none none true 1e-5)), inputs := s!"x : {x.shape}", extra := 1e-10 })

def m5Shape : List Case :=
  decompCases "roll" (do
    let x ← tensor (← shape)
    let (shs, ds) ← if ← coin 0.3 then pure ([← int (-7) 7], []) else do
      let k ← nat 1 2
      pure (← (List.range k).mapM fun _ => int (-7) 7, ← (List.range k).mapM fun _ => dim x.shape.length)
    return { decomp := one (Decomp.roll x shs ds), torch := t1 (do Ops.roll (← toTorch x) (ints shs) (ints ds)),
             model := some (one (x.roll shs ds)), inputs := s!"x : {x.shape}, shifts {shs}, dims {ds}",
             known := if numel x.shape == 0 && (match wrapDims ds x.shape.length with | .ok _ => false | .error _ => true) then
               some "an empty tensor with an out-of-range dim: eager returns it; the decomposition checks dims first and raises"
               else none }) ++
  decompCases "tril" (do
    let x ← tensor (← shape)
    let k ← int (-3) 3
    return { decomp := one (Decomp.triangle true x k), torch := t1 (do Ops.tril (← toTorch x) k.toInt64),
             model := some (one (x.triangle true k 0.0)), inputs := s!"x : {x.shape}, diagonal {k}" }) ++
  decompCases "triu" (do
    let x ← tensor (← shape)
    let k ← int (-3) 3
    return { decomp := one (Decomp.triangle false x k), torch := t1 (do Ops.triu (← toTorch x) k.toInt64),
             model := some (one (x.triangle false k 0.0)), inputs := s!"x : {x.shape}, diagonal {k}" }) ++
  decompCases "take" (do
    let x ← mtensor (← shape)
    let n := numel x.shape
    let s ← shape 2
    let vs ← (List.range (numel s)).mapM fun _ => int (-(n : Int) - 1) n
    let idx : T Int := ⟨s, vs.toArray⟩
    return { decomp := one (Decomp.take x idx), torch := t1 (do Ops.take (← toTorch x) (← toTorchInt idx)),
             model := some (one (x.take idx)), inputs := s!"x : {x.shape}, index {idx.shape} {idx.data}" }) ++
  decompCases "embedding" (do
    let w ← contTensor [← nat 1 5, ← nat 1 3]
    let idx ← indexTensor (← shape 2) (w.shape.getD 0 1)
    return { decomp := one (Decomp.embedding w idx), torch := t1 (do Ops.embedding (← toTorch w) (← toTorchInt idx) (-1) false false),
             model := some (one (NN.embedding w idx)), inputs := s!"w : {w.shape}, idx {idx.shape} {idx.data}",
             known := if idx.shape.length ≥ 2 && idx.data.any (· < 0) then
               some "negative indices in a 2-D or larger index: the decomposition's weight[indices] wraps them; eager raises"
               else none }) ++
  decompCases "narrow" (do
    let x ← tensor (← shape)
    let d ← dim x.shape.length
    let st ← int (-3) 2
    let len ← if ← coin 0.05 then pure (-1) else int 0 2
    return { decomp := one (Decomp.narrow x d st len), torch := t1 (do Ops.narrow (← toTorch x) d.toInt64 st.toInt64 len.toInt64),
             model := some (one (x.narrow d st len)), inputs := s!"x : {x.shape}, dim {d}, start {st}, length {len}" }) ++
  decompCases "t" (do
    let x ← tensor (← shape 3)
    return { decomp := one (Decomp.t x), torch := t1 (do Ops.t (← toTorch x)), model := some (one x.t), inputs := s!"x : {x.shape}" })

end M5

/-! ## Tier M6: PyTorch's backward decompositions

Each backward decomposition from `AtenModel/Backward.lean` runs against
libtorch's eager backward: the ATen backward kernel where torchproof binds it,
otherwise autograd through the forward op. -/

section M6
open Decomp.Backward

def bwd (name : String) (draw : M Draw) : Case :=
  ⟨name, "backward", do
    let r ← draw
    return asKnown r.known (← compareList r.decomp r.torch r.inputs r.at_ (extra := r.extra))⟩

/-- A pointwise backward `(grad, x) ↦ grad_input`: `x` with every special value. -/
def pwBwd (name : String) (d : T Float → T Float → Except String (T Float))
    (op : Tensor → Tensor → IO Tensor) (lo := -4.0) (hi := 4.0) (input : Float → Float := id)
    (onNaN : Option String := none) (extra : T Float → Float := fun _ => 0.0)
    (other : T Float → T Float → Option String := fun _ _ => none) : Case :=
  bwd name do
    let s ← shape
    let x := (← tensor s lo hi).map input
    let g ← tameTensor s
    return { decomp := one (d g x), torch := t1 (do op (← toTorch g) (← toTorch x)),
             model := none, inputs := s!"g = {showT g}, x = {showT x}", at_ := inputsAt [g, x],
             extra := extra g, known := if x.data.any (·.isNaN) then onNaN else other g x }

/-- libtorch's autograd: make the inputs flagged `true` leaves, run `f`, take
`sum(f(...)·g)` and return the leaves' gradients. -/
def nth (ts : List Tensor) (k : Nat) : IO Tensor :=
  match ts[k]? with | some t => pure t | none => throw (IO.userError s!"no input {k}")

def autograd (xs : List (T Float × Bool)) (g : T Float) (f : List Tensor → IO Tensor) : IO (Array Tensor) := do
  let ts ← xs.mapM fun (x, r) => do
    let t ← toTorch x
    if r then t.setRequiresGrad true else pure t
  let y ← f ts
  let l ← Ops.sum (← Ops.mul y (← toTorch g)) noDtype
  l.backward
  ((xs.zip ts).filter (·.1.2)).toArray.mapM fun (_, t) => t.grad

def m6Activations : List Case := [
  pwBwd "tanh_backward" tanhBackward Ops.tanh_backward (input := Float.tanh),
  pwBwd "sigmoid_backward" sigmoidBackward Ops.sigmoid_backward (input := sigmoid),
  pwBwd "softplus_backward" (softplusBackward · · 1.0 20.0) (Ops.softplus_backward · · 1.0 20.0) (lo := -30.0) (hi := 30.0),
  pwBwd "softplus_backward(β=2)" (softplusBackward · · 2.0 5.0) (Ops.softplus_backward · · 2.0 5.0),
  pwBwd "elu_backward" (eluBackward · 1.0 1.0 1.0 false) (Ops.elu_backward · 1.0 1.0 1.0 false)
    (onNaN := some "NaN input: eager gives NaN; the decomposition's where compares false and returns the other branch, finite"),
  pwBwd "elu_backward(result)" (eluBackward · 1.5 1.0507 0.5 true) (Ops.elu_backward · 1.5 1.0507 0.5 true)
    (onNaN := some "NaN input: eager gives NaN; the decomposition's where compares false and returns the other branch, finite"),
  -- libtorch's kernel multiplies by `1.0f / 6.0f`, a float32 constant, also for
  -- doubles: 2.98e-8 relative off 1/6. The decomposition uses the double 1/6.
  pwBwd "hardsigmoid_backward" hardsigmoidBackward Ops.hardsigmoid_backward
    (extra := fun g => 1e-8 * (maxAbs g + 1.0)),
  pwBwd "hardtanh_backward" (hardtanhBackward · · (-1.0) 1.0) (Ops.hardtanh_backward · · (-1.0) 1.0)
    (onNaN := some "NaN input: eager gives 0 (NaN is not inside the bounds); the decomposition's where gives grad (NaN is not outside them either)"),
  pwBwd "hardswish_backward" hardswishBackward Ops.hardswish_backward
    (onNaN := some "NaN input: eager gives NaN; the decomposition's where compares false and returns the other branch, finite"),
  pwBwd "threshold_backward" (thresholdBackward · · 0.5) (Ops.threshold_backward · · 0.5),
  pwBwd "leaky_relu_backward" (leakyReluBackward · · 0.01) (Ops.leaky_relu_backward · · 0.01 false),
  pwBwd "gelu_backward" (geluBackward · · "none") (Ops.gelu_backward · · "none"),
  pwBwd "gelu_backward(tanh)" (geluBackward · · "tanh") (Ops.gelu_backward · · "tanh"),
  pwBwd "mish_backward" mishBackward Ops.mish_backward
    (other := fun g x => if g.data.any (·.isInf) && x.data.any (· < -700.0) then
      some "infinite grad where the derivative underflows (x ≈ -745): eager's derivative rounds to 0, so inf·0 = NaN; the decomposition's stays subnormal, so ±inf"
      else none),
  pwBwd "silu_backward" siluBackward Ops.silu_backward,
  bwd "log_sigmoid_backward" (do
    let s ← shape
    let x ← tensor s
    let g ← tameTensor s
    let buf := x.map fun v => (-v.abs).exp
    return { decomp := one (logSigmoidBackward g x buf),
             torch := t1 (do Ops.log_sigmoid_backward (← toTorch g) (← toTorch x) (← toTorch buf)),
             model := none, inputs := s!"g = {showT g}, x = {showT x}" }),
  bwd "logit_backward" (do
    let s ← shape
    let x ← tensor s (-0.5) 1.5
    let g ← tameTensor s
    let eps ← pick [none, some 0.1]
    return { decomp := one (logitBackward g x eps),
             torch := t1 (do Ops.logit_backward (← toTorch g) (← toTorch x) eps),
             model := none, inputs := s!"g = {showT g}, x = {showT x}, eps {eps}",
             known := if eps.isSome && x.data.any (·.isNaN) then
               some "NaN input with eps: eager gives NaN; the decomposition's where gives 0" else none }),
  bwd "glu_backward" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let gs := match wrapDim d x.shape.length with
      | .ok k => x.shape.set k (x.shape.getD k 0 / 2) | .error _ => x.shape
    let g ← tameTensor gs
    return { decomp := one (gluBackward g x d), torch := t1 (do Ops.glu_backward (← toTorch g) (← toTorch x) d.toInt64),
             model := none, inputs := s!"x = {showT x}, dim {d}" })
]

def lossBwd (name : String) (d : T Float → T Float → T Float → Int → Except String (T Float))
    (op : Tensor → Tensor → Tensor → Int64 → IO Tensor) (onNaN : Option String := none) : Case :=
  bwd name do
    let s ← shape 3
    let x ← tameTensor s
    let y ← tameTensor s
    let red ← int 0 2
    let g ← tameTensor (if red == 0 then s else [])
    return { decomp := one (d g x y red), torch := t1 (do op (← toTorch g) (← toTorch x) (← toTorch y) red.toInt64),
             model := none, inputs := s!"x = {showT x}, y = {showT y}, reduction {red}",
             known := if (match x.zipWith (· - ·) y with | .ok d => d.data.any (·.isNaN) | .error _ => false) then onNaN else none }

def m6Losses : List Case := [
  lossBwd "mse_loss_backward" mseLossBackward Ops.mse_loss_backward,
  lossBwd "smooth_l1_loss_backward" (smoothL1LossBackward · · · · 1.0) (Ops.smooth_l1_loss_backward · · · · 1.0)
    (onNaN := some "x - target NaN: eager gives NaN; the decomposition multiplies by sign(NaN) = 0 and gives 0"),
  lossBwd "huber_loss_backward" (huberLossBackward · · · · 1.5) (Ops.huber_loss_backward · · · · 1.5),
  bwd "binary_cross_entropy_backward" (do
    let s ← shape 3
    let x := (← contTensor s).map fun v => (v + 4.0) / 8.0
    let y := (← contTensor s).map fun v => (v + 4.0) / 8.0
    let w ← maybe 0.4 (contTensor s)
    let red ← int 0 2
    let g ← tameTensor (if red == 0 then s else [])
    return { decomp := one (bceBackward g x y w red),
             torch := t1 (do Ops.binary_cross_entropy_backward (← toTorch g) (← toTorch x) (← toTorch y) (← optT w) red.toInt64),
             model := none, inputs := s!"x = {showT x}, reduction {red}" })
]

def m6Views : List Case := [
  bwd "slice_backward" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let st ← int (-6) 6
    let en ← int (-6) 6
    let step ← int 1 3
    match x.slice d (some st) (some en) step with
    | .error _ =>
      return { decomp := .error "slice", torch := t1 (do Ops.slice_backward (← toTorch x) (ints (toInts x.shape)) d.toInt64 st.toInt64 en.toInt64 step.toInt64),
               model := none, inputs := s!"x : {x.shape}, dim {d}" }
    | .ok y =>
      let g ← tameTensor y.shape
      return { decomp := one (sliceBackward g x.shape d st en step),
               torch := t1 (do Ops.slice_backward (← toTorch g) (ints (toInts x.shape)) d.toInt64 st.toInt64 en.toInt64 step.toInt64),
               model := none, inputs := s!"sizes {x.shape}, dim {d}, {st}:{en}:{step}" }),
  bwd "select_backward" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let i ← int (-4) 3
    let gs := match x.select d i with | .ok y => y.shape | .error _ => x.shape
    let g ← tameTensor gs
    return { decomp := one (selectBackward g x.shape d i),
             torch := t1 (do Ops.select_backward (← toTorch g) (ints (toInts x.shape)) d.toInt64 i.toInt64),
             model := none, inputs := s!"sizes {x.shape}, dim {d}, index {i}" }),
  bwd "diagonal_backward" (do
    let x ← tameTensor (← shape)
    let off ← int (-2) 2
    let d1 ← dim x.shape.length
    let d2 ← dim x.shape.length
    let gs := match x.diagonal off d1 d2 with | .ok y => y.shape | .error _ => x.shape
    let g ← tameTensor gs
    return { decomp := one (diagonalBackward g x.shape off d1 d2),
             torch := t1 (do Ops.diagonal_backward (← toTorch g) (ints (toInts x.shape)) off.toInt64 d1.toInt64 d2.toInt64),
             model := none, inputs := s!"sizes {x.shape}, offset {off}, dims {d1} {d2}" }),
  bwd "embedding_dense_backward" (do
    let nw ← nat 1 5
    let idx ← indexTensor (← shape 2) nw
    let idx := { idx with data := idx.data.map fun i => if i < 0 then 0 else i }
    let g ← tameTensor (idx.shape ++ [← nat 1 3])
    let pad ← int (-1) (nw - 1)
    return { decomp := one (embeddingDenseBackward g idx nw pad),
             torch := t1 (do Ops.embedding_dense_backward (← toTorch g) (← toTorchInt idx) nw.toInt64 pad.toInt64 false),
             model := none, inputs := s!"idx {idx.shape} {idx.data}, weights {nw}, padding {pad}", extra := sumScale g })
]

def m6Norms : List Case := [
  bwd "_softmax_backward_data" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let g ← tameTensor x.shape
    let y := match NN.softmax x d with | .ok y => y | .error _ => x
    return { decomp := one (softmaxBackward g y d),
             torch := autograd [(x, true)] g fun ts => do Ops._softmax (← nth ts 0) d.toInt64 false,
             model := none, inputs := s!"x = {showT x}, dim {d}", extra := 1e-15 }),
  bwd "_log_softmax_backward_data" (do
    let x ← tameTensor (← shape)
    let d ← dim x.shape.length
    let g ← tameTensor x.shape
    let y := match NN.logSoftmax x d with | .ok y => y | .error _ => x
    return { decomp := one (logSoftmaxBackward g y d),
             torch := autograd [(x, true)] g fun ts => do Ops._log_softmax (← nth ts 0) d.toInt64 false,
             model := none, inputs := s!"x = {showT x}, dim {d}", extra := sumScale g }),
  bwd "native_layer_norm_backward" (do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns := x.shape.drop (r - k)
    let w ← maybe 0.5 (contTensor ns)
    let b ← maybe 0.5 (contTensor ns)
    let g ← contTensor x.shape
    let leaves := [(x, true)] ++ (w.toList.map (·, true)) ++ (b.toList.map (·, true))
    let dec := do
      let (_, m, rs) ← NN.layerNormAll x (toInts ns) w b 1e-5
      let (dx, dw, db) ← layerNormBackward g x ns m rs w b
      return [dx] ++ dw.toList ++ db.toList
    return { decomp := dec,
             torch := autograd leaves g fun ts => do
               let w' ← if w.isSome then some <$> nth ts 1 else pure none
               let b' ← if b.isSome then some <$> nth ts (if w.isSome then 2 else 1) else pure none
               let (y, _, _) ← Ops.native_layer_norm (← nth ts 0) (ints (toInts ns)) w' b' 1e-5
               return y,
             model := none, inputs := s!"x : {x.shape}, normalized_shape {ns}", extra := 1e-10 * (numel x.shape).toFloat }),
  bwd "native_batch_norm_backward" (do
    let x ← spatialInput (← nat 0 2)
    let x := if x.shape.length < 2 then x.withShape (1 :: x.shape) else x
    let c := x.shape.getD 1 0
    let w ← maybe 0.6 (contTensor [c])
    let b ← contTensor [c]
    let g ← contTensor x.shape
    let leaves := [(x, true)] ++ (w.toList.map (·, true)) ++ [(b, true)]
    let dec := do
      let (_, m, rs) ← Decomp.batchNorm x w (some b) 1e-5
      let (dx, dw, db) ← batchNormBackward g x w m rs
      return [dx] ++ (if w.isSome then [dw] else []) ++ [db]
    return { decomp := dec,
             torch := autograd leaves g fun ts => do
               let w' ← if w.isSome then some <$> nth ts 1 else pure none
               let (y, _, _) ← Ops.native_batch_norm (← nth ts 0) w' (some (← nth ts (if w.isSome then 2 else 1))) none none true 0.1 1e-5
               return y,
             model := none, inputs := s!"x : {x.shape}", extra := 1e-10 * (numel x.shape).toFloat })
]

end M6

/-! ## Tier M7: the rest of the backward table -/

section M7
open Decomp.Backward

def tInt (x : T Float) : T Int := ⟨x.shape, x.data.map fun v => v.toInt64.toInt⟩

/-- A forward that failed: the decomposition can't be built, and the eager
backward is asked for the same thing, so both should raise. -/
def failed (e : String) (torch : IO (Array Tensor)) (inputs : String) : Draw :=
  { decomp := .error e, torch, model := none, inputs }

def m7Activations : List Case := [
  bwd "_prelu_kernel_backward" (do
    let s ← shape
    let x ← tameTensor s
    let w ← tameTensor (if ← coin 0.5 then s else s.map fun _ => 1)
    let g ← tameTensor s
    return { decomp := (preluKernelBackward g x w).map fun (a, b) => [a, b],
             torch := do let (a, b) ← Ops.«_prelu_kernel_backward» (← toTorch g) (← toTorch x) (← toTorch w); return #[a, b],
             model := none, inputs := s!"x = {showT x}, w = {showT w}" }),
  bwd "rrelu_with_noise_backward" (do
    let s ← shape
    let x ← tameTensor s
    let g ← tameTensor s
    let (lo, hi) ← pick [(0.125, 1.0 / 3.0), (0.1, 0.3), (0.25, 0.25)]
    let training ← coin 0.6
    -- the noise the training forward draws: 1 where x > 0, a slope in [lo, hi] elsewhere
    let noise : T Float := ⟨s, ← x.data.mapM fun v => do
      if v > 0.0 then pure 1.0 else do let u ← unit; pure (lo + (hi - lo) * u)⟩
    return { decomp := one (rreluWithNoiseBackward g x noise lo hi training),
             torch := t1 (do Ops.rrelu_with_noise_backward (← toTorch g) (← toTorch x) (← toTorch noise) lo hi training false),
             model := none, inputs := s!"x = {showT x}, lower {lo}, upper {hi}, training {training}" }),
  bwd "native_dropout_backward" (do
    let s ← shape
    let g ← tameTensor s
    let mask : T Float := ⟨s, ← (List.range (numel s)).toArray.mapM fun _ => do pure (if ← coin 0.7 then 1.0 else 0.0)⟩
    let scale ← pick [1.0, 2.0, 1.0 / 0.7]
    return { decomp := one (nativeDropoutBackward g mask scale),
             torch := t1 (do Ops.native_dropout_backward (← toTorch g) (← toTorchMask mask) scale),
             model := none, inputs := s!"g = {showT g}, mask {mask.data}, scale {scale}" })
]

/-- The total weight `nll_loss`'s forward hands its backward. -/
def nllTotalWeight (t : T Int) (w : Option (T Float)) (ignore : Int) : Float :=
  t.data.foldl (fun acc k => if k == ignore then acc else
    acc + match w with | some w => w.data.getD k.toNat 0.0 | none => 1.0) 0.0

/-- Class indices in range. The forward rejects any other target, so its
backward never sees one; eager `nll_loss_backward` doesn't check them again
and writes outside its result (in our runs the process aborted). -/
def validTargets (s : List Nat) (c : Nat) : M (T Int) := do
  return ⟨s, ← (List.range (numel s)).toArray.mapM fun _ => do return Int.ofNat (← nat 0 (c - 1))⟩

def m7Losses : List Case := [
  bwd "soft_margin_loss_backward" (do
    let s ← shape 3
    let x ← tameTensor s
    let t ← if ← coin 0.7 then (·.map fun v => if v > 0.0 then 1.0 else -1.0) <$> contTensor s else tameTensor s
    let red ← int 0 2
    let g ← tameTensor (if red == 0 then s else [])
    return { decomp := one (softMarginLossBackward g x t red),
             torch := t1 (do Ops.soft_margin_loss_backward (← toTorch g) (← toTorch x) (← toTorch t) red.toInt64),
             model := none, inputs := s!"x = {showT x}, t = {showT t}, reduction {red}, g = {showT g}", at_ := inputsAt [x, t],
             known := if (x.data.zip t.data).any (fun (a, b) => a * b < -709.0) then
               some "t·x below −709: eager computes z/(1+z) with z = exp(−t·x) = ∞, giving NaN; the decomposition's sigmoid(t·x) − 1 gives the limit −1"
               else none }),
  bwd "nll_loss_backward" (do
    let c ← nat 1 4
    let n ← nat 1 4
    let unb ← coin 0.2
    let x ← contTensor (if unb then [c] else [n, c])
    let ign ← pick [-100, 0, 1]
    let t ← validTargets (if unb then [] else [n]) c
    let w ← maybe 0.5 ((·.map Float.abs) <$> contTensor [c])
    let red ← int 0 2
    let tw := nllTotalWeight t w ign
    let g ← tameTensor (if red == 0 && !unb then [n] else [])
    return { decomp := one (nllLossBackward g x t w red ign tw),
             torch := t1 (do Ops.nll_loss_backward (← toTorch g) (← toTorch x) (← toTorchInt t) (← optT w) red.toInt64 ign.toInt64 (← toTorch (Decomp.Core.sc tw))),
             model := none, inputs := s!"x : {x.shape}, t {t.data}, ignore {ign}, reduction {red}, total weight {tw}" ,
             known := if g.data.any (!·.isFinite) then
               some "non-finite grad_output: the decomposition multiplies the whole scattered -1/0 tensor by it, so 0·∞ = NaN off the targets; eager writes only at the targets and leaves 0" else none }),
  bwd "nll_loss2d_backward" (do
    let c ← nat 1 3
    let (n, h, w') := (← nat 1 2, ← nat 1 3, ← nat 1 3)
    let x ← contTensor [n, c, h, w']
    let ign ← pick [-100, 0, 1]
    let t ← validTargets [n, h, w'] c
    let w ← maybe 0.5 ((·.map Float.abs) <$> contTensor [c])
    let red ← int 0 2
    let tw := nllTotalWeight t w ign
    let g ← tameTensor (if red == 0 then [n, h, w'] else [])
    return { decomp := one (nllLoss2dBackward g x t w red ign tw),
             torch := t1 (do Ops.nll_loss2d_backward (← toTorch g) (← toTorch x) (← toTorchInt t) (← optT w) red.toInt64 ign.toInt64 (← toTorch (Decomp.Core.sc tw))),
             model := none, inputs := s!"x : {x.shape}, t {t.data}, ignore {ign}, reduction {red}",
             known := if g.data.any (!·.isFinite) then
               some "non-finite grad_output: the decomposition multiplies the whole scattered -1/0 tensor by it, so 0·∞ = NaN off the targets; eager writes only at the targets and leaves 0" else none })
]

def m7Norms : List Case := [
  bwd "native_group_norm_backward" (do
    let grp ← nat 1 3
    let x ← spatialInput (← nat 0 2) (c := some (grp * (← nat 1 2)))
    let x := if x.shape.length < 2 then x.withShape (1 :: x.shape) else x
    let (n, c) := (x.shape.getD 0 0, x.shape.getD 1 0)
    let hw := numel (x.shape.drop 2)
    let w ← maybe 0.6 (contTensor [c])
    let b ← maybe 0.6 (contTensor [c])
    let g ← contTensor x.shape
    let leaves := [(x, true)] ++ (w.toList.map (·, true)) ++ (b.toList.map (·, true))
    let i := Int.ofNat
    let dec := do
      let xr ← x.reshape [i n, i grp, -1]
      let m ← Decomp.mean xr (some [2]) false
      let v ← Decomp.Core.var xr (some [2]) 0.0 false
      let rs := Decomp.Core.rsqrt (Decomp.Core.addS v 1e-5)
      let (dx, dg, db) ← groupNormBackward g x m rs w n c hw grp
      return [dx] ++ (if w.isSome then [dg] else []) ++ (if b.isSome then [db] else [])
    return { decomp := dec,
             torch := autograd leaves g fun ts => do
               let w' ← if w.isSome then some <$> nth ts 1 else pure none
               let b' ← if b.isSome then some <$> nth ts (if w.isSome then 2 else 1) else pure none
               let (y, _, _) ← Ops.native_group_norm (← nth ts 0) w' b' n.toInt64 c.toInt64 hw.toInt64 grp.toInt64 1e-5
               return y,
             model := none, inputs := s!"x : {x.shape}, groups {grp}", extra := 1e-10 * (numel x.shape).toFloat }),
  bwd "_fused_rms_norm_backward" (do
    let x ← contTensor (← shape)
    let r := x.shape.length
    let k ← nat 1 (max r 1)
    let ns := x.shape.drop (r - k)
    let w ← maybe 0.5 (contTensor ns)
    let eps ← pick [none, some 1e-6]
    let g ← contTensor x.shape
    let leaves := [(x, true)] ++ (w.toList.map (·, true))
    let inner : List Int := (List.range r).filter (· ≥ r - k) |>.map Int.ofNat
    let dec := do
      let ms ← Decomp.mean (← Decomp.Core.mul x x) (some inner) true
      let rs := Decomp.Core.rsqrt (Decomp.Core.addS ms (eps.getD 2.220446049250313e-16))
      let (dx, dw) ← fusedRmsNormBackward g x ns rs w
      return [dx] ++ dw.toList
    return { decomp := dec,
             torch := autograd leaves g fun ts => do
               let w' ← if w.isSome then some <$> nth ts 1 else pure none
               let (y, _) ← Ops.«_fused_rms_norm» (← nth ts 0) (ints (toInts ns)) w' eps
               return y,
             model := none, inputs := s!"x : {x.shape}, normalized_shape {ns}, eps {eps}",
             extra := 1e-10 * (numel x.shape).toFloat })
]

def reflBwdCase (k : Nat) (fwd : Tensor → Array Int64 → IO Tensor) (op : Tensor → Tensor → Array Int64 → IO Tensor) : Case :=
  bwd s!"reflection_pad{k}d_backward" do
    let x ← spatialInput k (maxS := if k == 3 then 4 else 6)
    let sp := x.shape.drop (x.shape.length - k)
    -- each pad below the size it reflects across, as the forward requires
    let pad ← (List.range (2 * k)).mapM fun j => do
      let n : Int := sp.getD (k - 1 - j / 2) 1
      int (-1) (n - 1)
    let torchOf := fun (g : T Float) => t1 (do op (← toTorch g) (← toTorch x) (ints pad))
    match NN.padMode true x k pad with
    | .error e => return failed e (t1 (do fwd (← toTorch x) (ints pad))) s!"x : {x.shape}, pad {pad}"
    | .ok y =>
      let g ← tameTensor y.shape
      return { decomp := one (reflectionPadBackward g x k pad), torch := torchOf g, model := none,
               inputs := s!"x : {x.shape}, pad {pad}", extra := sumScale g }

def m7Layers : List Case := [
  bwd "max_pool2d_with_indices_backward" (do
    let x ← spatialInput 2
    let (kk, st, pd, dl, ceil) ← poolGeom 2
    let torchOf := fun (g : T Float) (idx : T Int) => t1 (do
      Ops.max_pool2d_with_indices_backward (← toTorch g) (← toTorch x) (ints kk) (ints st) (ints pd) (ints dl) ceil (← toTorchInt idx))
    let inputs := s!"x : {x.shape}, kernel {kk}, stride {st}, pad {pd}, dilation {dl}, ceil {ceil}"
    match NN.maxPool x 2 kk st pd dl ceil with
    | .error e => return failed e (do let (_, i) ← Ops.max_pool2d_with_indices (← toTorch x) (ints kk) (ints st) (ints pd) (ints dl) ceil; return #[i]) inputs
    | .ok (y, idx) =>
      let g ← tameTensor y.shape
      let plane := numel (x.shape.drop (x.shape.length - 2))
      -- A window wholly inside the padding (possible with dilation > 1) reports
      -- an index past the plane. The decomposition's scatter_add refuses it;
      -- eager max_pool2d_with_indices_backward writes there, outside its
      -- result, and corrupts the heap (the process then aborts), so eager is
      -- not run on these inputs.
      if idx.data.any (fun v => v < 0.0 || v ≥ plane.toFloat) then
        return { decomp := one (maxPool2dWithIndicesBackward g x (tInt idx)), torch := pure #[], model := none, inputs,
                 known := some "a window wholly in the padding reports an index past the plane: the decomposition's scatter_add raises; eager writes outside its result (heap corruption), so it is not run" }
      return { decomp := one (maxPool2dWithIndicesBackward g x (tInt idx)), torch := torchOf g (tInt idx),
               model := none, inputs, extra := sumScale g }),
  reflBwdCase 1 Ops.reflection_pad1d Ops.reflection_pad1d_backward,
  reflBwdCase 2 Ops.reflection_pad2d Ops.reflection_pad2d_backward,
  reflBwdCase 3 Ops.reflection_pad3d Ops.reflection_pad3d_backward,
  bwd "unfold_backward" (do
    let x ← tameTensor (← shape 3)
    let d ← dim x.shape.length
    let sz ← int 0 3
    let st ← int 1 3
    let torchOf := fun (g : T Float) => t1 (do Ops.unfold_backward (← toTorch g) (ints (toInts x.shape)) d.toInt64 sz.toInt64 st.toInt64)
    match x.unfold d sz st with
    | .error e => return failed e (t1 (do Ops.unfold (← toTorch x) d.toInt64 sz.toInt64 st.toInt64)) s!"sizes {x.shape}, dim {d}, size {sz}, step {st}"
    | .ok y =>
      let g ← tameTensor y.shape
      return { decomp := one (unfoldBackward g x.shape d sz.toNat st.toNat), torch := torchOf g, model := none,
               inputs := s!"sizes {x.shape}, dim {d}, size {sz}, step {st}", extra := sumScale g,
               known := if x.shape.isEmpty && sz == 0 then
                 some "0-dim input, size 0: the gradient has shape [0], and squeeze_copy(grad, 0) keeps a size-0 axis, so the decomposition returns shape [0], not the input's 0-dim shape; eager returns a 0-dim 0"
                 else none }),
  bwd "col2im" (do
    let x ← spatialInput 2
    let (kk, st, pd, dl, _) ← poolGeom 2
    let st := if st.isEmpty then [1, 1] else st
    let out : List Int := (x.shape.drop (x.shape.length - 2)).map Int.ofNat
    let out ← if ← coin 0.05 then pure (out.map (· + 1)) else pure out
    match NN.im2col x kk dl pd st with
    | .error e => return failed e (t1 (do Ops.im2col (← toTorch x) (ints kk) (ints dl) (ints pd) (ints st))) s!"x : {x.shape}"
    | .ok cols =>
      let inp ← tameTensor cols.shape
      return { decomp := one (col2im inp out kk dl pd st),
               torch := t1 (do Ops.col2im (← toTorch inp) (ints out) (ints kk) (ints dl) (ints pd) (ints st)),
               model := none, inputs := s!"columns : {inp.shape}, output {out}, kernel {kk}, dilation {dl}, pad {pd}, stride {st}",
               extra := sumScale inp })
]


end M7

/-! ## Tier M8: backward kernels with no Python decomposition

Convolution's and upsampling's backwards are ATen kernels. Each is checked
against the derivative of the model's forward (`Kernel.vjp`: the Jacobian's
columns are the forward at unit tensors), and the model's own backward kernel
is checked against the same derivative. -/

section M8
open Kernel

/-- The model's kernel against the derivative: both raise, or close entries. -/
def compareDeriv (kernel deriv : Except String (List (T Float))) (inputs : String) (extra : Float) : Outcome :=
  match kernel, deriv with
  | .error _, .error _ => .bothRaise
  | .error e, .ok _ => .fail s!"model kernel raises \"{e}\", derivative returns; {inputs}"
  | .ok _, .error e => .fail s!"derivative raises \"{e}\", model kernel returns; {inputs}"
  | .ok ks, .ok ds => Id.run do
    if ks.length != ds.length then return .fail s!"model kernel gives {ks.length} tensors, derivative {ds.length}; {inputs}"
    let mut worst := 0.0
    for (a, b) in ks.zip ds do
      match compareT a b (extra := extra) with
      | .error e => return .fail s!"model kernel vs derivative: {e}; {inputs}"
      | .ok w => if w > worst then worst := w
    return .agree worst

structure KDraw where
  /-- The derivative of the model's forward, `Kernel.vjp`. -/
  deriv : Except String (List (T Float))
  /-- The model's backward kernel. -/
  kernel : Except String (List (T Float))
  /-- libtorch's backward kernel. -/
  torch : IO (Array Tensor)
  inputs : String
  extra : Float := 0.0

/-- libtorch's kernel against the derivative, then the model's kernel against it. -/
def kernelCase (name : String) (draw : M KDraw) : Case :=
  ⟨name, "kernel", do
    let r ← draw
    match ← compareList r.deriv r.torch r.inputs (extra := r.extra) with
    | .agree w =>
      match compareDeriv r.kernel r.deriv r.inputs r.extra with
      | .agree w' => return .agree (max w w')
      | o => return o
    | .bothRaise =>
      return match r.kernel with
        | .error _ => .bothRaise
        | .ok _ => .fail s!"model kernel returns where the forward raises; {r.inputs}"
    | o => return o⟩

/-- A convolution backward with `k` spatial axes: grad_input, grad_weight and
grad_bias, libtorch's through autograd (which calls `convolution_backward`). -/
def convBwdCase (name : String) (k : Nat) (transposed : Bool)
    (op : Tensor → Tensor → Option Tensor → Array Int64 → Array Int64 → Array Int64 → Array Int64 → Int64 → IO Tensor) : Case :=
  kernelCase name do
    -- most random geometries have a kernel wider than the padded input; redraw
    -- up to 8 times for one the forward accepts, keeping one draw in ten as drawn
    let keepBad ← coin 0.1
    let mut drawn := none
    for _ in [0:8] do
      if drawn.isNone then
        let g ← nat 1 2
        let cin := g * (← nat 1 2)
        let coutG ← nat 1 2
        let x ← spatialInput k (maxS := if k == 3 then 4 else 6) (c := some cin)
        let K ← (List.range k).mapM fun _ => nat 1 3
        let w ← contTensor (if transposed then cin :: coutG :: K else (g * coutG) :: (cin / g) :: K)
        let b ← contTensor [g * coutG]
        let st ← ks k 1 2
        let pd ← ks k 0 2
        let dl ← ks k 1 2
        let op' ← if transposed then (List.range k).mapM fun a => do
            let s := st.getD a 1; let d := dl.getD a 1
            if ← coin 0.05 then pure (max s d) else int 0 (max s d - 1)
          else pure (List.replicate k 0)
        let ok := (NN.convolution x w (some b) st pd dl transposed op' (Int.ofNat g)).toBool
        if ok || keepBad then drawn := some (g, x, w, b, st, pd, dl, op')
    let (g, x, w, b, st, pd, dl, op') ← match drawn with
      | some d => pure d
      | none => do
        let x ← spatialInput k (c := some 1)
        let w ← contTensor (if transposed then [1, 1] ++ List.replicate k 1 else [1, 1] ++ List.replicate k 1)
        pure (1, x, w, ⟨[1], #[0.5]⟩, List.replicate k 1, List.replicate k 0, List.replicate k 1, List.replicate k 0)
    let gi := Int.ofNat g
    let inputs := s!"x : {x.shape}, w : {w.shape}, stride {st}, pad {pd}, dilation {dl}, out_pad {op'}, groups {g}"
    let torch := fun (go : T Float) => autograd [(x, true), (w, true), (b, true)] go fun ts => do
      op (← nth ts 0) (← nth ts 1) (some (← nth ts 2)) (ints st) (ints pd) (ints dl) (ints op') gi.toInt64
    match NN.convolution x w (some b) st pd dl transposed op' gi with
    | .error e => return { deriv := .error e, kernel := .error e, torch := torch ⟨[1], #[1.0]⟩, inputs }
    | .ok y =>
      let go ← contTensor y.shape
      return { deriv := three (convolutionDerivative go x w st pd dl transposed op' gi),
               kernel := three (convolutionBackward go x w st pd dl transposed op' gi),
               torch := torch go, inputs := s!"g : {go.shape}, {inputs}",
               extra := prodScale go w + prodScale go x + sumScale go }

/-- An upsampling backward: libtorch's kernel called directly. -/
def upBwdCase (name : String) (k : Nat) (linear : Bool)
    (op : Tensor → Array Int64 → Array Int64 → Bool → IO Tensor) : Case :=
  kernelCase name do
    let x ← spatialInput k (maxS := if k == 3 then 4 else 6)
    let x := if x.shape.length == k + 1 then x.withShape (1 :: x.shape) else x
    let o ← ks k 1 (if k == 3 then 7 else 13)
    let ac ← if linear then coin 0.5 else pure false
    let inSize := toInts x.shape
    let fwd := fun (x : T Float) => if linear then NN.upsampleLinear x k o ac else NN.upsampleNearest x k o
    let inputs := s!"input_size {x.shape}, out {o}{if linear then s!", align_corners {ac}" else ""}"
    match fwd x with
    | .error e => return { deriv := .error e, kernel := .error e, torch := t1 (do op (← toTorch x) (ints o) (ints inSize) ac), inputs }
    | .ok y =>
      let go ← contTensor y.shape
      return { deriv := one (upsampleDerivative fwd go inSize),
               kernel := one (if linear then upsampleLinearBackward go k o inSize ac else upsampleNearestBackward go k o inSize),
               torch := t1 (do op (← toTorch go) (ints o) (ints inSize) ac), inputs,
               extra := sumScale go }

def m8Kernels : List Case := [
  convBwdCase "conv1d backward" 1 false fun x w b s p d _ g => Ops.conv1d x w b s p d g,
  convBwdCase "conv2d backward" 2 false fun x w b s p d _ g => Ops.conv2d x w b s p d g,
  convBwdCase "conv3d backward" 3 false fun x w b s p d _ g => Ops.conv3d x w b s p d g,
  convBwdCase "conv_transpose1d backward" 1 true fun x w b s p d o g => Ops.conv_transpose1d x w b s p o g d,
  convBwdCase "conv_transpose2d backward" 2 true fun x w b s p d o g => Ops.conv_transpose2d x w b s p o g d,
  convBwdCase "conv_transpose3d backward" 3 true fun x w b s p d o g => Ops.conv_transpose3d x w b s p o g d,
  upBwdCase "upsample_nearest1d_backward" 1 false fun g o i _ => Ops.upsample_nearest1d_backward g o i none,
  upBwdCase "upsample_nearest2d_backward" 2 false fun g o i _ => Ops.upsample_nearest2d_backward g o i none none,
  upBwdCase "upsample_nearest3d_backward" 3 false fun g o i _ => Ops.upsample_nearest3d_backward g o i none none none,
  upBwdCase "upsample_linear1d_backward" 1 true fun g o i ac => Ops.upsample_linear1d_backward g o i ac none,
  upBwdCase "upsample_bilinear2d_backward" 2 true fun g o i ac => Ops.upsample_bilinear2d_backward g o i ac none none,
  upBwdCase "upsample_trilinear3d_backward" 3 true fun g o i ac => Ops.upsample_trilinear3d_backward g o i ac none none none,
  -- the 3-d forwards the backwards differentiate
  ⟨"upsample_nearest3d", "nn", do
    let x ← spatialInput 3 (maxS := 4)
    let x := if x.shape.length == 4 then x.withShape (1 :: x.shape) else x
    let o ← ks 3 1 7
    compare (NN.upsampleNearest x 3 o) (do Ops.upsample_nearest3d (← toTorch x) (ints o) none none none) s!"x : {x.shape}, out {o}"⟩,
  ⟨"upsample_trilinear3d", "nn", do
    let x ← spatialInput 3 (maxS := 4)
    let x := if x.shape.length == 4 then x.withShape (1 :: x.shape) else x
    let o ← ks 3 1 7
    let ac ← coin 0.5
    compare (NN.upsampleLinear x 3 o ac) (do Ops.upsample_trilinear3d (← toTorch x) (ints o) ac none none none)
      s!"x : {x.shape}, out {o}, align_corners {ac}" (extra := 1e-14)⟩
]

end M8

def allCases : List Case := elementwise ++ shapeOps ++ factories ++ m2Reductions ++ m2Indexing ++
  m3Cases ++ m3Conv ++ m3Resample ++ m3Losses ++ m4Products ++ m4Factor ++
  m5Activations ++ m5Pointwise ++ m5Reductions ++ m5Products ++ m5Losses ++ m5Norms ++ m5Shape ++
  m6Activations ++ m6Losses ++ m6Views ++ m6Norms ++
  m7Activations ++ m7Losses ++ m7Norms ++ m7Layers ++
  m8Kernels

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 40
  -- an optional second argument keeps only the cases of that group
  let allCases := match args[1]? with
    | some grp => allCases.filter fun (c : Case) => c.group == grp || c.name == grp
    | none => allCases
  IO.println s!"aten-model-check: {allCases.length} operations, {seeds} seeds each, rtol {sci rtol}, atol {sci atol}"
  let mut failures : Array (String × String) := #[]
  let mut knowns : Array (String × String) := #[]
  let mut groupStats : List (String × Nat × Nat) := []
  for c in allCases do
    let mut agreed := 0
    let mut raised := 0
    let mut worst := 0.0
    let mut firstFail : Option String := none
    let mut known := 0
    let mut knownWhat : Option String := none
    for s in [0:seeds] do
      let g := mkStdGen (s * 7919 + c.name.hash.toNat % 100000)
      let (o, _) ← c.run.run g
      match o with
      | .agree w => agreed := agreed + 1; if w > worst then worst := w
      | .bothRaise => raised := raised + 1
      | .fail m => if firstFail.isNone then firstFail := some s!"seed {s}: {m}"
      | .known w => known := known + 1; if knownWhat.isNone then knownWhat := some w
    let failed := seeds - agreed - raised - known
    let status := if failed == 0 then "ok  " else "FAIL"
    IO.println s!"{status} {c.group.pushn ' ' (12 - c.group.length)} {c.name.pushn ' ' (26 - min 26 c.name.length)} agree {agreed}, both raise {raised}{if known > 0 then s!", known divergence {known}" else ""}, max rel err {sci worst}"
    if let some w := knownWhat then if c.group == "decomp" || c.group == "backward" then knowns := knowns.push (c.name, w)
    if let some m := firstFail then failures := failures.push (c.name, m)
    groupStats := groupStats ++ [(c.group, if failed == 0 then 1 else 0, 1)]
  IO.println ""
  for g in ["elementwise", "shape", "factory", "reduction", "indexing", "view", "nn", "loss", "linalg", "decomp", "decomp≡model", "backward", "kernel"] do
    let rows := groupStats.filter (·.1 == g)
    IO.println s!"{g}: {(rows.map (·.2.1)).foldl (· + ·) 0} of {rows.length} operations agree with libtorch"
  if !knowns.isEmpty then
    IO.println s!"\nKnown divergences of PyTorch's decompositions (seen in this run):"
    for (n, w) in knowns do IO.println s!"  {n}: {w}"
  if failures.isEmpty then
    IO.println "all operations agree"
    return 0
  IO.println s!"\n{failures.size} operations disagree:"
  for (n, m) in failures do IO.println s!"  {n}: {m}"
  return 1
