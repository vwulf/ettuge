import LMProofJax.Builder
import LMProof.Ops
import Std.Data.HashMap

/-!
# The decoder's operations as StableHLO, and their gradients

`ops : Lower.Ops B Val`: each operation of the A1 decoder traced to StableHLO,
in the same arithmetic as `LMProof.Kernels` (the same formulas, in XLA's
summation order). `Lower.forward` over it builds the whole decoder as one
program, LoRA included, since `Lower.Net.withAdapters` only uses `Ops`.

`grad loss wrt` traces the backward pass: it walks the tape `ops` keeps in
reverse and emits each operation's vector–Jacobian product, the same ones
lmproof's tape uses (`LMProof.Model`), so the loss and every gradient come out of
one XLA program.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

/-- RoPE on `batch · n` rows: rotate `(x[i], x[i + hd/2])` of every head by the
tables `cos`, `sin`, broadcast to `batch × n × heads × hd/2`. With `-sin` it
rotates back, which is its gradient. -/
def ropeCore (batch n heads hd : Nat) (x cos sin : Val) : B Val := do
  let half := hd / 2
  let x4 ← reshape x [batch, n, heads, hd]
  let x1 ← slice x4 3 0 half
  let x2 ← slice x4 3 half hd
  let y1 ← sub (← mul x1 cos) (← mul x2 sin)
  let y2 ← add (← mul x2 cos) (← mul x1 sin)
  reshape (← concat y1 y2 3) [batch * n, heads * hd]

/-- `batch × nkv × n × hd` key or value heads repeated for the `nh / nkv` query
heads that read each: query head `h` reads `h / (nh / nkv)`. -/
def expandKv (batch n nh nkv hd : Nat) (t : Val) : B Val := do
  let t4 ← transpose (← reshape t [batch, n, nkv, hd]) [0, 2, 1, 3]
  let t5 ← bcast t4 [0, 1, 3, 4] [batch, nkv, nh / nkv, n, hd]
  reshape t5 [batch, nh, n, hd]

/-- The gradient of `expandKv`: sum each group's heads back into its key or
value head, as `rows × (nkv · hd)`. -/
def foldKv (batch n nh nkv hd : Nat) (t : Val) : B Val := do
  let s ← sum (← reshape t [batch, nkv, nh / nkv, n, hd]) [2]
  reshape (← transpose s [0, 2, 1, 3]) [batch * n, nkv * hd]

/-- A mixture-of-experts layer as one dense program: the router's softmax;
expert `e` is among row `r`'s top `k` when fewer than `k` experts beat it
(a larger probability, or an equal one at a lower index, as `Moe.topK`); the
chosen probabilities renormalised, zero elsewhere; then every expert on every
row, weighted. It is `Moe.layerDense`, which `Moe.dispatch_eq_dense` shows
equals the sparse dispatch. Each expert runs on all rows: for small checks. -/
def moeDense (rows d E k : Nat) (h router : Val) (w1 w3 w2 : Array Val) : B (Val × Val) := do
  let s := [rows, E]
  let logits ← dot h router [] [] [1] [1]
  let e ← exp (← sub logits (← bcast (← maxOf logits [1]) [0] s))
  let p ← div e (← bcast (← sum e [1]) [0] s)
  let s3 := [rows, E, E]
  let mine ← bcast p [0, 1] s3
  let other ← bcast p [0, 2] s3
  let beats ← add (← compareF "GT" other mine)
    (← mul (← compareF "EQ" other mine) (← indexLess s3 2 1))
  let mask ← compareF "LT" (← sum beats [2]) (← splat s k.toFloat)
  let chosen ← mul p mask
  let wts ← div chosen (← bcast (← sum chosen [1]) [0] s)
  let mut out ← splat [rows, d] 0
  for j in [0:E] do
    let one ← splat [rows, f1 w1 j] 1
    let g ← dot h w1[j]! [] [] [1] [1]
    let sig ← div one (← add one (← exp (← neg g)))
    let m ← mul (← mul g sig) (← dot h w3[j]! [] [] [1] [1])
    let y ← dot m w2[j]! [] [] [1] [1]
    let wj ← bcast (← reshape (← slice wts 1 j (j + 1)) [rows]) [0] [rows, d]
    out ← add out (← mul y wj)
  record out (.noGrad "moe") [h]
  return (out, logits)
