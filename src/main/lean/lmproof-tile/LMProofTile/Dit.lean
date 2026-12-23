import TileProof.Ssm
import TileProof.Dit
import LMProofTile.Mla
import LMProofTile.Bert
import LMProofTile.Mamba
import LMProof.DitLower
import LMProof.BackendCheck

/-!
# Stable Diffusion 3's transformer (A10) as tileproof kernel launches

`ditOps : Lower.DitOps (Except String) FloatArray`:

| Operation | Kernel |
| --- | --- |
| adaLN, `LayerNorm(x) · (1 + scale) + shift` | `Dit.modulate` |
| the gated residual `x + g ⊙ y` | `Ssm.addMulRow` |
| the tanh GELU | `Dit.geluTanh` (`tanh` from `exp`) |

The rest of the model is the kernels the encoders and Mamba already use:
`linear`, `addRow`, `silu`, and attention with a zero mask. Patches, the
position crop, the halves of the joint attention and the conditioning's
chunks are gathers and views on the host (data movement).
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

instance ditOps : Lower.DitOps (Except String) FloatArray where
  modulate rows d x scale shift := do
    launch (TileProof.Dit.modulate 16 (Kernels.blockFor d))
      [("x", ← matOf rows d x), ("scale", ← matOf 1 d scale), ("shift", ← matOf 1 d shift),
       ("out", Mat.zeros rows d)] "out" [("invD", 1 / d.toFloat), ("eps", 1e-6)]
  gated rows d x g y := do
    launch (Ssm.addMulRow 16 16)
      [("acc", ← matOf rows d x), ("h", ← matOf rows d y), ("row", ← matOf 1 d g), ("out", Mat.zeros rows d)] "out"
  geluTanh x := do
    let n := x.size
    launch (TileProof.Dit.geluTanh 16 16) [("x", ← matOf 1 n x), ("out", Mat.zeros 1 n)] "out"
      [("k", 1.41421356237309504880 * 1.12837916709551257390 * 0.5), ("c", 0.044715)]

/-- `Lower.forwardDit` and `Lower.guidedDit` as kernel launches, for a square latent. -/
def ditRun (c : LMProof.Dit.Config) (w : Std.HashMap String FloatArray) : BackendCheck.DitRun :=
  let wf := fun nm => w.getD nm .empty
  { velocity := fun H x t ctx pooled =>
      IO.ofExcept (forwardDit (m := Except String) c wf H H (ctx.size / c.jointDim) x
        (LMProof.Dit.timestepEmb t) ctx pooled)
    guided := fun H g x t cU pU cC pC =>
      IO.ofExcept (guidedDit (m := Except String) c wf H H (cU.size / c.jointDim) g x
        (LMProof.Dit.timestepEmb t) cU pU cC pC) }

end LMProof.Tile
