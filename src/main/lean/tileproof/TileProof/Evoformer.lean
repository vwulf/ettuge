import TileProof.DSL

/-!
# Evoformer kernels

What ESMFold's trunk block (lmproof's A13) needs beyond the decoder,
encoder and graph kernels, written with `tile_kernel`:

* `mulMat`: the entrywise product.

Attention with a per-head bias is `Decoder.causalAttention` with the bias as
its additive mask; the triangle products are `Examples.matmul`, one per
channel; ReLU is `Examples.relu2d`.
-/

namespace TileProof.Evoformer

open TileProof

/-- `out = a ⊙ b`. -/
tile_kernel mulMat [BM BN] (a : [N, M]) (b : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, cdiv M BN)
  let r : index := pid 0 * BM
  let c : index := pid 1 * BN
  out[r +: BM, c +: BN] := a[r +: BM, c +: BN] * b[r +: BM, c +: BN]

end TileProof.Evoformer
