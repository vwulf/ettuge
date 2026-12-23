import TileProof.Delta
import LMProofTile.Mamba
import LMProof.Qwen35Lower

/-!
# Gated DeltaNet (A9) as tileproof kernel launches

`deltaOps : Lower.DeltaOps (Except String) FloatArray`:

| Operation | Kernel |
| --- | --- |
| L2 norm of each query and key head | `Delta.l2norm` |
| the attention output gate `x · σ(g)` | `Delta.sigmoidMul` |
| `a + dt_bias`, its softplus | `Encoder.addRow`, `Ssm.softplus` |
| the gate `−exp(A_log) · sp` and rate `σ(b)` | `Delta.deltaGates` |
| the rule, chunked | `Delta.deltaChunk`, `Delta.deltaCarry`, `Delta.deltaFix` |

The rule runs one head per program, tokens as rows, in chunks of `chunk`
tokens: each chunk from a zero state in parallel (with its prefix maps), the
chunk totals in order, then each chunk's outputs against the state before it,
the shape of `DeltaNet.chunked`. On the host (data movement): repeating each
key head's queries and keys for the value heads it serves, and the identity
the prefix maps start from.
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

/-- `n × (h · d)` from `n × (kh · d)`: head `j` copies head `j / (h / kh)`. -/
def repeatHeads (n kh h d : Nat) (x : FloatArray) : FloatArray :=
  ⟨(Array.range (n * h * d)).map fun i =>
    let t := i / (h * d)
    let j := (i % (h * d)) / d
    x[t * (kh * d) + (j / (h / kh)) * d + i % d]!⟩

/-- The gated delta rule as launches (`Lower.DeltaOps.delta`). -/
def gatedDelta (n kH vH dk dv : Nat) (q k v a b aLog dtB : FloatArray) : Except String FloatArray := do
  let w := vH * dk
  let x := vH * dv
  let nc := (n + chunk - 1) / chunk
  let ab ← launch (Encoder.addRow 16 16) [("x", ← matOf n vH a), ("b", ← matOf 1 vH dtB),
    ("out", Mat.zeros n vH)] "out"
  let sp ← Lower.MambaOps.softplus (m := Except String) ab
  let gb ← launchOuts (Delta.deltaGates 16 16)
    [("sp", ← matOf n vH sp), ("b", ← matOf n vH b), ("aLog", ← matOf 1 vH aLog), ("g", Mat.zeros n vH),
     ("beta", Mat.zeros n vH)] ["g", "beta"]
  let eye : FloatArray := ⟨(Array.range (dk * dk)).map fun i => if i / dk == i % dk then 1 else 0⟩
  let p ← launchOuts (Delta.deltaChunk chunk dk dv)
    [("q", ← matOf n w (repeatHeads n kH vH dk q)), ("k", ← matOf n w (repeatHeads n kH vH dk k)),
     ("v", ← matOf n x v), ("g", ← matOf n vH (gb.getD 0 .empty)), ("beta", ← matOf n vH (gb.getD 1 .empty)),
     ("eye", ← matOf dk dk eye), ("qh", Mat.zeros n w), ("o0", Mat.zeros n x),
     ("ta", Mat.zeros (nc * dk) w), ("tb", Mat.zeros (nc * dk) x)] ["qh", "o0", "ta", "tb"]
  let carry ← launch (Delta.deltaCarry dk dv)
    [("ta", ← matOf (nc * dk) w (p.getD 2 .empty)), ("tb", ← matOf (nc * dk) x (p.getD 3 .empty)),
     ("out", Mat.zeros (nc * dk + dk) x)] "out"
  launch (Delta.deltaFix chunk dk dv)
    [("qh", ← matOf n w (p.getD 0 .empty)), ("o0", ← matOf n x (p.getD 1 .empty)),
     ("carry", ← matOf (nc * dk + dk) x carry), ("out", Mat.zeros n x)] "out"

instance deltaOps : Lower.DeltaOps (Except String) FloatArray where
  l2norm rows d x := do
    launch (Delta.l2norm 16 (Kernels.blockFor d)) [("x", ← matOf rows d x), ("out", Mat.zeros rows d)] "out"
      [("eps", 1e-6)]
  sigmoidMul x g := do
    launch (Delta.sigmoidMul 16 16) [("x", ← matOf 1 x.size x), ("g", ← matOf 1 g.size g),
      ("out", Mat.zeros 1 x.size)] "out"
  delta n kH vH dk dv q k v a b aLog dtB := gatedDelta n kH vH dk dv q k v a b aLog dtB

end LMProof.Tile
