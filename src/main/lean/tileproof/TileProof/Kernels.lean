import TileProof.DSL

/-!
# The kernels

Written with `tile_kernel` (`TileProof.DSL`), which checks every name and every
shape when this file is built. Four kernels are enough for a whole ProofFormer
block (`TileProof.Block`):

* `linear`, `linearBiasRelu` and `linearBiasRes`: `x Wᵀ` (torch's `F.linear`),
  then optionally `+ b`, `relu`, `+ res`, all before the one store. The grid
  tiles the output in `BM × BN` blocks and each program loops over the inner
  dimension in steps of `BK`.
* `attentionRes`: fused attention, `res + softmax(q kᵀ / scale) v`. One program
  per `BM` queries streams the keys and values in blocks of `BN` with the online
  softmax (a running row maximum `m_i`, a running denominator `l_i`, and the
  output rescaled by `exp(m_old - m_new)` whenever the maximum grows), so the
  `N × M` score matrix is never stored. The head widths must fit one block
  (`K ≤ BK`, `D ≤ BD`).

Block sizes are arguments; Triton wants powers of two, and `tl.dot` at least 16.
-/

namespace TileProof.Kernels

open TileProof

/-- `out = x wᵀ` for `x : N × I`, `w : O × I`. -/
tile_kernel linear [BM BN BK] (x : [N, I]) (w : [O, I]) (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc

/-- `out = relu(x wᵀ + b)` for `x : N × I`, `w : O × I`, `b : 1 × O`. -/
tile_kernel linearBiasRelu [BM BN BK] (x : [N, I]) (w : [O, I]) (b : [1, O]) (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  acc := relu (acc + b[0 +: 1, pid 1 * BN +: BN])
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc

/-- `out = res + (x wᵀ + b)` for `x : N × I`, `w : O × I`, `b : 1 × O`,
`res : N × O`. -/
tile_kernel linearBiasRes [BM BN BK] (x : [N, I]) (w : [O, I]) (b : [1, O]) (res : [N, O])
    (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  acc := acc + b[0 +: 1, pid 1 * BN +: BN]
  acc := acc + res[pid 0 * BM +: BM, pid 1 * BN +: BN]
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc

/-- `out = res + softmax(q kᵀ / scale) v` for `q : N × K`, `k : M × K`,
`v : M × D`, `res : N × D`. Needs `K ≤ BK` and `D ≤ BD`. -/
tile_kernel attentionRes [BM BN BK BD] (q : [N, K]) (k : [M, K]) (v : [M, D]) (res : [N, D])
    (out : [N, D]) (scale : Float) where
  grid (cdiv N BM, 1)
  let qb := q[pid 0 * BM +: BM, 0 +: BK]
  let m_i := full [BM, 1] -∞
  let l_i := zeros [BM, 1]
  let acc := zeros [BM, BD]
  for j in range(0, M, BN) do
    -- Scores for this block of keys; keys past `M` must not count.
    let s := maskCols j M -∞ (dotT qb k[j +: BN, 0 +: BK] / scale)
    let m_new := max m_i (rowMax s)
    let p := exp (s - m_new)
    let alpha := exp (m_i - m_new)
    l_i := l_i * alpha + rowSum p
    acc := acc * alpha + dot p v[j +: BN, 0 +: BD]
    m_i := m_new
  let o := acc / l_i + res[pid 0 * BM +: BM, 0 +: BD]
  out[pid 0 * BM +: BM, 0 +: BD] := o

/-- Double `b` while it is below `n`, at most `f` times. -/
def blockForGo (n : Nat) : Nat → Nat → Nat
  | 0, b => b
  | f + 1, b => if b < n then blockForGo n f (2 * b) else b

theorem le_blockForGo (n : Nat) : ∀ f b, 0 < b → n ≤ b + f → n ≤ blockForGo n f b
  | 0, b, _, h => by simpa [blockForGo] using h
  | f + 1, b, hb, h => by
    unfold blockForGo
    split
    · exact le_blockForGo n f (2 * b) (by omega) (by omega)
    · omega

/-- The smallest `16 · 2ⁱ` that is at least `n` (`n` doublings always suffice). -/
def blockFor (n : Nat) : Nat := blockForGo n n 16

theorem le_blockFor (n : Nat) : n ≤ blockFor n := le_blockForGo n n 16 (by omega) (by omega)

end TileProof.Kernels
