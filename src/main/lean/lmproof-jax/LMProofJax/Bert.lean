import LMProofJax.Ops
import LMProof.BertLower
import LMProof.VitLower

/-!
# BERT (A5) as StableHLO

`encOps : Lower.EncOps B Val`: the encoder's extra operations, traced into the
same program as `Lower.Ops`.

* `bias`: `broadcast_in_dim` of the bias row, then `add`.
* `layerNorm`: mean and biased variance by `reduce`, `rsqrt` of `var + eps`.
* `gelu`: `x · (1 + erf(x/√2)) / 2` with CHLO's `erf`, which XLA lowers.
* `attentionBi`: `attention`'s program without the causal mask.
* ViT (A6, `Lower.VitOps`): `catRows` is `concatenate` along dimension 0,
  `view` is `reshape`.

Forward only: every result is recorded as `noGrad`, so `grad` through a BERT or ViT
panics instead of returning a wrong gradient.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradBert (v : Val) : B Val := do
  record v (.noGrad "BERT") []
  return v

instance encOps : Lower.EncOps B Val where
  bias rows o x b := do noGradBert (← add x (← bcast b [1] [rows, o]))
  layerNorm eps rows d x w b := do
    let s := [rows, d]
    let inv := ← splat [rows] (1 / d.toFloat)
    let mu ← mul (← sum x [1]) inv
    let xc ← sub x (← bcast mu [0] s)
    let var ← mul (← sum (← mul xc xc) [1]) inv
    let r ← unop "rsqrt" (← add var (← splat [rows] eps))
    let y ← mul xc (← bcast r [0] s)
    noGradBert (← add (← mul y (← bcast w [1] s)) (← bcast b [1] s))
  gelu x := do
    let s := x.shape
    let e ← emit s s!"chlo.erf {(← mul x (← splat s (1 / Float.sqrt 2))).name} : {ty s} -> {ty s}"
    noGradBert (← mul (← mul x (← splat s 0.5)) (← add e (← splat s 1)))
  attentionBi batch n nh hd q k v := do
    let s := [batch, nh, n, n]
    let heads (t : Val) : B Val := do transpose (← reshape t [batch, n, nh, hd]) [0, 2, 1, 3]
    let qt ← heads q
    let kt ← heads k
    let vt ← heads v
    let sc ← mul (← dot qt kt [0, 1] [0, 1] [3] [3]) (← splat s (1 / Float.sqrt hd.toFloat))
    let e ← exp (← sub sc (← bcast (← maxOf sc [3]) [0, 1, 2] s))
    let p ← div e (← bcast (← sum e [3]) [0, 1, 2] s)
    let o ← dot p vt [0, 1] [0, 1] [3] [2]
    noGradBert (← reshape (← transpose o [0, 2, 1, 3]) [batch * n, nh * hd])

instance vitOps : Lower.VitOps B Val where
  catRows _ _ _ a b := do noGradBert (← concat a b 0)
  view rows cols x := do noGradBert (← reshape x [rows, cols])

end LMProof.Jax
