import TileProof.Examples
import TileProof.Decoder
import TileProof.Evoformer
import LMProofTile.Ops
import LMProofTile.Bert
import LMProofTile.Mla
import LMProofTile.DeltaNet
import LMProofTile.Fno
import LMProof.EvoformerLower
import LMProof.BackendCheck

/-!
# The Evoformer block (A13) as tileproof kernel launches

`evoOps : Lower.EvoOps (Except String) FloatArray`:

| Step | Kernel |
| --- | --- |
| the entrywise product | `Evoformer.mulMat` |
| ReLU | `Examples.relu2d` |
| attention with a bias per head, per group and head | `Decoder.causalAttention`, the bias as its additive mask |
| the triangle products, one per channel | `Examples.matmul` |

Cutting out each group's and head's columns, and each channel's `n × n`
matrix, is data movement on the host.
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

instance evoOps : Lower.EvoOps (Except String) FloatArray where
  mul a b := do
    launch (TileProof.Evoformer.mulMat 16 16) [("a", ← matOf 1 a.size a), ("b", ← matOf 1 b.size b),
      ("out", Mat.zeros 1 a.size)] "out"
  relu x := do launch (Examples.relu2d 16 16) [("x", ← matOf 1 x.size x), ("out", Mat.zeros 1 x.size)] "out"
  attendBias G n H D scale q k v bias := do
    let bk := Kernels.blockFor D
    let kern := Decoder.causalAttention 16 16 bk bk
    let W := H * D
    let mut out := ⟨Array.replicate (G * n * W) 0⟩
    for h in [0:H] do
      let mask ← matOf n n ⟨(Array.range (n * n)).map fun t => bias[t * H + h]!⟩
      for g in [0:G] do
        let o ← launch kern
          [("q", ← matOf n D (cut q W (g * n) n (h * D) D)), ("k", ← matOf n D (cut k W (g * n) n (h * D) D)),
           ("v", ← matOf n D (cut v W (g * n) n (h * D) D)), ("mask", mask), ("out", Mat.zeros n D)] "out"
          [("scale", scale)]
        out := paste out W (g * n) (h * D) n D o
    return out
  triProduct n C outgoing a b := do
    -- Channel `c` of `a` as an `n × n` matrix, `[r, k] = a[(r·n + k), c]`.
    let chan (x : FloatArray) (c : Nat) : FloatArray := ⟨(Array.range (n * n)).map fun t => x[t * C + c]!⟩
    let mut out := ⟨Array.replicate (n * n * C) 0⟩
    for c in [0:C] do
      let A := chan a c
      let B := chan b c
      -- outgoing: A Bᵀ; incoming: Aᵀ B.
      let p ← if outgoing then mm n n n A (transposeArr n n B) else mm n n n (transposeArr n n A) B
      out := ⟨(Array.range (n * n * C)).map fun t => if t % C == c then p[t / C]! else out[t]!⟩
    return out

/-- `Lower.blockEvo` as launches. -/
def evoFwd : BackendCheck.EvoFwd := fun ws n s z => do
  let get := fun nm => ((ws.find? (·.1 == nm)).map (·.2.2)).getD .empty
  IO.ofExcept (blockEvo (m := Except String) LMProof.Evoformer.esmfold get n s z)

end LMProof.Tile
