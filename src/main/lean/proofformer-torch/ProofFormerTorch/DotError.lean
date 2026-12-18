import ProofFormerTorch.Lowered

/-!
# Rounding error of the weighted inner product (the paper's exercise 9)

The continuous block computes `∫ f g` as `⟨a, b⟩_W = Σ_{j,k} a_j W_jk b_k`.
Every `a_j`, `b_k` is a double, so the exact value of that sum, with the exact
`W_jk = ½(I_{j+k} + I_{|j-k|})` (rational, `I_m = 2/(1-m²)` for even `m`), is a
rational number Lean can compute without rounding. This module compares it with
two double-precision evaluations:

* `CFun.dot`, ProofFormer's own loop (`Σ_j Σ_k (a_j · Ŵ_jk) · b_k`, left to right);
* libtorch, `a · (Ŵ b)` as two BLAS calls, whose summation order is its own;

where `Ŵ_jk` is `chebWeight` in `Float`: one division and one addition from
integers, so `|Ŵ_jk - W_jk| ≤ γ₂ |W_jk|`.

**The bound.** With `u = 2⁻⁵³` and `γ_m = m u / (1 - m u)` (Higham, *Accuracy
and Stability of Numerical Algorithms*, §3.1), and the rule that errors of
`γ_p` and `γ_q` compose to at most `γ_{p+q}`:

* `CFun.dot` sums `n` rows of `n` terms. Each term `(a_j Ŵ_jk) b_k` has two
  products (`γ₂`) and `Ŵ` (`γ₂`); a row sum of `n` terms adds `γ_{n-1}`, and the
  sum of the `n` row sums another `γ_{n-1}`.
* torch's `a · (Ŵ b)`: each entry of `Ŵ b` is one product (`γ₁`) and a sum of `n`
  (`γ_{n-1}`, in any order); the dot product with `a` is the same again; and `Ŵ`
  adds `γ₂`.

Both come to

  `|computed - ⟨a, b⟩_W| ≤ γ_{2n+2} · Σ_{j,k} |a_j| |W_jk| |b_k|`.

The bound is relative to `Σ |a||W||b|`, not to `|⟨a, b⟩_W|`: when the integral
cancels, the relative error can be as large as `γ_{2n+2}` times the condition
number `Σ |a||W||b| / |⟨a, b⟩_W|`.

This is measurement plus the textbook argument, not a Lean proof: core Lean's
`Float` is opaque to proofs (it has a bit-level model, `Float.Model`, but no
rounding lemmas yet).
-/

namespace ProofFormer.TorchBackend.DotError

open ProofFormer ProofFormer.TensorSuite TorchProof

/-- The exact rational value of a finite double. -/
def Float.toRatExact (x : Float) : Rat :=
  let b := x.toBits
  let sign := b >>> 63
  let e := ((b >>> 52) &&& 0x7FF).toNat
  let m := (b &&& 0xFFFFFFFFFFFFF).toNat
  let (mant, ex) : Nat × Int := if e == 0 then (m, -1074) else (m + 2 ^ 52, (e : Int) - 1075)
  let mag : Rat :=
    if ex ≥ 0 then ((mant * 2 ^ ex.toNat : Nat) : Rat) else mkRat mant (2 ^ (-ex).toNat)
  if sign == 1 then -mag else mag

/-- `|x|`, for `Rat`. -/
def ratAbs (x : Rat) : Rat := if x < 0 then -x else x

def u : Float := Float.pow 2 (-53)

/-- `γ_m = m u / (1 - m u)`. -/
def gamma (m : Nat) : Float := m.toFloat * u / (1 - m.toFloat * u)

/-- The exact `⟨a, b⟩_W` and the exact `Σ |a| |W| |b|`. -/
def exact {n : Nat} (a b : Vec n Float) : Rat × Rat := Id.run do
  let ar := a.toList.toArray.map Float.toRatExact
  let br := b.toList.toArray.map Float.toRatExact
  let mut s : Rat := 0
  let mut sAbs : Rat := 0
  for j in [0:n] do
    for k in [0:n] do
      let w : Rat := chebWeight j k
      s := s + ar[j]! * w * br[k]!
      sAbs := sAbs + ratAbs ar[j]! * ratAbs w * ratAbs br[k]!
  return (s, sAbs)

