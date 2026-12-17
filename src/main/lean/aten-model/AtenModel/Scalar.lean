/-!
# Scalar functions, as libtorch computes them

The elementwise operations apply these to each entry. Most are one libm call,
and Lean's `Float` already has those (`Float.sin` is C's `sin`). The rest are
written out here, following the formula ATen's CPU kernels use, because the
point of the model is to say *which* formula: rounding modes, signs of zero,
what NaN does, and which branch a piecewise function takes.

- `fmod`, `erf`, `erfc`, `expm1` and `log1p` are not in Lean's `Float`, so they
  are implemented here from their definitions: `fmod` exactly, the others to a
  few units in the last place.
- `roundEven`: `torch.round` rounds halves to even (C's `nearbyint`), unlike
  `Float.round`, which rounds them away from zero.
- `remainder` and `divFloor` are Python's `%` and `//`, built on `fmod` the way
  ATen builds them.
- `sign` of NaN is 0, and `clamp` gives NaN when the input or a bound is NaN.

All of these are `Float → Float` (IEEE double). Their real-valued meaning (that
`erf` approximates the error function, say) is not proved here; the
differential tests check them against libtorch.
-/

namespace AtenModel.Scalar

def nan : Float := 0.0 / 0.0
def inf : Float := 1.0 / 0.0
def pi : Float := 3.14159265358979323846
/-- The largest finite double. -/
def maxFinite : Float := Float.ofBits 0x7FEFFFFFFFFFFFFF

def bool (b : Bool) : Float := if b then 1.0 else 0.0
def truthy (x : Float) : Bool := x != 0.0

/-- The sign bit (true for `-0.0` and negative NaNs too). -/
def signbit (x : Float) : Bool := x.toBits >>> 63 == 1

def copysign (x y : Float) : Float :=
  Float.ofBits ((x.toBits &&& 0x7FFFFFFFFFFFFFFF) ||| (y.toBits &&& 0x8000000000000000))

/-- Round toward zero. -/
def trunc (x : Float) : Float := if x < 0.0 then x.ceil else x.floor

/-- Round to the nearest integer, halves to even (C's `nearbyint`). -/
def roundEven (x : Float) : Float :=
  let r := x.round  -- halves away from zero
  if (r - x).abs == 0.5 then 2.0 * (x / 2.0).round else r

/-- C's `fmod`: `x - n * y` for `n` = `x / y` rounded toward zero, computed
exactly. Each step subtracts the largest `y · 2ᵏ` that fits; by Sterbenz's
lemma the subtraction is exact, and the remainder at least halves, so a double
needs at most about 2100 steps. -/
def fmod (x y : Float) : Float :=
  if x.isNaN || y.isNaN || x.isInf || y == 0.0 then nan
  else if y.isInf || x == 0.0 then x
  else
    let b := y.abs
    let eb := b.frExp.2
    let rec go : Nat → Float → Float
      | 0, r => r
      | fuel + 1, r =>
        if r < b then r
        else
          let k := r.frExp.2 - eb
          let s := b.scaleB k
          let s := if s > r then b.scaleB (k - 1) else s
          go fuel (r - s)
    let r := go 2200 x.abs
    if x < 0.0 then -r else r

/-- `torch.remainder`: the remainder with the sign of the divisor (Python's `%`). -/
def remainder (x y : Float) : Float :=
  let m := fmod x y
  if m != 0.0 && ((y < 0.0) != (m < 0.0)) then m + y else m

/-- `torch.div(rounding_mode="floor")`, ATen's `div_floor_floating` (Python's `//`). -/
def divFloor (x y : Float) : Float :=
  if y == 0.0 then x / y
  else
    let m := fmod x y
    let d := (x - m) / y
    let d := if m != 0.0 && ((y < 0.0) != (m < 0.0)) then d - 1.0 else d
    if d != 0.0 then
      let f := d.floor
      if d - f > 0.5 then f + 1.0 else f
    else copysign 0.0 (x / y)

def divTrunc (x y : Float) : Float := trunc (x / y)

/-- `exp x - 1` without cancellation near 0 (Kahan's trick: the rounding error
of `exp` cancels between `u - 1` and `log u`). -/
def expm1 (x : Float) : Float :=
  let u := x.exp
  if u == 1.0 then x
  else if u.isInf then u
  else
    let um := u - 1.0
    if um == -1.0 then -1.0 else um * x / u.log

/-- `log (1 + x)` without cancellation near 0 (the same trick). -/
def log1p (x : Float) : Float :=
  let u := 1.0 + x
  if u == 1.0 then x
  else if u.isInf then u.log  -- ∞ for +∞, NaN for -∞
  else u.log * x / (u - 1.0)

/-- The error function, from the series
`erf x = 2/√π · e^(-x²) · Σₙ 2ⁿ x^(2n+1) / (1·3·…·(2n+1))`, whose terms are all
positive, so nothing cancels. Past |x| = 6, erf rounds to ±1. -/
def erf (x : Float) : Float :=
  if x.isNaN then x
  else if x.abs ≥ 6.0 then copysign 1.0 x
  else
    let a := x.abs
    let x2 := a * a
    let rec go : Nat → Nat → Float → Float → Float
      | 0, _, _, s => s
      | fuel + 1, n, t, s =>
        let t := t * 2.0 * x2 / (2 * n + 1).toFloat
        if t ≤ s * 1e-17 then s else go fuel (n + 1) t (s + t)
    copysign (2.0 / pi.sqrt * (-x2).exp * go 400 1 a a) x

/-- `erfc x = 1 - erf x`, from the continued fraction
`e^(-x²)/√π · 1/(x + (1/2)/(x + 1/(x + (3/2)/(x + …))))` for x ≥ 2, where
`1 - erf x` would cancel. Evaluated by the modified Lentz method. -/
def erfc (x : Float) : Float :=
  if x.isNaN then x
  else if x < 2.0 then
    if x < -6.0 then 2.0 else 1.0 - erf x
  else if x > 27.3 then 0.0
  else
    let tiny := 1e-300
    -- f = x + a₁/(x + a₂/(x + …)), aₙ = n/2
    let rec go : Nat → Nat → Float → Float → Float → Float
      | 0, _, f, _, _ => f
      | fuel + 1, n, f, c, d =>
        let a := n.toFloat / 2.0
        let d := x + a * d
        let d := if d.abs < tiny then tiny else d
        let c := x + a / c
        let c := if c.abs < tiny then tiny else c
        let d := 1.0 / d
        let δ := c * d
        let f := f * δ
        if (δ - 1.0).abs < 1e-17 then f else go fuel (n + 1) f c d
    let f := go 500 1 x x 0.0
    (-x * x).exp / pi.sqrt / f

/-- `torch.sign`: `(0 < x) - (x < 0)`, so NaN gives 0. -/
def sign (x : Float) : Float := bool (0.0 < x) - bool (x < 0.0)

def maximum (x y : Float) : Float := if x.isNaN || y.isNaN then nan else if x < y then y else x
def minimum (x y : Float) : Float := if x.isNaN || y.isNaN then nan else if y < x then y else x
/-- `fmax`/`fmin` ignore a NaN argument. -/
def fmax (x y : Float) : Float := if x.isNaN then y else if y.isNaN then x else if x < y then y else x
def fmin (x y : Float) : Float := if x.isNaN then y else if y.isNaN then x else if y < x then y else x

/-- `torch.clamp`: `minimum (maximum x lo) hi`. A NaN in `x` or in either bound
gives NaN, and with `lo > hi` the result is `hi`. -/
def clamp (lo hi x : Float) : Float := minimum (maximum x lo) hi

def sigmoid (x : Float) : Float := 1.0 / (1.0 + (-x).exp)
def relu (x : Float) : Float := if x.isNaN then x else if x > 0.0 then x else 0.0
def leakyRelu (slope x : Float) : Float := if x > 0.0 then x else x * slope
def hardtanh (lo hi x : Float) : Float := clamp lo hi x
def elu (alpha x : Float) : Float := if x > 0.0 then x else alpha * expm1 x
def silu (x : Float) : Float := x / (1.0 + (-x).exp)
def softplus (beta threshold x : Float) : Float :=
  if x * beta > threshold then x else log1p (x * beta).exp / beta
def mish (x : Float) : Float := x * (log1p x.exp).tanh
def hardsigmoid (x : Float) : Float := clamp 0.0 6.0 (x + 3.0) / 6.0
def hardswish (x : Float) : Float := x * clamp 0.0 6.0 (x + 3.0) / 6.0
def geluErf (x : Float) : Float := x * 0.5 * (1.0 + erf (x * 0.70710678118654752440))
def geluTanh (x : Float) : Float :=
  let k := 0.79788456080286535588  -- √(2/π)
  0.5 * x * (1.0 + (k * (x + 0.044715 * x * x * x)).tanh)
def logit (x : Float) : Float := (x / (1.0 - x)).log
def sinc (x : Float) : Float := if x == 0.0 then 1.0 else let y := pi * x; y.sin / y
def frac (x : Float) : Float := x - trunc x
def rsqrt (x : Float) : Float := 1.0 / x.sqrt

/-- `torch.pow(x, e)` for a scalar exponent: ATen replaces a few exponents by
cheaper exact operations before falling back to `pow`. -/
def powScalar (x e : Float) : Float :=
  if e == 2.0 then x * x
  else if e == 3.0 then x * x * x
  else if e == 0.5 then x.sqrt
  else if e == -0.5 then rsqrt x
  else if e == -1.0 then 1.0 / x
  else if e == -2.0 then 1.0 / (x * x)
  else x ^ e

def heaviside (x v : Float) : Float := if x == 0.0 then v else bool (x > 0.0)

def xlogy (x y : Float) : Float :=
  if y.isNaN then nan else if x == 0.0 then 0.0 else x * y.log

def logaddexp (x y : Float) : Float :=
  if x.isInf && x == y then x
  else
    let m := maximum x y
    m + log1p (-(x - y).abs).exp

def hypot (x y : Float) : Float :=
  let a := x.abs
  let b := y.abs
  if a.isInf || b.isInf then inf
  else if a.isNaN || b.isNaN then nan
  else
    let m := if a < b then b else a
    let n := if a < b then a else b
    if m == 0.0 then 0.0 else let r := n / m; m * (1.0 + r * r).sqrt

/-- The next double after `x` toward `y`. -/
def nextafter (x y : Float) : Float :=
  if x.isNaN || y.isNaN then nan
  else if x == y then y
  else if x == 0.0 then copysign (Float.ofBits 1) y
  else
    let b := x.toBits
    -- moving away from zero increases the magnitude bits
    if (x < y) == (x > 0.0) then Float.ofBits (b + 1) else Float.ofBits (b - 1)

/-- `torch.lerp`: two formulas, so that the endpoints come out exact. -/
def lerp (a b w : Float) : Float :=
  if w.abs < 0.5 then a + w * (b - a) else b - (b - a) * (1.0 - w)

def nanToNum (nanv posv negv x : Float) : Float :=
  if x.isNaN then nanv else if x.isInf then (if x > 0.0 then posv else negv) else x

def deg2rad (x : Float) : Float := x * (pi / 180.0)
def rad2deg (x : Float) : Float := x * (180.0 / pi)

end AtenModel.Scalar
