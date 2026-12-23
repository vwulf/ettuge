import LMProofJax.Bert
import LMProofJax.Mla
import LMProofJax.Mamba
import LMProof.DitLower
import LMProof.BackendCheck

/-!
# Stable Diffusion 3's transformer (A10) as StableHLO

`ditOps : Lower.DitOps B Val`, traced into the same program as `Lower.Ops`:

* `modulate`: mean and biased variance by `reduce`, `rsqrt` of `var + 1e-6`,
  then `· (1 + scale) + shift` with the rows broadcast down;
* `gated`: `x + g ⊙ y`, `g` broadcast down;
* `geluTanh`: `x/2 · (1 + tanh(√(2/π) (x + 0.044715 x³)))` with StableHLO's `tanh`.

Forward only, like BERT: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradDit (v : Val) : B Val := do
  record v (.noGrad "DiT") []
  return v

/-- A `1 × d` row (or a `d` vector) broadcast to `rows × d`. -/
def rowDown (r : Val) (rows d : Nat) : B Val := do
  bcast (← reshape r [d]) [1] [rows, d]

instance ditOps : Lower.DitOps B Val where
  modulate rows d x scale shift := do
    let s := [rows, d]
    let inv ← splat [rows] (1 / d.toFloat)
    let mu ← mul (← sum x [1]) inv
    let xc ← sub x (← bcast mu [0] s)
    let var ← mul (← sum (← mul xc xc) [1]) inv
    let r ← unop "rsqrt" (← add var (← splat [rows] 1e-6))
    let y ← mul xc (← bcast r [0] s)
    let k ← add (← rowDown scale rows d) (← splat s 1)
    noGradDit (← add (← mul y k) (← rowDown shift rows d))
  gated rows d x g y := do noGradDit (← add x (← mul (← rowDown g rows d) y))
  geluTanh x := do
    let s := x.shape
    let kBeta := 1.41421356237309504880 * 1.12837916709551257390 * 0.5
    let inner ← mul (← splat s kBeta) (← add x (← mul (← splat s 0.044715) (← mul x (← mul x x))))
    noGradDit (← mul (← mul (← splat s 0.5) x) (← add (← splat s 1) (← unop "tanh" inner)))

/-- `Lower.forwardDit` (or, with guidance, `Lower.guidedDit`) on XLA for a
square `H × H` latent: one program, the weights and inputs as arguments. -/
def ditRun (c : Dit.Config) (w : Std.HashMap String FloatArray) : BackendCheck.DitRun :=
  let prog (H : Nat) (x : FloatArray) (t : Float) (texts : List (FloatArray × FloatArray)) (g : Float) : IO FloatArray := do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in Lower.ditSpecs c do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      let wf := fun nm => vs.getD nm default
      let p := c.patch
      let xv ← arg [c.inC * H * (H / p), p] x
      let tv ← arg [1, 256] (Dit.timestepEmb t)
      let mut ts := #[]
      for (ctx, pooled) in texts do
        let m := ctx.size / c.jointDim
        ts := ts.push (m, ← arg [m, c.jointDim] ctx, ← arg [1, c.pooledDim] pooled)
      match ts.toList with
      | [(m, cU, pU), (_, cC, pC)] => return [← Lower.guidedDit c wf H H m g xv tv cU pU cC pC]
      | _ =>
        let (m, cv, pv) := ts[0]!
        return [← Lower.forwardDit c wf H H m xv tv cv pv]
    return outs.getD 0 .empty
  { velocity := fun H x t ctx pooled => prog H x t [(ctx, pooled)] 0
    guided := fun H g x t cU pU cC pC => prog H x t [(cU, pU), (cC, pC)] g }

end LMProof.Jax
