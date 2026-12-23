import LMProofJax.Bert
import LMProofJax.Mla
import LMProofJax.Mamba
import LMProof.EgnnLower
import LMProof.BackendCheck

/-!
# The VN-EGNN (A12) as StableHLO

`egnnOps : Lower.EgnnOps B Val`: the graph-wide LayerNorm and the row
lengths by `reduce`, `CoorsNorm` with `maximum`, and the mean over each
destination's edges as a `dot_general` with `Lower.meanMatrix` (`1/deg` at
each edge, made on the host and passed as an argument). The gathers are
`Ops.embed`'s. Forward only, like BERT: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradEgnn (v : Val) : B Val := do
  record v (.noGrad "EGNN") []
  return v

instance egnnOps : Lower.EgnnOps B Val where
  graphNorm F x w b := do
    let s := x.shape
    let inv ← splat [] (1 / (s.foldl (· * ·) 1).toFloat)
    let mu ← mul (← sum x [0, 1]) inv
    let xc ← sub x (← bcast mu [] s)
    let sd ← add (← sqrt (← mul (← sum (← mul xc xc) [0, 1]) inv)) (← splat [] 1e-5)
    let y ← div xc (← bcast sd [] s)
    noGradEgnn (← add (← mul y (← bcast (← reshape w [F]) [1] s)) (← bcast (← reshape b [F]) [1] s))
  rowNorm rows _ x := do
    noGradEgnn (← reshape (← sqrt (← sum (← mul x x) [1])) [rows, 1])
  coors rows dir dist w scale := do
    let nrm ← binop "maximum" dist (← splat [rows, 1] 1e-8)
    let s := [rows, 3]
    let u ← div dir (← bcast (← reshape nrm [rows]) [0] s)
    let k ← mul (← bcast (← reshape scale []) [] s) (← bcast (← reshape w [rows]) [0] s)
    noGradEgnn (← mul u k)
  scatterMean Nd _ dst x := do
    let A ← arg [Nd, dst.size] (Lower.meanMatrix Nd dst)
    noGradEgnn (← dot A x [] [] [1] [0])

/-- `Lower.forwardEgnn` on XLA: one program, the weights and inputs as arguments. -/
def egnnFwd : BackendCheck.EgnnFwd := fun ws na nv xa pa xv pv aa => do
  let c := Egnn.apholo
  let outs ← run do
    let mut vs : Std.HashMap String Val := {}
    for (nm, shape, v) in ws do vs := vs.insert nm (← arg shape v)
    let o ← Lower.forwardEgnn c (fun nm => vs.getD nm default) na nv (← arg [na, c.inputC] xa) (← arg [na, 3] pa)
      (← arg [nv, c.inputC] xv) (← arg [nv, 3] pv) aa
    return [o.segmentation, o.posV, o.xV, o.confidence]
  return { segmentation := outs.getD 0 .empty, posV := outs.getD 1 .empty, xV := outs.getD 2 .empty,
           confidence := outs.getD 3 .empty }

end LMProof.Jax
