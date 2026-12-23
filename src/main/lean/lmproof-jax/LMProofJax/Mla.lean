import LMProofJax.Ops
import LMProof.MlaLower

/-!
# MLA (A4) as StableHLO

`mlaOps : Lower.MlaOps B Val`: the operations the absorbed DeepSeek-V3
decoder needs beyond `Lower.Ops`, traced into the same program.

* `narrow`, `concat`, `transpose`: `slice`, `concatenate`, `transpose`.
* `ropeWith`: the tables as arguments, broadcast; interleaved pairs from a
  `[…, half, 2]` reshape.
* `attentionQK`: `attention`'s program with key width `dk`, value width `dv`
  and the scale as given.
* `moeDs`: DeepSeek's routing as one dense program. Every choice is a rank:
  an entry is among the top `t` of its set when fewer than `t` entries beat it
  (larger, or equal at a lower index, as `Moe.topK`). The top two of each group
  give the group's score, the top `topk_group` groups are kept, the top `k`
  experts among the kept ones are chosen, all with `compare` and `reduce`.
  Every expert then runs on every row, weighted (zero where not chosen), plus
  the shared expert: `Moe.dispatch_eq_dense` ties this to the sparse layer.

Forward only: every result is recorded as `noGrad`, so `grad` through an MLA
model panics instead of returning a wrong gradient.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

/-- `a` where `cond` (`0`/`1`) is `1`, else `b`. -/
def selectWhere (cond a b : Val) : B Val := do
  let s := a.shape
  let z ← splat s 0
  let c ← emit s s!"stablehlo.compare NE, {cond.name}, {z.name}, FLOAT : ({ty s}, {ty s}) -> {ty s "i1"}"
  emit s s!"stablehlo.select {c.name}, {a.name}, {b.name} : ({ty s "i1"}, {ty s}, {ty s}) -> {ty s}"

/-- `1` where entry `i` of the last dimension (`t` wide) of `x` is among the top
`t'` of its row, else `0`: fewer than `t'` entries beat it. `x` is `pre ++ [t]`. -/
def topMask (x : Val) (top : Nat) : B Val := do
  let pre := x.shape.dropLast
  let t := x.shape.getLast?.getD 0
  let r := pre.length
  let s3 := pre ++ [t, t]
  let mine ← bcast x ((List.range r) ++ [r]) s3
  let other ← bcast x ((List.range r) ++ [r + 1]) s3
  let beats ← add (← compareF "GT" other mine) (← mul (← compareF "EQ" other mine) (← indexLess s3 (r + 1) r))
  compareF "LT" (← sum beats [r + 1]) (← splat x.shape top.toFloat)

def noGrad (v : Val) : B Val := do
  record v (.noGrad "MLA") []
  return v

instance mlaOps : Lower.MlaOps B Val where
  narrow _ _ c₀ k x := do noGrad (← slice x 1 c₀ (c₀ + k))
  concat _ _ _ x y := do noGrad (← concat x y 1)
  transpose _ _ x := do noGrad (← transpose x [1, 0])
  ropeWith rows n heads hd cs sn il x := do
    let batch := rows / n
    let half := hd / 2
    let s4 := [batch, n, heads, half]
    let cos ← bcast (← arg [n, half] cs) [1, 3] s4
    let sin ← bcast (← arg [n, half] sn) [1, 3] s4
    let (x1, x2) ← if il then do
        let x5 ← reshape x [batch, n, heads, half, 2]
        pure (← reshape (← slice x5 4 0 1) s4, ← reshape (← slice x5 4 1 2) s4)
      else do
        let x4 ← reshape x [batch, n, heads, hd]
        pure (← slice x4 3 0 half, ← slice x4 3 half hd)
    let y1 ← sub (← mul x1 cos) (← mul x2 sin)
    let y2 ← add (← mul x2 cos) (← mul x1 sin)
    noGrad (← reshape (← concat y1 y2 3) [rows, heads * hd])
  attentionQK batch n nh nkv dk dv scale q k v := do
    let s := [batch, nh, n, n]
    let qt ← transpose (← reshape q [batch, n, nh, dk]) [0, 2, 1, 3]
    let kt ← expandKv batch n nh nkv dk k
    let vt ← expandKv batch n nh nkv dv v
    let sc ← causal (← mul (← dot qt kt [0, 1] [0, 1] [3] [3]) (← splat s scale)) 2 3
    let e ← exp (← sub sc (← bcast (← maxOf sc [3]) [0, 1, 2] s))
    let p ← div e (← bcast (← sum e [3]) [0, 1, 2] s)
    let o ← dot p vt [0, 1] [0, 1] [3] [2]
    noGrad (← reshape (← transpose o [0, 2, 1, 3]) [batch * n, nh * dv])
  moeDs c rows h router bias gate up down sg su sd := do
    let E := c.experts
    let G := c.nGroup
    let per := E / G
    let d := c.dModel
    let s := [rows, E]
    let logits ← dot h router [] [] [1] [1]
    let one ← splat s 1
    let scores ← div one (← add one (← exp (← neg logits)))
    let choice ← add scores (← bcast bias [1] s)
    -- Each group's score: the sum of its top two.
    let cg ← reshape choice [rows, G, per]
    let gs ← sum (← mul cg (← topMask cg 2)) [2]
    let keepG ← topMask gs c.topKGroup
    let keep ← reshape (← bcast keepG [0, 1] [rows, G, per]) s
    let masked ← selectWhere keep choice (← splat s (-(1.0 / 0.0)))
    let chosen ← mul scores (← topMask masked c.topK)
    let den ← if c.normTopK then add (← sum chosen [1]) (← splat [rows] 1e-20) else splat [rows] 1
    let wts ← mul (← div chosen (← bcast den [0] s)) (← splat s c.routedScale)
    let mlp (g u dn : Val) : B Val := do
      let a ← dot h g [] [] [1] [1]
      let o ← splat a.shape 1
      let sig ← div o (← add o (← exp (← neg a)))
      dot (← mul (← mul a sig) (← dot h u [] [] [1] [1])) dn [] [] [1] [1]
    let mut out ← mlp sg su sd
    for j in [0:E] do
      let y ← mlp gate[j]! up[j]! down[j]!
      let wj ← bcast (← reshape (← slice wts 1 j (j + 1)) [rows]) [0] [rows, d]
      out ← add out (← mul y wj)
    return (← noGrad out, ← noGrad logits)

end LMProof.Jax
