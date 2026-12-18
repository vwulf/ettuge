# Use Case: ProofFormer on libtorch

*Dec 18, 2026 · Vishwas*

> The code is in [`src/main/lean/proofformer-torch`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer-torch). The pages behind this write-up are literate Lean, and libtorch computed every number on them while Lean built them: [ProofFormer on libtorch](https://vwulf.github.io/ettuge/FP/proofformer-torch-literate/). The binding itself is described in [torchproof, Step by Step](torchproof-step-by-step).

## Summary {#summary}

torchproof is a Lean binding to libtorch. Before building more on it, it needed a real job. The first one was to run ProofFormer on it, all the way through. ProofFormer is a transformer block written once and run on vectors, trees and functions, with its lowering to tensors proved exact.

There were three problems, and each is solved the same way: compute with libtorch, and check the result against Lean code that has theorems about it.

1. **Lowering.** Does every container ProofFormer can lower to tensors actually run on libtorch, and give the proved block's answer? Yes for vectors, trees and Chebyshev functions, to rounding (below 10⁻¹⁵). Distributions can't be lowered, and the reason is structural.
2. **Training.** Can torch's autograd replace ProofFormer's hand-written gradient tape? Yes. The 400-step AdamW run reproduces the tape's loss curve to every printed digit, falling from 2.22 to 0.0205.
3. **Two open exercises from the ProofFormer paper.** Exercise 8 asks for a *faithful* softmax for the continuous block. Exercise 9 asks how large the rounding error is in the block's Chebyshev inner product. Both are now answered with measurements on libtorch.

## 1. Lowering the block onto torch {#s1}

**The problem.** ProofFormer's block uses seven tensor operations: linear maps, scores, softmax, mixing and so on. They're written against a `Backend` class, and `BlockT.run_dense` proves that the block run over nested Lean vectors *is* the original `Block.run`. A tree or a Chebyshev function reaches tensors through a *lowering*, a map that `Lowering.block_run` proves carries the whole block across. None of that had ever run on a real tensor library.

**How torchproof solves it.** `Torch s` is a Float64 libtorch tensor of shape `s`. `Backend Torch Float` runs each of the seven operations as a single libtorch call. The same Lean block code then runs on three kinds of input:

- **Vectors.** These run directly.
- **Trees.** A tree's leaves, read left to right, form one `[n, d]` tensor (`Shaped.toVec`), so a block on a tree is a block on that tensor.
- **Chebyshev functions.** A function keeps each channel as `n` coefficients. Its integrals, node evaluations and interpolation are three constant `n × n` matrices, so the continuous block becomes a short tensor program.

**Result.** All three agree with the proved Lean code to rounding level. Torch and the reference sum in different orders, so they are not equal bit for bit, and the check is a bound below 10⁻¹⁵.

Distributions are the exception. Pairing two distributions on `n` points gives one on `n²`, so there is no fixed tensor shape to lower them to.

## 2. Training with torch's autograd {#s2}

**The problem.** ProofFormer trains a student block to imitate a random teacher with AdamW, using its own gradient tape on a flat CPU backend. For torch to be usable, its autograd has to give the same training run.

**How torchproof solves it.** `trainTorch` repeats that run on libtorch, with the same teacher, data and initial student. The gradients come from torch's `backward`, and the AdamW update is written in torch operations in the same order the tape uses.

**Result.** The two curves agree to every printed digit, and their largest relative difference is at rounding level.

The run also caught a real bug. Lean computes a pure value once and shares it, but a libtorch leaf accumulates gradients *in place*. The first version built its leaves as a pure value, so a second run started from the first run's leftover gradients and came out 10% off. Leaves are now created fresh inside `IO`. The same rule now applies throughout the coursework package: a tensor that requires gradients is never a shared pure value.

## 3. Exercise 8: a faithful softmax {#s3}

**The problem.** Attention on functions should normalise each row of the score kernel by its *integral*: `A(x, y) = exp(S(x, y)/s) / ∫ exp(S(x, y′)/s) dy′`. Laakkonen's post, and ProofFormer's `CSeq.attention`, apply softmax to the *Chebyshev coefficients* of each row instead. The post calls this "slightly less faithful". The exercise asks how much less.

**How torchproof solves it.** The faithful version samples the score kernel on the Chebyshev node grid with one matrix product, `E S Eᵀ`. It takes a softmax along `y` weighted by Fejér's quadrature weights, then interpolates back, `I A Iᵀ`. Every step is a torch operation, and a 400-node evaluation serves as the specification.

**Result.** The coefficient-wise softmax doesn't integrate to 1: its rows integrate to about 2.16 instead of 1. Its output is about 0.41 away from the specification at *every* size. It is a different operator, not a coarse approximation of the right one. The faithful version converges quickly, from 10⁻³ at 4 coefficients to 3·10⁻¹⁵ at 32.

## 4. Exercise 9: rounding error in the inner product {#s4}

**The problem.** The continuous block's inner product is `⟨a, b⟩_W = aᵀ W b`, with `W` the exact Gram matrix of the Chebyshev basis. The exercise asks how large its Float64 error is.

**How torchproof solves it.** The exact value is computed over rationals: every Float converts to a rational exactly, from its bits. That exact value is compared with two Float64 computations, a plain Lean loop and torch's `dot(a, mv(W, b))`. Errors are measured in units of `u · Σ|a||W||b|`. The classical worst-case bound is `γ_{2n+2}`, about `(2n+2)·u` in those units.

**Result.**

| n | Lean loop, worst | torch, worst | bound |
|---|---|---|---|
| 4 | 2.7 | 2.4 | 10 |
| 8 | 2.9 | 2.1 | 18 |
| 16 | 5.3 | 3.2 | 34 |
| 32 | 7.3 | 3.9 | 66 |
| 64 | 12 | 3.5 | 130 |

Both stay well inside the bound. torch's blocked summation grows more slowly than the loop's. The unit hides one exception: when `a` and `b` nearly cancel, the *relative* error can be of order 1, because the error is small against `Σ|a||W||b|` but not against the near-zero result.

## What this says about torchproof {#takeaways}

- **Calling it from proofs works.** Pages can call libtorch while Lean elaborates them. This needs torchproof's modules precompiled against the shim, plus a render script that preloads those libraries for Verso. The coursework package reused the setup unchanged.
- **The check pattern holds up.** libtorch computes, and Lean code with theorems about it is the reference. Every claim above is a `#guard` that fails the build if it stops holding.
- **What is not covered.** Speed (this is Float64 on CPU), distributions, and GPUs. Those are the Triton and Metal phases.
