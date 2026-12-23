import TileProof.DSL

/-!
# Equivariant graph network kernels

What owkin's VN-EGNN (lmproof's A12) needs beyond the decoder, encoder and
state-space kernels, written with `tile_kernel`:

* `graphNorm`: `torch_geometric`'s graph-mode LayerNorm, the mean and
  biased deviation of a whole array (laid out as one row, any length, in
  three passes), `(x − μ)/(σ + ε)`, then a weight and a bias per entry;
* `rowNorm`: the length of each row (`D ≤ BD`);
* `coors`: `CoorsNorm` times the position weight,
  `dir / max(‖dir‖, ε) · scale · w`.

The mean over each destination's edges is a product with a `1/deg`
matrix (`Examples.matmul`); gathering the rows at the ends of the edges is
data movement, on the host like the embedding.
-/

namespace TileProof.Egnn

open TileProof

/-- `(x − μ) / (σ + eps) · w + b` on one row of `M`, `μ` and `σ` of the whole
row (`σ` biased); `invM` is `1 / M`. -/
tile_kernel graphNorm [BN] (x : [1, M]) (w : [1, M]) (b : [1, M]) (out : [1, M])
    (invM : Float) (eps : Float) where
  grid (1, 1)
  let s := zeros [1, 1]
  for j in range(0, M, BN) do
    s := s + rowSum x[0 +: 1, j +: BN]
  let mean := s * invM
  let q := zeros [1, 1]
  for j in range(0, M, BN) do
    let xc := maskCols j M 0 (x[0 +: 1, j +: BN] - mean)
    q := q + rowSum (xc * xc)
  let sd := sqrt (q * invM) + eps
  for j in range(0, M, BN) do
    out[0 +: 1, j +: BN] := (x[0 +: 1, j +: BN] - mean) / sd * w[0 +: 1, j +: BN] + b[0 +: 1, j +: BN]

/-- `out = √(Σ x²)` of each row of `x : N × D` (`D ≤ BD`). -/
tile_kernel rowNorm [BM BD] (x : [N, D]) (out : [N, 1]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let t := x[r +: BM, 0 +: BD]
  out[r +: BM, 0 +: 1] := sqrt (rowSum (t * t))

/-- `out = dir / max(dist, eps) · scale · w`, `dist` and `w` columns (`D ≤ BD`). -/
tile_kernel coors [BM BD] (dir : [N, D]) (dist : [N, 1]) (w : [N, 1]) (out : [N, D])
    (scale : Float) (eps : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let nrm := max dist[r +: BM, 0 +: 1] (zeros [BM, 1] + eps)
  out[r +: BM, 0 +: BD] := dir[r +: BM, 0 +: BD] / nrm * scale * w[r +: BM, 0 +: 1]

end TileProof.Egnn
