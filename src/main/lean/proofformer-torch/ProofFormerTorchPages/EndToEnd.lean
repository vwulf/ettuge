import ProofFormerTorch.Lowered
import ProofFormerTorch.Fmt

/-!
# ProofFormer on libtorch, end to end

ProofFormer is Laakkonen's Funcformer in Lean: a transformer block written
against an applicative and a counit, so that the token sequence can be a vector,
a tree, a distribution or a function on `[-1, 1]`. The paper
(<https://vwulf.github.io/ettuge/FP/proofformer-paper.pdf>) proves things about
that block. Its tensor half (`ProofFormer.Tensor`, `ProofFormer.Lower`,
`ProofFormer.ChebT`) says how the block becomes a program over a handful of
tensor operations, and proves the lowering steps exact.

This page runs every lowering on libtorch, through torchproof, and then trains
a block with torch's autograd:

1. the vector block, against the proved `Block.run`;
2. a block on a tree, lowered to a tensor of its leaves;
3. the continuous block, as a tensor program on Chebyshev coefficients;
4. training: the teacher–student run of `ProofFormer.Train`, with torch's
   gradients and AdamW in torch ops, against the tape's loss curve.

Every number below was computed by libtorch while Lean elaborated this page.
Each section ends at a checkpoint: a `#guard` that fails the build if the claim
in its heading stops holding.
-/

namespace ProofFormerTorchPages.EndToEnd

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite ProofFormer.TorchBackend
open ProofFormer.TorchBackend.Fmt

/-!
## 1. The vector block

`Torch s` is a Float64 libtorch tensor of shape `s`, and `Backend Torch Float`
runs each of the block's seven operations as one libtorch call. Here is one
block, random weights, six tokens of width four:
-/

def g₀ : Rng := ⟨2026⟩
def blk₀ : Block (Vec 4) (Vec 3) (Vec 5) Float := (g₀.block 4 3 5).1
def xs₀ : Vec 6 (Vec 4 Float) := ((g₀.block 4 3 5).2.dense [6, 4]).1

def onTorch : Vec 6 (Vec 4 Float) :=
  toDense (T := Torch) ((BlockT.ofBlock (T := Torch) blk₀).run (Float.sqrt 3)
    (ofDense (T := Torch) (s := [6, 4]) xs₀))

/-- The applicative block of the paper, on nested vectors: what the theorems are about. -/
def reference : Vec 6 (Vec 4 Float) := blk₀.run (softmax (Float.sqrt 3)) relu xs₀

/-! ## Checkpoint: The torch block is the proved block, to rounding
What to look at: the first token's output on torch and on the reference, then
the largest difference over all 24 entries. `BlockT.run_dense` proves the tensor
block on nested vectors *is* `Block.run`; torch sums in its own order, so it
agrees to rounding only. -/

#eval ((onTorch.get ⟨0, by decide⟩).toList.map sig, (reference.get ⟨0, by decide⟩).toList.map sig)
#eval order (maxDiff [6, 4] onTorch reference)
#guard maxDiff [6, 4] onTorch reference < 1e-12

/-!
## 2. A block on a tree

A tree of tokens reaches torch through a *lowering*: a map between containers
that commutes with `map` and `pair`. `Lowering.block_run` proves that a lowering
which also preserves the counit carries the whole block across:
-/

#check @Lowering.block_run

/-!
Reading the leaves of a fixed-shape tree left to right is such a lowering
(`Shaped.toVec`), so a block on a tree is the block on one `[n, d]` tensor of
its leaves. `treeBlock` does exactly that on torch. The tree here is lopsided,
with seven leaves:
-/

def leaf (i : Nat) : Tree (Vec 4 Float) := .leaf (xs₀.get ⟨i % 6, Nat.mod_lt _ (by decide)⟩)

def tree₀ : Tree (Vec 4 Float) :=
  .node (.node (leaf 0) (.node (leaf 1) (leaf 2))) (.node (leaf 3) (.node (leaf 4) (.node (leaf 5) (leaf 6))))

/-- The tree block run natively on the tree, pairing by common refinement. -/
def onTree : List (Vec 4 Float) := (blk₀.run (softmax (Float.sqrt 3)) relu tree₀).leaves

def treeOnTorch : List (Vec 4 Float) := treeBlock blk₀ (Float.sqrt 3) tree₀

def treeDiff : Float := (onTree.zip treeOnTorch).foldl (fun m p => max m (maxDiff [4] p.1 p.2)) 0

/-! ## Checkpoint: A block on a tree runs on torch as a block on its leaves
What to look at: seven leaves in, seven rows out, and the tree computed natively
agrees with torch on the lowered leaves. Over ℝ they are equal
(`Tree.block_run_leaves`); here they differ by rounding, because the tree sums
pairwise and torch in its own order. -/

#eval (onTree.length, treeOnTorch.length, order treeDiff)
#guard onTree.length == 7 && treeOnTorch.length == 7
#guard treeDiff < 1e-12

/-!
Distributions do not lower this way: their `pair` is the independent product,
so two distributions on `n` points pair to one on `n²`, and there is no fixed
tensor shape to lower to.

## 3. The continuous block

The continuous block keeps each of the `d` channels as `n` Chebyshev
coefficients. Its integrals, evaluations at the nodes and interpolation back are
three constant `n × n` matrices (`W`, `E`, `I`), so on torch it is a tensor
program on `[n, d]` coefficient tensors:
-/

#check @CSeq.blockT

/-- Sixteen coefficients, four channels: torch against `CSeq.block`, the
executable code the paper's Chebyshev theorems are about. -/
def chebDiff : Float :=
  let (blk, g) := (Rng.mk 5).block 4 3 5
  let (xs, _) := g.dense [16, 4]
  let u : CSeq 16 4 := CSeq.ofDense xs
  maxDiff [16, 4] (CSeq.toDense (chebBlock blk (Float.sqrt 3) u)) (CSeq.toDense (CSeq.block blk (Float.sqrt 3) u))

/-! ## Checkpoint: The continuous block runs on torch
What to look at: the largest coefficient difference between the torch program
and `CSeq.block`. They group their sums differently (`A (W v)` against
`(A W) v`), so they agree to rounding. -/

#eval order chebDiff
#guard chebDiff < 1e-12

/-!
## 4. Training with torch's autograd

`ProofFormer.Train` trains a student block to imitate a random teacher on
sixteen sequences of six tokens, with AdamW, using ProofFormer's own gradient
tape on the flat CPU backend. `trainTorch` is the same run on libtorch: the same
teacher, data and initial student, gradients from torch's autograd, and the
AdamW step written in torch operations in the same order as the tape's
(`AdamT.step`). Here are both loss curves, every 50 steps of 400:
-/

def tapeCurve : List (Nat × Float) := ProofFormer.Train.train 400 50 0.01

/-- `trainTorch` is an `IO` action (it calls libtorch); `run` performs it where
the value is needed, as the backend's operations do. -/
def torchCurve : List (Nat × Float) := run (trainTorch 400 50 0.01)

#eval tapeCurve.map fun (s, l) => (s, sig l)
#eval torchCurve.map fun (s, l) => (s, sig l)

/-- The largest relative difference between the two curves. -/
def curveDiff : Float :=
  (tapeCurve.zip torchCurve).foldl (fun m ((_, a), (_, b)) => max m (Float.abs (a - b) / Float.abs a)) 0

/-!
One thing this run caught. The backend's operations are pure functions, and Lean
computes a closed pure value once and shares it. That is right for weights that
are only read, but a libtorch leaf accumulates gradients *in place*: the first
version of `trainTorch` built its leaves as a pure value, so a second run started
from the first run's accumulated gradients and its curve came out 10% off. The
leaves are now made in `IO` (`BlockT.leavesOfFlat`), fresh on every run, and the
checkpoint below compares two separate runs (one per `#eval`).
-/

/-! ## Checkpoint: Torch reproduces the tape's training run
What to look at: the two curves above should be the same to every printed
digit, falling from 2.2 to about 0.02, and the largest relative difference
between them should be at rounding level. Four hundred AdamW steps amplify
rounding differences in the gradients, so the bar is `1e-9`, not `1e-15`. -/

#eval order curveDiff
#guard curveDiff < 1e-9
#guard torchCurve.length == 9 && torchCurve.getLast!.2 < torchCurve.head!.2 / 10

/-!
## What this shows

Every container ProofFormer runs on that has a tensor form now runs on libtorch:
vectors directly, trees through their leaves, functions through their Chebyshev
coefficients. Each lowering is a theorem in the ProofFormer package; each
torch run is checked here against the code those theorems are about. Training
goes through torch's autograd and matches the hand-written tape step for step.
What is not lowered: distributions, whose pairing grows the support.
-/

end ProofFormerTorchPages.EndToEnd
