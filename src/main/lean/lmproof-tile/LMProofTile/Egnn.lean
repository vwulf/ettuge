import TileProof.Examples
import TileProof.Egnn
import LMProofTile.Ops
import LMProofTile.Bert
import LMProofTile.Mla
import LMProofTile.Mamba
import LMProofTile.Fno
import LMProof.EgnnLower
import LMProof.BackendCheck

/-!
# The VN-EGNN (A12) as tileproof kernel launches

`egnnOps : Lower.EgnnOps (Except String) FloatArray`:

| Step | Kernel |
| --- | --- |
| the graph-wide LayerNorm (the array as one row; weight and bias repeated on the host) | `Egnn.graphNorm` |
| each edge's length | `Egnn.rowNorm` |
| `CoorsNorm` times the position weight | `Egnn.coors` |
| the mean over each destination's edges, by `Lower.meanMatrix` | `Examples.matmul` |

The gathers of `Ops.embed` stay on the host, as for the embedding.
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

instance egnnOps : Lower.EgnnOps (Except String) FloatArray where
  graphNorm F x w b := do
    let M := x.size
    let rep (v : FloatArray) : FloatArray := ⟨(Array.range M).map fun i => v[i % F]!⟩
    launch (TileProof.Egnn.graphNorm 256) [("x", ← matOf 1 M x), ("w", ← matOf 1 M (rep w)), ("b", ← matOf 1 M (rep b)),
      ("out", Mat.zeros 1 M)] "out" [("invM", 1 / M.toFloat), ("eps", 1e-5)]
  rowNorm rows d x := do
    launch (TileProof.Egnn.rowNorm 16 4) [("x", ← matOf rows d x), ("out", Mat.zeros rows 1)] "out"
  coors rows dir dist w scale := do
    launch (TileProof.Egnn.coors 16 4) [("dir", ← matOf rows 3 dir), ("dist", ← matOf rows 1 dist), ("w", ← matOf rows 1 w),
      ("out", Mat.zeros rows 3)] "out" [("scale", scale[0]!), ("eps", 1e-8)]
  scatterMean Nd F dst x := mm Nd dst.size F (meanMatrix Nd dst) x

/-- `Lower.forwardEgnn` as launches. -/
def egnnFwd : BackendCheck.EgnnFwd := fun ws na nv xa pa xv pv aa => do
  let get := fun nm => ((ws.find? (·.1 == nm)).map (·.2.2)).getD .empty
  let o ← IO.ofExcept (forwardEgnn (m := Except String) LMProof.Egnn.apholo get na nv xa pa xv pv aa)
  return { segmentation := o.segmentation, posV := o.posV, xV := o.xV, confidence := o.confidence }

end LMProof.Tile
