import LMProofJax.Bert
import LMProofJax.Mla
import LMProof.FnoLower
import LMProof.BackendCheck

/-!
# The Fourier neural operator (A11) as StableHLO

`fnoOps : Lower.FnoOps B Val`: the spectral convolution as `dot_general`s
with the DFT's matrices for the kept modes (`Lower.dftTables`, made on the
host and passed as arguments), in real arithmetic: the columns' transform,
the rows', the complex contraction (batched over the modes), and the two
inverses. Forward only, like BERT: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradFno (v : Val) : B Val := do
  record v (.noGrad "FNO") []
  return v

instance fnoOps : Lower.FnoOps B Val where
  spectral Ci Co N M m1 kc w x := do
    let t := Lower.dftTables N M m1 kc
    let cosC ← arg [M, kc] t.cosC
    let sinC ← arg [M, kc] t.sinC
    let cosR ← arg [N, m1] t.cosR
    let sinR ← arg [N, m1] t.sinR
    let invC ← arg [kc, M] t.invC
    let invS ← arg [kc, M] t.invS
    let g ← reshape x [N, M, Ci]
    -- columns: [N, Ci, kc]
    let zr ← dot g cosC [] [] [1] [0]
    let zi ← neg (← dot g sinC [] [] [1] [0])
    -- rows: [m1, Ci, kc]
    let sc ← splat [m1, Ci, kc] (1 / (N * M).toFloat)
    let xr ← mul (← add (← dot cosR zr [] [] [0] [0]) (← dot sinR zi [] [] [0] [0])) sc
    let xi ← mul (← sub (← dot cosR zi [] [] [0] [0]) (← dot sinR zr [] [] [0] [0])) sc
    -- the contraction, batched over (r, b): [m1, kc, Co]
    let wr ← reshape (← slice w 4 0 1) [Ci, Co, m1, kc]
    let wi ← reshape (← slice w 4 1 2) [Ci, Co, m1, kc]
    let mix (a b : Val) : B Val := dot a b [0, 2] [2, 3] [1] [0]
    let yr ← sub (← mix xr wr) (← mix xi wi)
    let yi ← add (← mix xr wi) (← mix xi wr)
    -- inverse rows: [N, kc, Co]
    let ur ← sub (← dot cosR yr [] [] [1] [0]) (← dot sinR yi [] [] [1] [0])
    let ui ← add (← dot cosR yi [] [] [1] [0]) (← dot sinR yr [] [] [1] [0])
    -- inverse columns: [N, Co, M]
    let o ← sub (← dot ur invC [] [] [1] [0]) (← dot ui invS [] [] [1] [0])
    noGradFno (← reshape (← transpose o [0, 2, 1]) [N * M, Co])

/-- `Lower.forwardFno` on XLA: one program, the weights and the input as arguments. -/
def fnoFwd : BackendCheck.FnoFwd := fun c pw N M x => do
  let outs ← run do
    let mut vs : Std.HashMap String Val := {}
    for (nm, shape, v) in pw do vs := vs.insert nm (← arg shape v)
    let xv ← arg [N * M, c.inC] (Lower.transposeArr c.inC (N * M) x)
    return [← Lower.forwardFno c (fun nm => vs.getD nm default) N M xv]
  return outs.getD 0 .empty

end LMProof.Jax