where f1 (w : Array Val) (j : Nat) : Nat := (w[j]!).shape.getD 0 0

instance ops : Lower.Ops B Val where
  embed _ ids E := do
    let idf ← arg [ids.size, 1] ⟨ids.map (·.toFloat)⟩
    let idi ← toInt idf
    let y ← gather E idi
    record y (.embed idi (E.shape.getD 0 0) E) [E]
    return y
  linear _ _ _ W x := do
    let y ← dot x W [] [] [1] [1]
    record y (.linear W x) [W, x]
    return y
  rmsnorm eps rows d x w := do
    let ss ← sum (← mul x x) [1]
    let ms ← div ss (← splat [rows] d.toFloat)
    let inv ← div (← splat [rows] 1) (← sqrt (← add ms (← splat [rows] eps)))
    let y ← mul (← mul x (← bcast inv [0] [rows, d])) (← bcast w [1] [rows, d])
    record y (.rmsnorm x w inv) [x, w]
    return y
  rope theta rows n heads hd x := do
    let batch := rows / n
    let half := hd / 2
    let (cs, sn) := ropeTables theta n hd
    let s4 := [batch, n, heads, half]
    let cos ← bcast (← arg [n, half] cs) [1, 3] s4
    let sin ← bcast (← arg [n, half] sn) [1, 3] s4
    let y ← ropeCore batch n heads hd x cos sin
    record y (.rope batch n heads hd cos (← neg sin)) [x]
    return y
  attention batch n nh nkv hd q k v := do
    let s := [batch, nh, n, n]
    let qt ← transpose (← reshape q [batch, n, nh, hd]) [0, 2, 1, 3]
    let kt ← expandKv batch n nh nkv hd k
    let vt ← expandKv batch n nh nkv hd v
    let scale := 1 / Float.sqrt hd.toFloat
    let sc ← causal (← mul (← dot qt kt [0, 1] [0, 1] [3] [3]) (← splat s scale)) 2 3
    let e ← exp (← sub sc (← bcast (← maxOf sc [3]) [0, 1, 2] s))
    let p ← div e (← bcast (← sum e [3]) [0, 1, 2] s)
    let o ← dot p vt [0, 1] [0, 1] [3] [2]
    let y ← reshape (← transpose o [0, 2, 1, 3]) [batch * n, nh * hd]
    record y (.attention batch n nh nkv hd scale qt kt vt p) [q, k, v]
    return y
  swiglu g u := do
    let one ← splat g.shape 1
    let sig ← div one (← add one (← exp (← neg g)))
    let y ← mul (← mul g sig) u
    record y (.swiglu g u sig) [g, u]
    return y
  add a b := do
    let y ← add a b
    record y (.add a b) [a, b]
    return y
  scale k x := do
    let y ← mul x (← splat x.shape k)
    record y (.scale k x) [x]
    return y
  crossEntropy rows vocab targets L := do
    let ti ← toInt (← arg [rows, 1] ⟨targets.map (·.toFloat)⟩)
    let oh ← onehot ti 1 [0, 1] [rows, vocab]
    let mx ← maxOf L [1]
    let e ← exp (← sub L (← bcast mx [0] [rows, vocab]))
    let z ← sum e [1]
    let per ← sub (← add mx (← log z)) (← sum (← mul L oh) [1])
    let y ← reshape (← div (← sum per [0]) (← splat [] rows.toFloat)) [1]
    let probs ← div e (← bcast z [0] [rows, vocab])
    record y (.crossEntropy rows probs oh) [L]
    return y
  moe rows d _ E k h router w1 w3 w2 := moeDense rows d E k h router w1 w3 w2

