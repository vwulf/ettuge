import TileProof.DSL

/-!
# The gated delta rule kernels

What Gated DeltaNet (lmproof's A9, Qwen3.5's linear layers) needs beyond the
decoder, encoder and state-space kernels, written with `tile_kernel`. Tokens
are rows; head `h` owns columns `h · DK …` of the keys and queries and
`h · DV …` of the values, and one program runs one head (`pid 1`).

* `l2norm`: each row times `1 / √(Σ x² + eps)` (`BD = D`).
* `sigmoidMul`: `x · σ(g)`, the attention output gate.
* `deltaGates`: the rule's gate `g = −exp(A_log) · sp` (`sp` the softplus of
  `a + dt_bias`) and rate `β = σ(b)`, one column per head.
* The rule `S_t = e^{g_t} (I − β_t k_t k_tᵀ) S_{t−1} + β_t k_t v_tᵀ`,
  `o_t = S_tᵀ q_t`, chunked, the shape of lmproof's `DeltaNet.chunked`:
  `deltaChunk` runs each chunk of `BT` tokens from a zero state with rank-one
  updates, keeping also the chunk's prefix map `P_t = A_t ⋯ A_1` (`dk × dk`);
  it writes `P_tᵀ q_t` and `S_tᵀ q_t` per token and the chunk's total
  `(P, S)`. `deltaCarry` runs the totals chunk by chunk (row block `j + 1` of
  `out` is the state after chunk `j`, block 0 is zero). `deltaFix` adds the
  carried state's part: `o_t = (P_t S_c + S_t)ᵀ q_t`.
  A padded token past the end loads `g = 0`, `β = 0`, `k = 0`: its step is
  the identity, so the totals are untouched.

Matrix-vector products are written as broadcasts and `rowSum`, not `dot`,
so no `dot` has a dimension of 1. Needs `BK = DK` and `BV = DV`.
-/

namespace TileProof.Delta

open TileProof

/-- `out = x · 1/√(Σ x² + eps)`, row by row; needs `BD = D`. -/
tile_kernel l2norm [BM BD] (x : [N, D]) (out : [N, D]) (eps : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let t := x[r +: BM, 0 +: BD]
  out[r +: BM, 0 +: BD] := t * (full [BM, 1] 1 / sqrt (rowSum (t * t) + eps))

/-- `out = x · σ(g)`, `σ(g) = 1 / (1 + exp(0 − g))`. -/
tile_kernel sigmoidMul [BM BN] (x : [N, M]) (g : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let one := full [1, 1] 1
  out[r +: BM, c +: BN] := x[r +: BM, c +: BN] * (one / (one + exp (zeros [1, 1] - g[r +: BM, c +: BN])))

/-- The gate `g = (0 − exp aLog) · sp` and the rate `β = σ(b)`; `aLog` a row. -/
tile_kernel deltaGates [BM BN] (sp : [N, M]) (b : [N, M]) (aLog : [1, M]) (g : [N, M]) (beta : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let one := full [1, 1] 1
  g[r +: BM, c +: BN] := (zeros [1, 1] - exp aLog[0 +: 1, c +: BN]) * sp[r +: BM, c +: BN]
  beta[r +: BM, c +: BN] := one / (one + exp (zeros [1, 1] - b[r +: BM, c +: BN]))

/-- Each chunk of `BT` tokens of head `pid 1` from a zero state: per token
`P_tᵀ q_t` (`qh`) and `S_tᵀ q_t` (`o0`); the chunk's total map and state in
row block `pid 0` of `ta`, `tb`. `eye` is the `DK × DK` identity. -/
tile_kernel deltaChunk [BT BK BV] (q : [T, W]) (k : [T, W]) (v : [T, X]) (g : [T, H]) (beta : [T, H])
    (eye : [DK, DK]) (qh : [T, W]) (o0 : [T, X]) (ta : [R, W]) (tb : [R, X]) where
  grid (cdiv T BT, H)
  let c : index := pid 0 * BT
  let kc : index := pid 1 * BK
  let vc : index := pid 1 * BV
  let P := eye[0 +: BK, 0 +: BK]
  let S := zeros [BK, BV]
  for i in range(0, BT, 1) do
    let e := exp g[c + i +: 1, pid 1 +: 1]
    let bt := beta[c + i +: 1, pid 1 +: 1]
    let kt := k[c + i +: 1, kc +: BK]
    let qt := q[c + i +: 1, kc +: BK]
    S := S * e
    let mem := rowSum (trans S * kt)
    let delta := (trans v[c + i +: 1, vc +: BV] - mem) * bt
    S := S + trans kt * trans delta
    let pk := rowSum (trans P * kt)
    P := (P - trans kt * trans pk * bt) * e
    qh[c + i +: 1, kc +: BK] := trans (rowSum (trans P * qt))
    o0[c + i +: 1, vc +: BV] := trans (rowSum (trans S * qt))
  ta[pid 0 * BK +: BK, kc +: BK] := P
  tb[pid 0 * BK +: BK, vc +: BV] := S

/-- The chunk totals in order, head `pid 1`: row block `j + 1` of `out` is the
state after chunk `j`, block 0 is zero. -/
tile_kernel deltaCarry [BK BV] (ta : [R, W]) (tb : [R, X]) (out : [U, X]) where
  grid (1, cdiv X BV)
  let kc : index := pid 1 * BK
  let vc : index := pid 1 * BV
  let h := zeros [BK, BV]
  out[0 +: BK, vc +: BV] := h
  for j in range(0, R, BK) do
    h := dot ta[j +: BK, kc +: BK] h + tb[j +: BK, vc +: BV]
    out[j + BK +: BK, vc +: BV] := h

/-- The outputs: each chunk's `P_tᵀ q_t` against the state before it, plus `S_tᵀ q_t`. -/
tile_kernel deltaFix [BT BK BV] (qh : [T, W]) (o0 : [T, X]) (carry : [U, X]) (out : [T, X]) where
  grid (cdiv T BT, cdiv X BV)
  let c : index := pid 0 * BT
  let vc : index := pid 1 * BV
  out[c +: BT, vc +: BV] := o0[c +: BT, vc +: BV] +
    dot qh[c +: BT, pid 1 * BK +: BK] carry[pid 0 * BK +: BK, vc +: BV]

end TileProof.Delta
