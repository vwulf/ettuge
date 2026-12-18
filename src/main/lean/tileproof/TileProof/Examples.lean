import TileProof.DSL

/-!
# A farm of example kernels

Small kernels, one idea each, written with `tile_kernel`. `TileProof.Farm` runs
every one on random shapes against a reference written directly in Lean, and
`tileproof-check` prints them as Triton for `scripts/triton-check.py`.

| Kernel | What it shows |
| --- | --- |
| `vadd` | a 1-D grid over a vector stored as `1 × N`; the last block is partial |
| `axpy` | a float argument broadcast over a tile |
| `relu2d` | a 2-D grid, `let … : index` for the block corner |
| `clamp` | `min` and `max` against scalars |
| `outer` | broadcasting a column against a row |
| `transpose` | `trans`, and a store whose block is the load's, swapped |
| `diff` | two loads of one matrix at shifted corners; masks from two shapes |
| `matmul` | `dot` with a loop over the inner dimension |
| `rowStats` | two reductions in one loop, `maskCols` so padding can't win a max |
| `rowSoftmax` | a whole row in one block |
| `softmaxLoop` | rows wider than a block: online statistics, then a second pass that stores inside the loop |
| `layerNorm` | mean and variance with masked padding, `sqrt`, a scale and a shift |
| `sqErr` | a reduction of a difference to one number per row |
-/

namespace TileProof.Examples

open TileProof

/-- `out = x + y` on vectors stored as `1 × N` rows. -/
tile_kernel vadd [B] (x : [1, N]) (y : [1, N]) (out : [1, N]) where
  grid (cdiv N B, 1)
  let c : index := pid 0 * B
  out[0 +: 1, c +: B] := x[0 +: 1, c +: B] + y[0 +: 1, c +: B]

/-- `out = a x + y`. -/
tile_kernel axpy [B] (x : [1, N]) (y : [1, N]) (out : [1, N]) (a : Float) where
  grid (cdiv N B, 1)
  let c : index := pid 0 * B
  out[0 +: 1, c +: B] := a * x[0 +: 1, c +: B] + y[0 +: 1, c +: B]

/-- `out = relu x` on an `N × M` matrix. -/
tile_kernel relu2d [BM BN] (x : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := relu x[r +: BM, c +: BN]

/-- `out = min (max x lo) hi`. -/
tile_kernel clamp [BM BN] (x : [N, M]) (out : [N, M]) (lo : Float) (hi : Float) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := min (max x[r +: BM, c +: BN] lo) hi

/-- `out = u v` for a column `u : N × 1` and a row `v : 1 × M`. -/
tile_kernel outer [BM BN] (u : [N, 1]) (v : [1, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := u[r +: BM, 0 +: 1] * v[0 +: 1, c +: BN]

/-- `out = xᵀ`. -/
tile_kernel transpose [B] (x : [N, M]) (out : [M, N]) where
  grid (cdiv N B, cdiv M B)
  let r : index := pid 0 * B
  let c : index := pid 1 * B
  out[c +: B, r +: B] := trans x[r +: B, c +: B]

/-- `out[i, j] = x[i, j + 1] - x[i, j]`, for `out : N × L` with `L = M - 1`. The
loads are masked by `x`'s shape and the store by `out`'s. -/
tile_kernel diff [BM BN] (x : [N, M]) (out : [N, L]) where
  grid (cdiv N BM, cdiv L BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := x[r +: BM, c + 1 +: BN] - x[r +: BM, c +: BN]

/-- `out = a b` for `a : N × K`, `b : K × M`. -/
tile_kernel matmul [BM BN BK] (a : [N, K]) (b : [K, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  let acc := zeros [BM, BN]
  for k in range(0, K, BK) do
    acc := acc + dot a[r +: BM, k +: BK] b[k +: BK, c +: BN]
  out[r +: BM, c +: BN] := acc

/-- The sum and the maximum of each row of `x : N × M`. Padding loads as `0`, so
it can't change a sum, but it could win a maximum of negative numbers:
`maskCols` turns it into `-∞` first. -/
tile_kernel rowStats [BM BN] (x : [N, M]) (sums : [N, 1]) (maxs : [N, 1]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let s := zeros [BM, 1]
  let mx := full [BM, 1] -∞
  for j in range(0, M, BN) do
    let t := x[r +: BM, j +: BN]
    s := s + rowSum t
    mx := max mx (rowMax (maskCols j M -∞ t))
  sums[r +: BM, 0 +: 1] := s
  maxs[r +: BM, 0 +: 1] := mx

/-- The softmax of each row of `x : N × M`, a whole row in one block
(`M ≤ BN`). -/
tile_kernel rowSoftmax [BM BN] (x : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let s := maskCols 0 M -∞ x[r +: BM, 0 +: BN]
  let p := exp (s - rowMax s)
  out[r +: BM, 0 +: BN] := p / rowSum p

/-- The softmax of each row, for rows of any width: one pass for the running
maximum and denominator, a second that writes each block. -/
tile_kernel softmaxLoop [BM BN] (x : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let m := full [BM, 1] -∞
  let l := zeros [BM, 1]
  for j in range(0, M, BN) do
    let s := maskCols j M -∞ x[r +: BM, j +: BN]
    let m_new := max m (rowMax s)
    l := l * exp (m - m_new) + rowSum (exp (s - m_new))
    m := m_new
  for j in range(0, M, BN) do
    out[r +: BM, j +: BN] := exp (x[r +: BM, j +: BN] - m) / l

/-- Layer normalisation of each row of `x : N × D` (`D ≤ BN`), then `g` and
`b`: `(x - mean) / sqrt(var + eps) * g + b`. `invD` is `1 / D`. -/
tile_kernel layerNorm [BM BN] (x : [N, D]) (g : [1, D]) (b : [1, D]) (out : [N, D])
    (invD : Float) (eps : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let t := x[r +: BM, 0 +: BN]
  let mean := rowSum t * invD
  -- Centre, then zero the padding again so it adds nothing to the variance.
  let xc := maskCols 0 D 0 (t - mean)
  let var := rowSum (xc * xc) * invD
  out[r +: BM, 0 +: BN] := xc / sqrt (var + eps) * g[0 +: 1, 0 +: BN] + b[0 +: 1, 0 +: BN]

/-- `out[i] = Σ_j (p[i, j] - t[i, j])²`. -/
tile_kernel sqErr [BM BN] (p : [N, M]) (t : [N, M]) (out : [N, 1]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let acc := zeros [BM, 1]
  for j in range(0, M, BN) do
    let e := p[r +: BM, j +: BN] - t[r +: BM, j +: BN]
    acc := acc + rowSum (e * e)
  out[r +: BM, 0 +: 1] := acc

end TileProof.Examples
