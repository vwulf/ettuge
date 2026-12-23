import LMProofJax.Bert
import LMProofJax.Mla
import LMProofJax.DeltaNet
import LMProof.EvoformerLower
import LMProof.BackendCheck

/-!
# The Evoformer block (A13) as StableHLO

`evoOps : Lower.EvoOps B Val`: attention batched over groups and heads as
`dot_general`s, the bias `[H, n, n]` broadcast over the groups; the triangle
product as one `dot_general` batched over the channels. Forward only, like
BERT: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradEvo (v : Val) : B Val := do
  record v (.noGrad "Evoformer") []
  return v

instance evoOps : Lower.EvoOps B Val where
  mul a b := do noGradEvo (← Jax.mul a b)
  relu x := do noGradEvo (← binop "maximum" x (← splat x.shape 0))
  attendBias G n H D scale q k v bias := do
    let s := [G, H, n, n]
    let heads (t : Val) : B Val := do transpose (← reshape t [G, n, H, D]) [0, 2, 1, 3]
    let qt ← Jax.mul (← heads q) (← splat [G, H, n, D] scale)
    let sc ← dot qt (← heads k) [0, 1] [0, 1] [3] [3]
    let b ← transpose (← reshape bias [n, n, H]) [2, 0, 1]
    let sc ← add sc (← bcast b [1, 2, 3] s)
    let e ← exp (← sub sc (← bcast (← maxOf sc [3]) [0, 1, 2] s))
    let p ← div e (← bcast (← sum e [3]) [0, 1, 2] s)
    let o ← dot p (← heads v) [0, 1] [0, 1] [3] [2]
    noGradEvo (← reshape (← transpose o [0, 2, 1, 3]) [G * n, H * D])
  triProduct n C outgoing a b := do
    let a3 ← reshape a [n, n, C]
    let b3 ← reshape b [n, n, C]
    -- outgoing: [c, i, j] = Σ_k a[i, k, c] b[j, k, c]; incoming: Σ_k a[k, i, c] b[k, j, c].
    let p ← if outgoing then dot a3 b3 [2] [2] [1] [1] else dot a3 b3 [2] [2] [0] [0]
    noGradEvo (← reshape (← transpose p [1, 2, 0]) [n * n, C])

/-- `Lower.blockEvo` on XLA: one program, the weights and states as arguments. -/
def evoFwd : BackendCheck.EvoFwd := fun ws n s z => do
  let c := Evoformer.esmfold
  let outs ← run do
    let mut vs : Std.HashMap String Val := {}
    for (nm, shape, v) in ws do vs := vs.insert nm (← arg shape v)
    let (s2, z2) ← Lower.blockEvo c (fun nm => vs.getD nm default) n (← arg [n, c.seqDim] s) (← arg [n * n, c.pairDim] z)
    return [s2, z2]
  return (outs.getD 0 .empty, outs.getD 1 .empty)

end LMProof.Jax
