import JaxProof.Faithful

/-!
# Gradients as programs

StableHLO has no automatic differentiation: JAX differentiates a function
before lowering it, and hands XLA a program that already computes the
gradients. This file does the same for the ProofFormer block. `lossAndGrad`
builds one program that computes the block's output, the mean squared error
against a target, and the gradient of that loss with respect to every
parameter, by reverse mode written out for the block: each step is the
vector–Jacobian product of the forward operation it undoes, the same ones
ProofFormer's tape uses (`ProofFormer.AD`).

* The forward part is literally `BlockT.run` on the tracing backend
  (`lossAndGrad_y`), so `eval_run_block` covers it: the output the gradients
  are taken of is the proved block.
* The backward part is checked against the tape, which is checked against
  central finite differences and against torch's autograd (`proofformer-train`,
  `proofformer-torch-check`).
* `adamStep` is one AdamW step over a batch as one program: the parameters and
  the optimiser's moments go in, the updated ones and the loss come out. The
  step count enters only through two scalars, so every step runs the same
  compiled program.

Shapes: model width `d`, key width `k`, hidden width `h`, `n` tokens.

Core Lean only.
-/

namespace JaxProof

open ProofFormer ProofFormer.Backend

/-- Naturals as floats (Lean's core has no `NatCast Float`). -/
instance (priority := low) : NatCast Float := ⟨Nat.toFloat⟩

namespace Grad

variable {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α] [OfNat α 1] [NatCast α]

/-- `aᵀ b`: `[m, n] × [m, d] → [n, d]`. -/
def dotTN {n m d : Nat} (a : Hlo α [m, n]) (b : Hlo α [m, d]) : Hlo α [n, d] :=
  .dotNN (.transpose a) b

/-- What `lossAndGrad` computes. -/
structure Out (α : Type) (d k h n : Nat) where
  /-- The block's output. -/
  y : Hlo α [n, d]
  /-- `Σ (y - t)² / (n d)`. -/
  loss : Hlo α []
  /-- The loss's gradient with respect to each parameter. -/
  grads : BlockT (Hlo α) d k h

/-- The block's output, its mean squared error against `t`, and the gradients,
as programs sharing their intermediate values. -/
def lossAndGrad {d k h n : Nat} (blk : BlockT (Hlo α) d k h) (scale : α) (xs t : Hlo α [n, d]) :
    Out α d k h n :=
  -- Forward: the steps of `BlockT.run`, named.
  let qs := linear (T := Hlo α) blk.wq xs
  let ks := linear (T := Hlo α) blk.wk xs
  let vs := linear (T := Hlo α) blk.wv xs
  let p := softmaxRows (T := Hlo α) scale (scores (T := Hlo α) qs ks)
  let ys := Backend.add (T := Hlo α) xs (mix (T := Hlo α) p vs)
  let a₁ := addBias (T := Hlo α) (linear (T := Hlo α) blk.w₁ ys) blk.b₁
  let hid := Backend.relu (T := Hlo α) a₁
  let y := Backend.add (T := Hlo α) ys (addBias (T := Hlo α) (linear (T := Hlo α) blk.w₂ hid) blk.b₂)
  -- The loss.
  let numel : α := Nat.cast (n * d)
  let e := Hlo.sub y t
  let loss := Hlo.div (.sum0 (.sum0 (.mul e e))) (.splat [] numel)
  -- Backward. `dy` is the loss's gradient with respect to `y`.
  let dy := Hlo.mul e (.splat _ ((1 + 1) * 1 / numel))
  -- y = ys + (hid w₂ᵀ + b₂)
  let db₂ := Hlo.sum0 dy
  let dw₂ := dotTN dy hid
  let dhid := Hlo.dotNN dy blk.w₂
  -- hid = relu a₁,  a₁ = ys w₁ᵀ + b₁
  let da₁ := Hlo.selectPos a₁ dhid
  let db₁ := Hlo.sum0 da₁
  let dw₁ := dotTN da₁ ys
  let dys := Hlo.add dy (.dotNN da₁ blk.w₁)
  -- ys = xs + p vs
  let dp := Hlo.dotNT dys vs
  let dvs := dotTN p dys
  -- p = softmax(s / scale) by rows
  let dots := Hlo.rowSum (.mul dp p)
  let ds := Hlo.div (.mul p (.sub dp (.bcastCol dots))) (.splat _ scale)
  -- s = qs ksᵀ
  let dqs := Hlo.dotNN ds ks
  let dks := dotTN ds qs
  -- qs = xs wqᵀ, and so on
  { y, loss,
    grads := { wq := dotTN dqs xs, wk := dotTN dks xs, wv := dotTN dvs xs,
               w₁ := dw₁, b₁ := db₁, w₂ := dw₂, b₂ := db₂ } }

/-- The output the gradients are taken of is the block, exactly: the forward
part of the program is `BlockT.run` on the tracing backend, so
`Hlo.eval_run_block` says it means `Block.run`. -/
theorem lossAndGrad_y {d k h n : Nat} (blk : BlockT (Hlo α) d k h) (scale : α) (xs t : Hlo α [n, d]) :
    (lossAndGrad blk scale xs t).y = blk.run scale xs := rfl

/-- So the output's meaning is the proved block, for a block loaded from
ProofFormer's. -/
theorem eval_lossAndGrad_y {d k h n : Nat} (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α)
    (xs : Vec n (Vec d α)) (t : Hlo α [n, d]) :
    Hlo.eval (lossAndGrad (BlockT.ofBlock (T := Hlo α) blk) scale
      (ofDense (T := Hlo α) (s := [n, d]) xs) t).y =
      blk.run (softmax scale) ProofFormer.relu xs := by
  rw [lossAndGrad_y]
  exact Hlo.eval_run_block blk scale xs

/-! ## Training -/

/-- Combine two blocks of programs field by field. -/
def zipBlock {d k h : Nat} (f : {s : List Nat} → Hlo α s → Hlo α s → Hlo α s)
    (a b : BlockT (Hlo α) d k h) : BlockT (Hlo α) d k h where
  wq := f a.wq b.wq
  wk := f a.wk b.wk
  wv := f a.wv b.wv
  w₁ := f a.w₁ b.w₁
  b₁ := f a.b₁ b.b₁
  w₂ := f a.w₂ b.w₂
  b₂ := f a.b₂ b.b₂

/-- Apply a program transformer to every field. -/
def mapBlock {d k h : Nat} (f : {s : List Nat} → Hlo α s → Hlo α s)
    (a : BlockT (Hlo α) d k h) : BlockT (Hlo α) d k h :=
  zipBlock (fun x _ => f x) a a

/-- The mean loss and mean gradient over a batch of `(input, target)` pairs,
summed in batch order. -/
def batchLossAndGrad {d k h n : Nat} (blk : BlockT (Hlo α) d k h) (scale : α)
    (data : List (Hlo α [n, d] × Hlo α [n, d])) : Hlo α [] × BlockT (Hlo α) d k h :=
  let outs := data.map fun (x, t) => lossAndGrad blk scale x t
  let kk : α := Nat.cast data.length
  match outs with
  | [] => (.splat [] 0, mapBlock (fun _ => .splat _ 0) blk)
  | o :: rest =>
    let l := rest.foldl (fun acc o => Hlo.add acc o.loss) o.loss
    let g := rest.foldl (fun acc o => zipBlock Hlo.add acc o.grads) o.grads
    (.div l (.splat [] kk), mapBlock (fun x => .div x (.splat _ kk)) g)

/-- AdamW's hyperparameters, and the step's bias corrections `c₁ = 1 - β₁ᵗ`,
`c₂ = 1 - β₂ᵗ`, which change every step (they are arguments of the printed
program, so the program does not). -/
structure AdamArgs (α : Type) where
  lr : α
  β₁ : α
  β₂ : α
  ε : α
  wd : α
  c₁ : α
  c₂ : α

/-- One AdamW step on the batch's mean gradient, written in the order
ProofFormer's trainer (`ProofFormer.Train.Adam.step`) computes it. Returns the
batch's mean loss, the new parameters and the new moments. -/
def adamStep {d k h n : Nat} (w m v : BlockT (Hlo α) d k h) (scale : α)
    (data : List (Hlo α [n, d] × Hlo α [n, d])) (o : AdamArgs α) :
    Hlo α [] × BlockT (Hlo α) d k h × BlockT (Hlo α) d k h × BlockT (Hlo α) d k h :=
  let (l, g) := batchLossAndGrad w scale data
  let c {s : List Nat} (x : α) : Hlo α s := .splat s x
  let m' := zipBlock (fun m g => .add (.mul (c o.β₁) m) (.mul (c (GradOps.sub 1 o.β₁)) g)) m g
  let v' := zipBlock (fun v g => .add (.mul (c o.β₂) v) (.mul (.mul (c (GradOps.sub 1 o.β₂)) g) g)) v g
  let upd := zipBlock (fun m v => .div (.div m (c o.c₁)) (.add (.sqrt (.div v (c o.c₂))) (c o.ε))) m' v'
  let w' := zipBlock (fun w u => .sub w (.mul (c o.lr) (.add u (.mul (c o.wd) w)))) w upd
  (l, w', m', v')

end Grad

end JaxProof
