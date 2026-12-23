import TileProof.DSL

/-!
# The encoder's kernels

What a BERT-style encoder (lmproof's A5) needs beyond `Kernels.linear`,
`Decoder` and `Examples.layerNorm`, written with `tile_kernel`:

* `addRow`: a bias row added to every row of a matrix.
* `gelu`: the exact (erf) GELU, `x/2 · (1 + erf(x/√2))`. The IR has no `erf`
  and no select, so the kernel computes both of lmproof's formulas on every
  entry and blends them with 0/1 masks: the Maclaurin series of `erf` on
  `z = x/√2` clamped to `[-lim, lim]`, and the continued fraction of `erfc` on
  `|z|` clamped below at `lim` (`lim = 1.5`). A mask is
  `min 1 (relu t · big)` with `big = 1e300`: `0` for `t ≤ 0` and `1` for any
  `t ≥ 1e-300`. Clamping keeps the branch that is thrown away finite, so the
  blend never meets `0 · ∞`. Below `z = -lim` the factor `1 + erf z` is
  `erfc |z|` itself, with no cancellation.

Bidirectional attention needs no kernel of its own: it is
`Decoder.causalAttention` with an all-zero mask.
-/

namespace TileProof.Encoder

open TileProof

/-- `out = x + b`, the row `b` added to every row. -/
tile_kernel addRow [BM BN] (x : [N, M]) (b : [1, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := x[r +: BM, c +: BN] + b[0 +: 1, c +: BN]

/-- The erf GELU, elementwise. Scalars: `invSqrt2 = 1/√2`, `lim = 1.5`,
`big = 1e300`, `twoInvSqrtPi = 2/√π`, `sqrtPi = √π`. 79 series terms and 200
continued-fraction levels, as lmproof's `Bert.erf` and `Bert.erfcLarge`. -/
tile_kernel gelu [BM BN] (x : [N, F]) (out : [N, F]) (invSqrt2 : Float) (lim : Float) (big : Float)
    (twoInvSqrtPi : Float) (sqrtPi : Float) where
  grid (cdiv N BM, cdiv F BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let xb := x[r +: BM, c +: BN]
  let one := full [1, 1] 1
  let two := full [1, 1] 2
  let z := xb * invSqrt2
  let a := max z (zeros [1, 1] - z)
  -- erf z by its series, on z clamped to [-lim, lim].
  let zs := min (max z (zeros [1, 1] - lim)) lim
  let z2 := zs * zs
  let term := zs
  let ser := zs
  let n := zeros [1, 1]
  for i in range(0, 79, 1) do
    n := n + one
    term := (zeros [1, 1] - term) * z2 / n
    ser := ser + term / (two * n + one)
  -- erfc |z| by the continued fraction, on |z| clamped below at lim.
  let al := max a lim
  let t := al
  let k := full [1, 1] 201
  for i in range(0, 200, 1) do
    k := k - one
    t := al + k / two / t
  let cf := exp (zeros [1, 1] - al * al) / (sqrtPi * t)
  -- 1 + erf z: the series inside, 2 - erfc above, erfc below.
  let big1 := min one (relu (a - lim) * big)
  let neg := min one (relu (zeros [1, 1] - z) * big)
  let outer := neg * cf + (one - neg) * (two - cf)
  out[r +: BM, c +: BN] := xb / two * ((one - big1) * (one + twoInvSqrtPi * ser) + big1 * outer)

end TileProof.Encoder
