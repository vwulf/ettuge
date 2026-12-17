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

Tier M1 (elementwise, shape, factories), tier M2 (reductions, indexing, views)
and tier M3 (softmax, norms, convolution, pooling, resampling, losses) are all here. `aten-model-check [seeds]` runs each case for `seeds` seeds (default 40) and exits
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

/-- `w` in scientific notation, two significant digits. -/
def sci (w : Float) : String :=
  if w == 0.0 then "0"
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

def allCases : List Case := elementwise ++ shapeOps ++ factories ++ m2Reductions ++ m2Indexing ++
  m3Cases ++ m3Conv ++ m3Resample ++ m3Losses

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 40
  IO.println s!"aten-model-check: {allCases.length} operations, {seeds} seeds each, rtol {sci rtol}, atol {sci atol}"
  let mut failures : Array (String × String) := #[]
  let mut groupStats : List (String × Nat × Nat) := []
  for c in allCases do
    let mut agreed := 0
    let mut raised := 0
    let mut worst := 0.0
    let mut firstFail : Option String := none
    for s in [0:seeds] do
      let g := mkStdGen (s * 7919 + c.name.hash.toNat % 100000)
      let (o, _) ← c.run.run g
      match o with
      | .agree w => agreed := agreed + 1; if w > worst then worst := w
      | .bothRaise => raised := raised + 1
      | .fail m => if firstFail.isNone then firstFail := some s!"seed {s}: {m}"
    let failed := seeds - agreed - raised
    let status := if failed == 0 then "ok  " else "FAIL"
    IO.println s!"{status} {c.group.pushn ' ' (12 - c.group.length)} {c.name.pushn ' ' (26 - min 26 c.name.length)} agree {agreed}, both raise {raised}, max rel err {sci worst}"
    if let some m := firstFail then failures := failures.push (c.name, m)
    groupStats := groupStats ++ [(c.group, if failed == 0 then 1 else 0, 1)]
  IO.println ""
  for g in ["elementwise", "shape", "factory", "reduction", "indexing", "view", "nn", "loss"] do
    let rows := groupStats.filter (·.1 == g)
    IO.println s!"{g}: {(rows.map (·.2.1)).foldl (· + ·) 0} of {rows.length} operations agree with libtorch"
  if failures.isEmpty then
    IO.println "all operations agree"
    return 0
  IO.println s!"\n{failures.size} operations disagree:"
  for (n, m) in failures do IO.println s!"  {n}: {m}"
  return 1
