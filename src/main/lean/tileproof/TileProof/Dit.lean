import TileProof.DSL

/-!
# Diffusion transformer kernels

What Stable Diffusion 3's transformer (lmproof's A10) needs beyond the
decoder, encoder and state-space kernels, written with `tile_kernel`:

* `modulate`: adaLN, a LayerNorm with no weights of each row, then
  `· (1 + scale) + shift`, `scale` and `shift` rows broadcast down
  (`D ≤ BN`);
* `geluTanh`: PyTorch's `gelu(approximate="tanh")`, with
  `tanh z = 1 − 2 / (e^{2z} + 1)` (the IR has `exp`, not `tanh`).

The gated residual `x + g ⊙ y` is `Ssm.addMulRow`.
-/

namespace TileProof.Dit

open TileProof

/-- `(x − mean) / √(var + eps) · (1 + scale) + shift`, row by row; `invD` is `1 / D`. -/
tile_kernel modulate [BM BN] (x : [N, D]) (scale : [1, D]) (shift : [1, D]) (out : [N, D])
    (invD : Float) (eps : Float) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let t := x[r +: BM, 0 +: BN]
  let mean := rowSum t * invD
  -- Centre, then zero the padding again so it adds nothing to the variance.
  let xc := maskCols 0 D 0 (t - mean)
  let var := rowSum (xc * xc) * invD
  let one := full [1, 1] 1
  out[r +: BM, 0 +: BN] := xc / sqrt (var + eps) * (one + scale[0 +: 1, 0 +: BN]) + shift[0 +: 1, 0 +: BN]

/-- `x/2 · (1 + tanh(k (x + 0.044715 x³)))`, `k = √(2/π)` as PyTorch writes it. -/
tile_kernel geluTanh [BM BN] (x : [N, F]) (out : [N, F]) (k : Float) (c : Float) where
  grid (cdiv N BM, cdiv F BN)
  let r : index := pid 0 * BM
  let cl : index := pid 1 * BN
  let xb := x[r +: BM, cl +: BN]
  let one := full [1, 1] 1
  let two := full [1, 1] 2
  let z := (xb + xb * xb * xb * c) * k
  let th := one - two / (exp (z * two) + one)
  out[r +: BM, cl +: BN] := xb * (one + th) / two

end TileProof.Dit
