import TileProof.Ssm
import LMProofTile.Mla
import LMProofTile.Bert
import LMProof.MambaLower

/-!
# Mamba (A8) as tileproof kernel launches

`mambaOps : Lower.MambaOps (Except String) FloatArray`:

| Operation | Kernel |
| --- | --- |
| causal depthwise convolution | `Ssm.causalConv` |
| SiLU, softplus | `Ssm.silu`, `Ssm.softplus` (an `artanh` series: the IR has no `log`) |
| one state's steps `exp(dt · A)`, `dt · u · B` | `Ssm.ssmSteps` |
| the scan, chunked | `Ssm.scanChunk`, `Ssm.scanExcl`, `Ssm.scanFix` |
| `Σ_s C ⊙ h + D ⊙ u` | `Ssm.mulCol`, then `Ssm.addMulRow` per state |

The scan runs with one row per channel and one column per time step, in
chunks of `chunk` steps: each chunk scanned from zero in parallel, the chunk
totals scanned in order, and each chunk's prefixes composed with the state
before it, the shape of `Mamba.scanDC`. On the host, as for the other models:
the zero rows above the convolution's input, transposes, and a state's column
of `A_log`, `B` and `C` (data movement).
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

/-- Run one kernel on named matrices, returning several of them. -/
def launchOuts (k : Kernel) (mats : List (String × Mat)) (outs : List String)
    (scalars : List (String × Float) := []) : Except String (List FloatArray) := do
  let mem ← runProgram mats [{ kernel := k, mats := k.mats.map fun p => (p.name, p.name), scalars }]
  outs.mapM fun o => return (← lookup "matrix" mem o).data

/-- Time steps per chunk of the scan. -/
def chunk : Nat := 4

/-- The selective scan as launches (`Lower.MambaOps.scan`). -/
def selectiveScan (n di N : Nat) (u dt aLog B C D : FloatArray) : Except String FloatArray := do
  let uT ← matOf di n (transposeArr n di u)
  let dtT ← matOf di n (transposeArr n di dt)
  let nc := (n + chunk - 1) / chunk
  let z := Mat.zeros di n
  let mut acc ← launch (Ssm.mulCol 16 16) [("x", uT), ("col", ← matOf di 1 D), ("out", z)] "out"
  for s in [0:N] do
    let ab ← launchOuts (Ssm.ssmSteps 16 16)
      [("dt", dtT), ("u", uT), ("aLog", ← matOf di 1 (narrowArr di N s 1 aLog)),
       ("bRow", ← matOf 1 n (narrowArr n N s 1 B)), ("a", z), ("b", z)] ["a", "b"]
    let a ← matOf di n (ab.getD 0 .empty)
    let b ← matOf di n (ab.getD 1 .empty)
    let p ← launchOuts (Ssm.scanChunk 16 chunk)
      [("a", a), ("b", b), ("pa", z), ("pb", z), ("ta", Mat.zeros di nc), ("tb", Mat.zeros di nc)]
      ["pa", "pb", "ta", "tb"]
    let carry ← launch (Ssm.scanExcl 16)
      [("a", ← matOf di nc (p.getD 2 .empty)), ("b", ← matOf di nc (p.getD 3 .empty)),
       ("out", Mat.zeros di (nc + 1))] "out"
    let h ← launch (Ssm.scanFix 16 chunk)
      [("pa", ← matOf di n (p.getD 0 .empty)), ("pb", ← matOf di n (p.getD 1 .empty)),
       ("carry", ← matOf di (nc + 1) carry), ("out", z)] "out"
    acc ← launch (Ssm.addMulRow 16 16)
      [("acc", ← matOf di n acc), ("h", ← matOf di n h), ("row", ← matOf 1 n (narrowArr n N s 1 C)),
       ("out", z)] "out"
  return transposeArr di n acc

instance mambaOps : Lower.MambaOps (Except String) FloatArray where
  conv n di K x w b := do
    let xp : FloatArray := ⟨Array.replicate ((K - 1) * di) 0 ++ x.data⟩
    launch (Ssm.causalConv 16 16)
      [("xp", ← matOf (n + K - 1) di xp), ("w", ← matOf K di (transposeArr di K w)), ("b", ← matOf 1 di b),
       ("out", Mat.zeros n di)] "out"
  silu x := do launch (Ssm.silu 16 16) [("x", ← matOf 1 x.size x), ("out", Mat.zeros 1 x.size)] "out"
  softplus x := do
    launch (Ssm.softplus 16 16) [("x", ← matOf 1 x.size x), ("out", Mat.zeros 1 x.size)] "out"
      [("thr", 20), ("big", 1e300)]
  scan n di N u dt aLog B C D := selectiveScan n di N u dt aLog B C D

end LMProof.Tile
