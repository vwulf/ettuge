import TileProof.Examples
import TileProof.Encoder
import LMProofTile.Ops
import LMProof.BertLower
import LMProof.VitLower

/-!
# BERT (A5) as tileproof kernel launches

`encOps : Lower.EncOps (Except String) FloatArray`:

| Operation | Kernel |
| --- | --- |
| bias row | `Encoder.addRow` |
| LayerNorm, a whole row in one block | `Examples.layerNorm` |
| the erf GELU | `Encoder.gelu` (series and continued fraction blended by masks) |
| attention with no mask, per sequence and head | `Decoder.causalAttention` with an all-zero mask |

The projections are `Kernels.linear` through `ops`, as in the decoder. For
ViT (A6, `Lower.VitOps`), stacking rows and viewing a matrix as another shape
only move data, so they stay on the host, as the gathers do.
-/

namespace LMProof.Tile

open TileProof LMProof.Model

instance encOps : Lower.EncOps (Except String) FloatArray where
  bias rows o x b := do
    launch (Encoder.addRow 16 16) [("x", ← matOf rows o x), ("b", ← matOf 1 o b), ("out", Mat.zeros rows o)] "out"
  layerNorm eps rows d x w b := do
    launch (Examples.layerNorm 16 (Kernels.blockFor d))
      [("x", ← matOf rows d x), ("g", ← matOf 1 d w), ("b", ← matOf 1 d b), ("out", Mat.zeros rows d)] "out"
      [("invD", 1 / d.toFloat), ("eps", eps)]
  gelu x := do
    let n := x.size
    let sp := Float.sqrt 3.141592653589793
    launch (Encoder.gelu 16 16) [("x", ← matOf 1 n x), ("out", Mat.zeros 1 n)] "out"
      [("invSqrt2", 1 / Float.sqrt 2), ("lim", 1.5), ("big", 1e300), ("twoInvSqrtPi", 2 / sp), ("sqrtPi", sp)]
  attentionBi batch n nh hd q k v := do
    let bk := Kernels.blockFor hd
    let kern := Decoder.causalAttention 16 16 bk bk
    let mask ← matOf n n ⟨Array.replicate (n * n) 0⟩
    let mut out := ⟨Array.replicate (batch * n * nh * hd) 0⟩
    for b in [0:batch] do
      for h in [0:nh] do
        let qh := cut q (nh * hd) (b * n) n (h * hd) hd
        let kh := cut k (nh * hd) (b * n) n (h * hd) hd
        let vh := cut v (nh * hd) (b * n) n (h * hd) hd
        let o ← launch kern
          [("q", ← matOf n hd qh), ("k", ← matOf n hd kh), ("v", ← matOf n hd vh), ("mask", mask),
           ("out", Mat.zeros n hd)] "out" [("scale", 1 / Float.sqrt hd.toFloat)]
        out := paste out (nh * hd) (b * n) (h * hd) n hd o
    return out

instance vitOps : Lower.VitOps (Except String) FloatArray where
  catRows _ _ _ a b := pure ⟨a.data ++ b.data⟩
  view _ _ x := pure x

end LMProof.Tile
