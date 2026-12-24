import ProofFormer.Lens
import ProofFormer.Train

/-!
# Checkpoints: the gradient training uses

The review points for "the gradient that ProofFormer's training computes is the
derivative of its loss". Each section shows what Lean checked and what to look at.
The theorems over ℝ (`lossAndGrad_hasFDerivAt` and the backward map of each
operation, in `Proofs/Autodiff.lean` and `Proofs/Vjp.lean`) need Mathlib and are
checked by the package build; the checkpoints here are the core-Lean half: the
wiring theorems, and the running code on `Float`.
-/

namespace ProofFormer.Checkpoints.Gradients

open ProofFormer ProofFormer.AD ProofFormer.Train ProofFormer.TensorSuite

/-! ## Checkpoint: The backward pass does the chain rule on any graph
`backwardOf_sound` is the wiring theorem: if each node's backward map is right,
the tape's backward pass gives every node its gradient, even when a value is read
twice (the residual stream). The axioms should be the standard three, and no `sorryAx`. -/

#check @backwardOf_sound
#print axioms backwardOf_sound

/-! ## Checkpoint: Backprop through a stack of layers is lens composition
`backward_stack`: recording a stack of layers on the tape and running the tape's
backward pass gives the composite lens's backward map. Below, the same three
layers (×2, +3, square) both ways at x = 1.5: d/dx (2x + 3)² = 4(2x + 3) = 24. -/

#print axioms Lens.backward_stack

def layers : List (Lens Float Float Float Float) :=
  [⟨(2 * ·), fun _ g => 2 * g⟩, ⟨(· + 3), fun _ g => g⟩, ⟨fun x => x * x, fun x g => 2 * x * g⟩]

def viaTape : Float := (backwardOf (fun _ => 0) (· + ·) 1 (Lens.tape layers 1.5))[0]!
def viaLens : Float := (Lens.stack layers).bwd 1.5 1

#eval (viaTape, viaLens)
#guard viaTape == viaLens && viaLens == 24

/-! ## Checkpoint: The tape's forward value is the block, bit for bit
`lossAndGrad_forward` proves it for any buffer; here it is run on `Float` for 5
random blocks and 4 inputs each. The largest difference should print as 0. -/

def forwardDiff : Float := Id.run do
  let mut worst : Float := 0
  for seed in [0:5] do
    let blk := randBlock seed 0.5
    for x in batch seed 4 do
      let (y, _, _) := lossAndGrad blk scale x (Flat.map (fun _ => 0) x.data)
      worst := max worst (maxDiff [N, D] (Backend.toDense (T := Flat) y) (Backend.toDense (T := Flat) (blk.run scale x)))
  return worst

#eval sci forwardDiff
#guard forwardDiff == 0

/-! ## Checkpoint: On Float, gradients match central differences
Rounding is not proved, so this stays a test: the largest relative error between
the tape's gradient and a central difference (step 1e-5), over every fourth
coordinate of all seven weight tensors, for 4 cases. It must be below 1e-6; it has been about 2e-7. -/

def gradWorst : Float := Id.run do
  let mut worst : Float := 0
  for seed in [0:2] do
    let blk := randBlock seed 0.5
    let teacher := randBlock (seed + 100) 1.0
    for x in batch seed 2 do
      worst := max worst (gradCheck blk x (teacher.run scale x).data)
  return worst

#eval sci gradWorst
#guard gradWorst < 1e-6

/-! ## Checkpoint: Training with these gradients lowers the loss
A student block imitating a random teacher with AdamW, 100 steps. The loss
should fall at every printed step. -/

def curve : List (Nat × Float) := train 100 25 0.01

#eval curve.map fun (s, l) => s!"step {s}: {sci l}"
#guard (curve.zip curve.tail).all fun (a, b) => b.2 < a.2

end ProofFormer.Checkpoints.Gradients
