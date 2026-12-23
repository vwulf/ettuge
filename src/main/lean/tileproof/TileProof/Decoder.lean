import TileProof.DSL

/-!
# The decoder's kernels

The kernels a Llama-style decoder (lmproof's A1, SmolLM2) needs beyond
`Kernels.linear`, written with `tile_kernel`. `lmproof-tile` runs the whole
decoder as launches of these (with `linear` for every projection) in the
interpreter against lmproof's own kernels; here they join the farm
(`TileProof.Farm`), so CI prints each as Triton, TTIR and Metal and checks the
Triton under `TRITON_INTERPRET=1`.

* `rmsnorm`: `x / √(mean x² + ε) ⊙ w`, a whole row in one block (`D ≤ BD`).
* `rope`: rotary embedding in the "rotate half" layout, one program per block
  of rows and per head; the head's two halves are separate loads, so the block
  width must be the half-width exactly (`BH = H`), or a block would reach into
  the next half.
* `causalAttention`: one head's causal attention, `softmax(q kᵀ · scale + mask) v`,
  with the online softmax of `attentionRes`. The IR's masks are per column, so
  causality comes in as an `N × N` matrix of `0` and `-∞`; the key block at
  `j = 0` always holds an unmasked key, so a row's running maximum is finite
  from the first block on.
* `swiglu`, `addMat`, `scaleMat`: elementwise, over `BM × BN` blocks.

Everything that only moves data (the embedding gather, splitting the heads,
the RoPE tables by position) is left to the caller.
-/

namespace TileProof.Decoder

open TileProof

/-- RMSNorm of each row of `x : N × D` (`D ≤ BD`): `x · 1/√(Σx²/dd + eps) · w`,
with `dd = D`. -/
tile_kernel rmsnorm [BM BD] (x : [N, D]) (w : [1, D]) (out : [N, D]) (dd : Float) (eps : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let t := x[r +: BM, 0 +: BD]
  let inv := full [BM, 1] 1 / sqrt (rowSum (t * t) / dd + eps)
  out[r +: BM, 0 +: BD] := t * inv * w[0 +: 1, 0 +: BD]

/-- RoPE on `x : N × W`, heads of width `2H` side by side: in each head,
`(x₁, x₂) ↦ (x₁ c − x₂ s, x₂ c + x₁ s)` with row `r`'s angles in `c, s : N × H`.
Needs `BH = H`. -/
tile_kernel rope [BM BH] (x : [N, W]) (c : [N, H]) (s : [N, H]) (out : [N, W]) where
  grid (cdiv N BM, cdiv W (H + H))
  let r : index := pid 0 * BM
  let base : index := pid 1 * (H + H)
  let x1 := x[r +: BM, base +: BH]
  let x2 := x[r +: BM, base + H +: BH]
  let cb := c[r +: BM, 0 +: BH]
  let sb := s[r +: BM, 0 +: BH]
  out[r +: BM, base +: BH] := x1 * cb - x2 * sb
  out[r +: BM, base + H +: BH] := x2 * cb + x1 * sb

/-- One head of causal attention, `out = softmax(q kᵀ · scale + mask) v`, for
`q, k : N × K`, `v : N × D` and `mask : N × N` (`0` where a query may see a
key, `-∞` elsewhere). Needs `K ≤ BK` and `D ≤ BD`. -/
tile_kernel causalAttention [BM BN BK BD] (q : [N, K]) (k : [N, K]) (v : [N, D]) (mask : [N, N])
    (out : [N, D]) (scale : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let qb := q[r +: BM, 0 +: BK]
  let m_i := full [BM, 1] -∞
  let l_i := zeros [BM, 1]
  let acc := zeros [BM, BD]
  for j in range(0, N, BN) do
    let s := maskCols j N -∞ (dotT qb k[j +: BN, 0 +: BK] * scale + mask[r +: BM, j +: BN])
    let m_new := max m_i (rowMax s)
    let p := exp (s - m_new)
    let alpha := exp (m_i - m_new)
    l_i := l_i * alpha + rowSum p
    acc := acc * alpha + dot p v[j +: BN, 0 +: BD]
    m_i := m_new
  out[r +: BM, 0 +: BD] := acc / l_i

/-- `out = g · σ(g) · u`, `σ(g) = 1 / (1 + exp(0 − g))`. -/
tile_kernel swiglu [BM BN] (g : [N, F]) (u : [N, F]) (out : [N, F]) where
  grid (cdiv N BM, cdiv F BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let gb := g[r +: BM, c +: BN]
  let sig := full [1, 1] 1 / (full [1, 1] 1 + exp (zeros [1, 1] - gb))
  out[r +: BM, c +: BN] := gb * sig * u[r +: BM, c +: BN]

/-- `out = a + b`. -/
tile_kernel addMat [BM BN] (a : [N, M]) (b : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := a[r +: BM, c +: BN] + b[r +: BM, c +: BN]

/-- `out = k · x`. -/
tile_kernel scaleMat [BM BN] (x : [N, M]) (out : [N, M]) (k : Float) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := k * x[r +: BM, c +: BN]

end TileProof.Decoder