/-- The vector–Jacobian product of one tape entry: the cotangent `g` of its
output, as cotangents of the values it was made from. -/
def vjp (e : Entry) (g : Val) : B (List (Val × Val)) := do
  match e.how, e.inputs with
  | .embed ids vocab E, _ =>
    let oh ← onehot ids 1 [0, 1] [ids.shape.getD 0 0, vocab]
    return [(E, ← dot oh g [] [] [0] [0])]
  | .linear W x, _ =>
    return [(x, ← dot g W [] [] [1] [0]), (W, ← dot g x [] [] [0] [0])]
  | .rmsnorm x w inv, _ =>
    let rows := x.shape.getD 0 0
    let d := x.shape.getD 1 0
    let invB ← bcast inv [0] [rows, d]
    let gw ← mul g (← bcast w [1] [rows, d])
    let dw ← sum (← mul (← mul g x) invB) [0]
    -- dx = inv · gw − x · inv³ · (Σ gw ⊙ x) / d
    let s ← sum (← mul gw x) [1]
    let inv3 ← mul (← mul inv inv) inv
    let k ← div (← mul inv3 s) (← splat [rows] d.toFloat)
    let dx ← sub (← mul gw invB) (← mul x (← bcast k [0] [rows, d]))
    return [(x, dx), (w, dw)]
  | .rope batch n heads hd cos negSin, [x] =>
    return [(x, ← ropeCore batch n heads hd g cos negSin)]
  | .attention batch n nh nkv hd scale qt kt vt p, [q, k, v] =>
    let s := [batch, nh, n, n]
    let gt ← transpose (← reshape g [batch, n, nh, hd]) [0, 2, 1, 3]
    let dp ← dot gt vt [0, 1] [0, 1] [3] [3]
    let dvt ← dot p gt [0, 1] [0, 1] [2] [2]
    let rs ← sum (← mul p dp) [3]
    let ds ← mul (← mul p (← sub dp (← bcast rs [0, 1, 2] s))) (← splat s scale)
    let dqt ← dot ds kt [0, 1] [0, 1] [3] [2]
    let dkt ← dot ds qt [0, 1] [0, 1] [2] [2]
    let dq ← reshape (← transpose dqt [0, 2, 1, 3]) [batch * n, nh * hd]
    return [(q, dq), (k, ← foldKv batch n nh nkv hd dkt), (v, ← foldKv batch n nh nkv hd dvt)]
  | .swiglu gate u sig, _ =>
    let one ← splat gate.shape 1
    let du ← mul g (← mul gate sig)
    -- silu'(g) = σ(g) · (1 + g · (1 − σ(g)))
    let d ← mul sig (← add one (← mul gate (← sub one sig)))
    return [(gate, ← mul (← mul g u) d), (u, du)]
  | .add a b, _ => return [(a, g), (b, g)]
  | .scale k x, _ => return [(x, ← mul g (← splat g.shape k))]
  | .crossEntropy rows probs oh, [_] =>
    let vocab := probs.shape.getD 1 0
    let k ← div (← reshape g []) (← splat [] rows.toFloat)
    let dl ← mul (← sub probs oh) (← bcast k [] [rows, vocab])
    return [(e.inputs.headD default, dl)]
  | .noGrad what, _ => panic! s!"LMProof.Jax.grad: no gradient through {what} yet"
  | _, _ => return []

/-- The gradient of the one-entry `loss` with respect to each of `wrt`, traced
from the tape (zeros for a value `loss` does not depend on). -/
def grad (loss : Val) (wrt : List Val) : B (List Val) := do
  let tape := (← get).tape
  let mut cot : Std.HashMap String Val := {}
  cot := cot.insert loss.name (← splat loss.shape 1)
  for e in tape.reverse do
    if let some g := cot[e.out.name]? then
      for (v, dv) in ← vjp e g do
        match cot[v.name]? with
        | some a => cot := cot.insert v.name (← add a dv)
        | none => cot := cot.insert v.name dv
  wrt.mapM fun w => match cot[w.name]? with
    | some g => pure g
    | none => splat w.shape 0

/-- A model's parameters as function arguments, in `Config.params` order. -/
def params (c : Config) (ps : Params) : B (Array Val) :=
  (c.specs.zip ps).mapM fun ((_, shape), a) => arg shape a

end LMProof.Jax