/-- `⟨a, b⟩_W` on libtorch: `a · (Ŵ b)`. -/
def torchDot {n : Nat} (a b : Vec n Float) : IO Float := do
  let w ← Tensor.ofFloatArray ⟨(Dense.toList [n, n] (CSeq.weightMat n)).toArray⟩ #[n.toUInt64, n.toUInt64]
  let at' ← Tensor.ofFloatArray ⟨a.toList.toArray⟩ #[n.toUInt64]
  let bt ← Tensor.ofFloatArray ⟨b.toList.toArray⟩ #[n.toUInt64]
  item (← Ops.dot at' (← Ops.mv w bt))

/-- One measurement: errors of `CFun.dot` and of torch, in units of
`u · Σ |a||W||b|`, and the bound's constant `2n + 2` in the same units. -/
structure Sample where
  lean : Float
  torch : Float
  /-- `|⟨a, b⟩_W|` relative to `Σ |a||W||b|`: small means cancellation. -/
  ratio : Float
  deriving Repr, Inhabited

/-- The relative error `|computed - exact| / |exact|` of the two evaluations. -/
def Sample.relative (r : Sample) : Float × Float := (r.lean * u / r.ratio, r.torch * u / r.ratio)

/-- A rational as a double: exact for doubles that are not subnormal, and
close enough elsewhere for the error ratios here. -/
def ratToFloat (q : Rat) : Float := Float.ofInt q.num / Float.ofNat q.den

def measure {n : Nat} (a b : Vec n Float) : IO Sample := do
  let (s, sAbs) := exact a b
  let lean := CFun.dot (⟨a⟩ : CFun n Float) ⟨b⟩
  let tch ← torchDot a b
  let unit := u * ratToFloat sAbs
  let err (x : Float) : Float := ratToFloat (ratAbs (Float.toRatExact x - s)) / unit
  return { lean := err lean, torch := err tch, ratio := Float.abs (ratToFloat s) / ratToFloat sAbs }

/-- Random coefficient vectors that decay like a smooth function's:
`a_j = r_j / (1 + j)²` with `r_j` uniform in `[-1, 1)`. -/
def smoothVec (g : Rng) (n : Nat) : Vec n Float × Rng :=
  let (xs, g) := g.floats n
  (Vec.ofFn fun j => xs.getD j.val 0 / Float.pow (1 + j.val.toFloat) 2, g)

/-- The worst errors over `seeds` random pairs of width `n`, in units of
`u · Σ |a||W||b|`: `(CFun.dot, torch)`. -/
def worst (n seeds : Nat) : IO (Float × Float) := do
  let mut l : Float := 0
  let mut t : Float := 0
  for s in [0:seeds] do
    let g : Rng := ⟨s.toUInt64 * 104729 + n.toUInt64⟩
    let (a, g) := smoothVec g n
    let (b, _) := smoothVec g n
    let r ← measure a b
    l := max l r.lean
    t := max t r.torch
  return (l, t)

/-- A pair whose integral nearly cancels: `b` is `c` with its `W`-projection on
`a` removed, in floating point, so `⟨a, b⟩_W` is a few roundings away from 0. -/
def cancelling (n : Nat) (seed : Nat) : Vec n Float × Vec n Float :=
  let g : Rng := ⟨seed.toUInt64 + 7⟩
  let (a, g) := smoothVec g n
  let (c, _) := smoothVec g n
  let dot (x y : Vec n Float) := CFun.dot (⟨x⟩ : CFun n Float) ⟨y⟩
  let t := dot a c / dot a a
  (a, Vec.ofFn fun j => c.get j - t * a.get j)

end ProofFormer.TorchBackend.DotError
