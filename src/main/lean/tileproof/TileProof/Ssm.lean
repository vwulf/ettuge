import TileProof.DSL

/-!
# The state-space kernels

What Mamba (lmproof's A8) needs beyond `Kernels.linear`, `Decoder.swiglu`,
`Decoder.rmsnorm` and `Encoder.addRow`, written with `tile_kernel`. The
recurrence is laid out with one row per channel and one column per time step.

* `causalConv`: the causal depthwise convolution, on input padded above with
  `K − 1` zero rows: `out[t, c] = b[c] + Σ_k w[k, c] · x[t + k, c]`.
* `silu`, and `softplus` (`log(1 + eˣ)`, `x` above the threshold). The IR has
  no `log` and no select: `softplus x = relu x + log(1 + e^{−|x|})`, and with
  `z = e/(2 + e)`, `log(1 + e) = 2 artanh z = 2 Σ z^{2k+1}/(2k+1)`; `z ≤ 1/3`,
  so 30 terms are past rounding. The threshold is a 0/1 mask
  `min 1 (relu (x − thr) · big)`.
* `ssmSteps`: one state's steps `a = exp(dt · −exp(A_log))`, `b = dt · u · B`.
* The scan of `h_t = a_t h_{t−1} + b_t`, chunked, the shape of lmproof's
  `Mamba.scanDC`: `scanChunk` scans each chunk of `BT` steps from zero (its
  prefix products `pa` and states `pb`) and writes the chunk's total;
  `scanExcl` scans the totals step by step, writing the state before each
  chunk (column `j` is the state after chunk `j − 1`, column 0 is zero);
  `scanFix` composes that state onto the chunk's prefixes,
  `h = pa · carry + pb`.
* `addMulRow` (`acc + h · c`, a row broadcast) and `mulCol` (`x · d`, a
  column broadcast) read the states out: `Σ_s C ⊙ h + D ⊙ u`.
-/

namespace TileProof.Ssm

open TileProof

/-- The causal depthwise convolution: `xp` is the input with `K − 1` zero rows
on top (`P = N + K − 1` rows), `w` the weights as `K × M`, `b` the bias. -/
tile_kernel causalConv [BM BN] (xp : [P, M]) (w : [K, M]) (b : [1, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let acc := zeros [BM, BN] + b[0 +: 1, c +: BN]
  for k in range(0, K, 1) do
    acc := acc + w[k +: 1, c +: BN] * xp[r + k +: BM, c +: BN]
  out[r +: BM, c +: BN] := acc

/-- `out = x · σ(x)`, `σ(x) = 1 / (1 + exp(0 − x))`. -/
tile_kernel silu [BM BN] (x : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let xb := x[r +: BM, c +: BN]
  out[r +: BM, c +: BN] := xb * (full [1, 1] 1 / (full [1, 1] 1 + exp (zeros [1, 1] - xb)))

/-- `log(1 + eˣ)` by the `artanh` series, and `x` above `thr`. Scalars:
`thr = 20`, `big = 1e300`. -/
tile_kernel softplus [BM BN] (x : [N, M]) (out : [N, M]) (thr : Float) (big : Float) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let xb := x[r +: BM, c +: BN]
  let one := full [1, 1] 1
  let two := full [1, 1] 2
  let e := exp (zeros [1, 1] - max xb (zeros [1, 1] - xb))
  let z := e / (two + e)
  let z2 := z * z
  let term := z
  let ser := z
  let k := one
  for i in range(0, 30, 1) do
    term := term * z2
    k := k + two
    ser := ser + term / k
  let sp := relu xb + two * ser
  let m := min one (relu (xb - thr) * big)
  out[r +: BM, c +: BN] := m * xb + (one - m) * sp

/-- One state's steps: `a = exp(dt · (0 − exp aLog))`, `b = dt · u · bRow`, on
`D × T` (channels × time), `aLog` a column, `bRow` a row. -/
tile_kernel ssmSteps [BM BT] (dt : [D, T]) (u : [D, T]) (aLog : [D, 1]) (bRow : [1, T])
    (a : [D, T]) (b : [D, T]) where
  grid (cdiv D BM, cdiv T BT)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BT
  let d := dt[r +: BM, c +: BT]
  a[r +: BM, c +: BT] := exp (d * (zeros [1, 1] - exp aLog[r +: BM, 0 +: 1]))
  b[r +: BM, c +: BT] := d * u[r +: BM, c +: BT] * bRow[0 +: 1, c +: BT]

/-- Each chunk of `BT` steps scanned from zero: the prefix products `pa` and
states `pb`, and the chunk's total in column `pid 1` of `ta`, `tb`. -/
tile_kernel scanChunk [BM BT] (a : [R, T]) (b : [R, T]) (pa : [R, T]) (pb : [R, T])
    (ta : [R, C]) (tb : [R, C]) where
  grid (cdiv R BM, cdiv T BT)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BT
  let ca := full [BM, 1] 1
  let cb := zeros [BM, 1]
  for i in range(0, BT, 1) do
    let ai := a[r +: BM, c + i +: 1]
    ca := ca * ai
    cb := ai * cb + b[r +: BM, c + i +: 1]
    pa[r +: BM, c + i +: 1] := ca
    pb[r +: BM, c + i +: 1] := cb
  ta[r +: BM, pid 1 +: 1] := ca
  tb[r +: BM, pid 1 +: 1] := cb

/-- The recurrence over the chunk totals, step by step: column `j + 1` of
`out` is the state after chunk `j`, column 0 is zero. -/
tile_kernel scanExcl [BM] (a : [R, C]) (b : [R, C]) (out : [R, U]) where
  grid (cdiv R BM, 1)
  let r : index := pid 0 * BM
  let h := zeros [BM, 1]
  out[r +: BM, 0 +: 1] := h
  for j in range(0, C, 1) do
    h := a[r +: BM, j +: 1] * h + b[r +: BM, j +: 1]
    out[r +: BM, j + 1 +: 1] := h

/-- The states: each chunk's prefixes applied to the state before it. -/
tile_kernel scanFix [BM BT] (pa : [R, T]) (pb : [R, T]) (carry : [R, U]) (out : [R, T]) where
  grid (cdiv R BM, cdiv T BT)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BT
  out[r +: BM, c +: BT] := pa[r +: BM, c +: BT] * carry[r +: BM, pid 1 +: 1] + pb[r +: BM, c +: BT]

/-- `out = acc + h · row`, the row broadcast down. -/
tile_kernel addMulRow [BM BN] (acc : [N, M]) (h : [N, M]) (row : [1, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := acc[r +: BM, c +: BN] + h[r +: BM, c +: BN] * row[0 +: 1, c +: BN]

/-- `out = x · col`, the column broadcast across. -/
tile_kernel mulCol [BM BN] (x : [N, M]) (col : [N, 1]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := x[r +: BM, c +: BN] * col[r +: BM, 0 +: 1]

end TileProof.Ssm
