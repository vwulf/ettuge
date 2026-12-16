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

`aten-model-check [seeds]` runs each case for `seeds` seeds (default 40) and exits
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

def close (a b : Float) : Bool :=
  (a.isNaN && b.isNaN) || a == b || (a - b).abs ≤ atol + rtol * b.abs

def err (a b : Float) : Float :=
  if (a.isNaN && b.isNaN) || a == b then 0.0 else (a - b).abs / (b.abs + 1e-300)

def compareT (m t : T Float) (at_ : List Nat → String := fun _ => "") : Except String Float := do
  if m.shape != t.shape then throw s!"shape: model {m.shape}, torch {t.shape}"
  if m.data.size != t.data.size then throw s!"size: model {m.data.size}, torch {t.data.size}"
  let mut worst := 0.0
  for k in [0:m.data.size] do
    let a := m.data[k]!
    let b := t.data[k]!
    if !close a b then
      let i := unravel m.shape k
      throw s!"entry {i}{at_ i}: model {a} ({a.toBits}), torch {b} ({b.toBits})"
    let e := err a b
    if e > worst then worst := e
  return worst

/-- libtorch's messages carry a C++ backtrace after the first line. -/
def firstLine (e : IO.Error) : String := ((toString e).splitOn "\n").headD ""

def compareList (model : Except String (List (T Float))) (torch : IO (Array Tensor)) (inputs : String)
    (at_ : List Nat → String := fun _ => "") : IO Outcome := do
  let tr ← torch.toBaseIO
  match model, tr with
  | .error _, .error _ => return .bothRaise
  | .error e, .ok _ => return .fail s!"model raises \"{e}\", torch returns; {inputs}"
  | .ok _, .error e => return .fail s!"torch raises \"{firstLine e}\", model returns; {inputs}"
  | .ok ms, .ok ts =>
    if ms.length != ts.size then return .fail s!"model gives {ms.length} tensors, torch {ts.size}; {inputs}"
    let mut worst := 0.0
    for (m, t) in ms.zip ts.toList do
      match compareT m (← ofTorch t) at_ with
      | .error e => return .fail s!"{e}; {inputs}"
      | .ok w => if w > worst then worst := w
    return .agree worst

def compare (model : Except String (T Float)) (torch : IO Tensor) (inputs : String)
    (at_ : List Nat → String := fun _ => "") : IO Outcome :=
  compareList (model.map ([·])) (do return #[← torch]) inputs at_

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
    (maxRank := 4) : Case :=
  ⟨name, "shape", do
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
    let st ← int (-5) 4
    let len ← int (-1) 4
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

def allCases : List Case := elementwise ++ shapeOps ++ factories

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
  for g in ["elementwise", "shape", "factory"] do
    let rows := groupStats.filter (·.1 == g)
    IO.println s!"{g}: {(rows.map (·.2.1)).foldl (· + ·) 0} of {rows.length} operations agree with libtorch"
  if failures.isEmpty then
    IO.println "all operations agree"
    return 0
  IO.println s!"\n{failures.size} operations disagree:"
  for (n, m) in failures do IO.println s!"  {n}: {m}"
  return 1
