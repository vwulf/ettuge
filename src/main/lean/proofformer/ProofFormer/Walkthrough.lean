import ProofFormer.Tensor
import ProofFormer.TensorSuite
import ProofFormer.Lower
import ProofFormer.ChebT
import ProofFormer.Autodiff

/-!
# ProofFormer on tensors, step by step

This page is the literate companion to the tensor half of ProofFormer: how the
applicative transformer block of the paper
*ProofFormer: Funcformer in Lean*
(<https://vwulf.github.io/ettuge/FP/proofformer-paper.pdf>) becomes a tensor
program, how that program is tied to the proved block, and how it is trained.
The libtorch side is in the companion paper *torchproof*
(<https://vwulf.github.io/ettuge/FP/torchproof-paper.pdf>).

Every output under a command is Lean's own, computed when the page was built.
The page is generated from a file that CI compiles, so it cannot drift from
the code. Each section ends at a **checkpoint**: a `#guard` that fails the
build if the value above it changes. A reader can stop at any checkpoint, open
the file at that point and rerun it.

The modules themselves are in the sidebar under **ProofFormer**: `Tensor` (the
backend class and two CPU backends), `TensorSuite` (the checks every backend
must pass), `Lower` (trees on tensors), `ChebT` (the continuous block on
tensors) and `Autodiff` (the tape).
-/

namespace ProofFormer.Walkthrough

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite

/-!
## 1. A backend is seven operations

A tensor library has to provide seven operations to run a block, over tensors
whose shape is in their type: `T : List Nat → Type`. Here is the class:
-/

#print Backend

/-!
The block is written once, against those seven operations. Self-attention with
a residual connection, then the MLP with a residual connection:
-/

#print BlockT.run

/-!
Two backends run it on the CPU. `Dense` is a nested vector: it *is* the
applicative code, so it is the reference. `Flat` stores a tensor as one
row-major `FloatArray`, as torch does.

Run one block on random weights and six tokens of width four, on both:
-/

def g₀ : Rng := ⟨2026⟩
def blk₀ : Block (Vec 4) (Vec 3) (Vec 5) Float := (g₀.block 4 3 5).1
def xs₀ : Vec 6 (Vec 4 Float) := ((g₀.block 4 3 5).2.dense [6, 4]).1

def onDense : Vec 6 (Vec 4 Float) :=
  toDense (T := Dense Float) ((BlockT.ofBlock (T := Dense Float) blk₀).run (Float.sqrt 3)
    (ofDense (T := Dense Float) (s := [6, 4]) xs₀))

def onFlat : Vec 6 (Vec 4 Float) :=
  toDense (T := Flat) ((BlockT.ofBlock (T := Flat) blk₀).run (Float.sqrt 3)
    (ofDense (T := Flat) (s := [6, 4]) xs₀))

/-! The first token's output, on each backend: -/

#eval ((onDense.get ⟨0, by decide⟩).toList, (onFlat.get ⟨0, by decide⟩).toList)

/-! **Checkpoint 1.** `Flat` adds in the same order as `Dense`, so the two agree
exactly, not just to rounding: -/

#guard maxDiff [6, 4] onDense onFlat == 0

/-!
## 2. The tensor block is the proved block

The theorems of the paper are about `Block.run`, the applicative block. The
tensor block on `Dense` is that definition, for every scalar type. This is a
theorem in core Lean, not a test:
-/

#check @BlockT.run_dense

/-!
Because it is an equation between programs, it can be checked on `Float` too:
-/

def ref₀ : Vec 6 (Vec 4 Float) := blk₀.run (softmax (Float.sqrt 3)) relu xs₀

/-! **Checkpoint 2.** -/

#guard maxDiff [6, 4] onDense ref₀ == 0

/-!
Over ℝ the paper proves that `Block.run` commutes with any reordering of the
tokens (`Block.run_perm`), and `BlockT.run_dense_perm` transfers that to the
tensor block on `Dense`. Those two need Mathlib, so they live in
`ProofFormer.Proofs`. On `Float`, reversing the tokens reverses the output:
-/

def rev₀ : Vec 6 (Vec 4 Float) :=
  toDense (T := Flat) ((BlockT.ofBlock (T := Flat) blk₀).run (Float.sqrt 3)
    (ofDense (T := Flat) (s := [6, 4]) (revRows xs₀)))

#eval maxDiff [6, 4] rev₀ (revRows onFlat)

/-!
## 3. The suite every backend must pass

`TensorSuite.check` runs four checks for one seed: the round trip through the
backend, that softmax rows sum to one, agreement with `Block.run`, and
permutation equivariance. Here it is on the flat backend, for one seed and as
the worst case over twenty:
-/

#eval check Flat 7
#eval checkMany Flat 20

/-! **Checkpoint 3.** The libtorch backend in `proofformer-torch` runs this same
suite over 200 seeds in CI. -/

#guard (checkMany Flat 20).ok 1e-12

/-!
## 4. Trees on tensors

A tensor library knows only dense arrays. A block on a tree of tokens reaches it
through a *lowering*: a map between containers that commutes with `map` and
`pair`.
-/

#print Lowering

/-!
If a lowering also carries one counit to the other, it carries the whole block
across. No other property of the containers is needed, because the block only
touches its sequence container through `map`, `pair` and the counit:
-/

#check @Lowering.block_run

/-!
Trees of one fixed shape form an applicative (`Shaped s`), and reading the
leaves left to right is a lowering into vectors. So a block on any tree is the
block on its vector of leaves. Here are seven tokens on a lopsided tree:
-/

def leaf (i : Nat) : Tree (Vec 4 Float) :=
  .leaf (xs₀.get ⟨i % 6, Nat.mod_lt _ (by decide)⟩)

def tree₀ : Tree (Vec 4 Float) :=
  .node (.node (leaf 0) (.node (leaf 1) (leaf 2))) (.node (leaf 3) (.node (leaf 4) (.node (leaf 5) (leaf 6))))

def onTree : List (Vec 4 Float) := (blk₀.run (softmax (Float.sqrt 3)) relu tree₀).leaves
def onLeaves : List (Vec 4 Float) :=
  (blk₀.run (softmax (Float.sqrt 3)) relu (Shaped.leavesVec tree₀.shaped)).toList

#eval (onTree.zip onLeaves).foldl (fun m p => max m (maxDiff [4] p.1 p.2)) 0

/-! **Checkpoint 4.** In general the two can differ by rounding, since the tree
sums its leaves pairwise and the vector from left to right; over ℝ they are
equal (`Tree.block_run_leaves`, in `ProofFormer.Proofs.Lower`). -/

#guard (onTree.zip onLeaves).foldl (fun m p => max m (maxDiff [4] p.1 p.2)) 0 < 1e-12

/-!
Distributions do not lower this way: their `pair` is the independent product,
so two distributions on `n` points pair to one on `n²`.

## 5. The continuous block on tensors

The continuous block keeps each function on `[-1, 1]` as `n` Chebyshev
coefficients. Its integrals, evaluations and interpolations are fixed matrices,
so on a backend it is a tensor program with three extra constant inputs:
-/

#check @CSeq.blockT

/-- Eight coefficients, four channels, against `CSeq.block`. -/
def cheb₀ : Float :=
  let (blk, g) := (Rng.mk 5).block 4 3 5
  let (xs, _) := g.dense [8, 4]
  CSeq.checkBlockT Flat blk (Float.sqrt 3) (CSeq.ofDense (n := 8) xs)

#eval cheb₀

/-! **Checkpoint 5.** -/

#guard cheb₀ < 1e-12

/-!
## 6. Gradients from a tape

Training needs gradients. `ProofFormer.AD` records each backend operation on a
tape with its vector–Jacobian product, then runs the tape backwards once.
`lossAndGrad` gives the output, the mean squared error against a target, and a
gradient for each of the seven parameters:
-/

def blkF : BlockT Flat 4 3 5 := BlockT.ofBlock blk₀
def xF : Flat [6, 4] := ofDense (T := Flat) (s := [6, 4]) xs₀
def target₀ : FloatArray := ⟨(Dense.toList [6, 4] (revRows xs₀)).toArray⟩

def loss₀ (b : BlockT Flat 4 3 5) : Float := (AD.lossAndGrad b (Float.sqrt 3) xF target₀).2.1

#eval loss₀ blkF

/-!
Check one coordinate of the gradient, the first entry of the query weights,
against a central difference:
-/

def tapeGrad : Float := (AD.lossAndGrad blkF (Float.sqrt 3) xF target₀).2.2.wq.data.get! 0

def fdGrad : Float :=
  let eps := 1e-6
  let bump (e : Float) : BlockT Flat 4 3 5 :=
    { blkF with wq := ⟨blkF.wq.data.set! 0 (blkF.wq.data.get! 0 + e)⟩ }
  (loss₀ (bump eps) - loss₀ (bump (-eps))) / (2 * eps)

#eval (tapeGrad, fdGrad)

/-! **Checkpoint 6.** `lake exe proofformer-train` checks every fourth
coordinate of every parameter this way, then trains a block with AdamW; the
libtorch backend checks torch's autograd against this tape. -/

#guard Float.abs (tapeGrad - fdGrad) ≤ 1e-6 * max 1 (Float.abs fdGrad)

end ProofFormer.Walkthrough
