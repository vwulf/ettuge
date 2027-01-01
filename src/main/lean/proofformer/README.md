# ProofFormer

ProofFormer is the Lean code for Laakkonen's Funcformer construction, renamed to keep it apart from his own `funcformer` repository and other projects of that name.

- Paper: [ProofFormer: Funcformer in Lean](https://vwulf.github.io/ettuge/FP/proofformer-paper.pdf) (source in `src/main/tex/proofformer-paper`).
- Literate tour of the tensor path: [ProofFormer on tensors, compiled](https://vwulf.github.io/ettuge/FP/proofformer-literate/), rendered by Verso from `ProofFormer/Walkthrough.lean` (`lake query :literateHtml`). Each section ends at a `#guard` checkpoint, so the build fails if a shown value changes.
- On libtorch: [`../proofformer-torch`](../proofformer-torch) and the [torchproof paper](https://vwulf.github.io/ettuge/FP/torchproof-paper.pdf).
- On Apple's MLX, on a Mac's GPU: [`../proofformer-mlx`](../proofformer-mlx).

A Lean 4 port of Tuomas Laakkonen's [*Generalized Transformers from Applicative
Functors*](https://cybercat.institute/2025/02/12/transformers-applicative-functors/)
(GLAIVe / Cybercat Institute, 2025), with proofs.

The post's observation is that attention and the MLP only need two pieces of
structure on `Vector n`: `pair : f α → f β → f (α × β)` (an applicative) and
`counit : f α → α` (which generalises summation). Write the transformer against
those, and the same code runs on other containers:

| Container | `pair` | `counit` | File |
| --- | --- | --- | --- |
| `Vec n` (tokens in a row) | zip by index | sum | `Instances.lean` |
| `Tree` (tokens at the leaves) | common refinement | sum of the leaves | `Instances.lean` |
| `Dist p` (a finite distribution) | independent product | expectation | `Instances.lean` |
| `CVec` (a function of position on `[-1, 1]`) | pointwise | integral | `Proofs/Cheb.lean` (spec), `Cheb.lean` (Chebyshev series) |

```lean
def attention (soft : g α → g α) (queries : f (k α)) (keys : g (k α)) (values : g (d α)) : f (d α) :=
  mulMM ((fun row => soft row) <$> mulMMT queries keys) values
```

## Layout

- `ProofFormer/Basic.lean`: `pair`, `Counit`, `dot`, `mulMV`, `mulMMT`, `mulMM`,
  `softmax`, `attention`, the MLP and a single-head block (`Block.run`). Core Lean.
- `ProofFormer/Instances.lean`: the `Vec`, `Tree` and `Dist` instances. Core Lean.
- `ProofFormer/Cheb.lean`: the continuous version as the post runs it. A function
  on `[-1, 1]` is kept as `n` Chebyshev coefficients, `∫ f g` becomes `aᵀ W b`
  with a closed-form `W`, and ReLU and the MLP go through the Chebyshev nodes.
  The softmax is taken on coefficients, as in the post. Core Lean.
- `ProofFormer/Tensor.lean`: the tensor backend interface (roadmap phase T1). A
  `Backend` class over shape-indexed tensors with the seven operations a block
  needs (`linear` is torch's `F.linear`), `BlockT.run` written once over it, and
  two CPU backends: `Dense` (nested `Vec`, i.e. the proved code) and `Flat`
  (a row-major `FloatArray`, as torch stores a tensor). Core Lean.
- The libtorch backend lives in its own package,
  [`../proofformer-torch`](../proofformer-torch) (roadmap phase T5). It is
  checked against `Block.run` and the tape there, without Mathlib.
- `ProofFormer/TensorSuite.lean`: the checks every backend must pass (round trip,
  softmax rows sum to one, agreement with `Block.run`, permutation equivariance),
  over 200 seeds; `lake exe proofformer-tensor-suite`. Core Lean.
- `ProofFormer/Lower.lean`: lowering containers to tensors (roadmap phase T2).
  A `Lowering f g` commutes with `map` and `pair`; `Lowering.block_run` says that
  if it also carries the counit across, it carries `Block.run` across. Trees of a
  fixed shape (`Shaped s`) lower to `Tree` and to the vector of their leaves.
  Core Lean.
- `ProofFormer/ChebT.lean`: the continuous block as a tensor program over any
  backend, with three constant `n × n` matrices (the weights `∫ T_j T_k`,
  evaluation at the nodes, interpolation). Core Lean.
- `ProofFormer/Buffer.lean`: the loops that the flat backend and the tape run,
  written once for any array type. Training uses `FloatArray`; the proofs use
  `Array ℝ`. Core Lean.
- `ProofFormer/Tape.lean`: the tape and its backward pass, for any type of value,
  with the proof that it does the chain rule over any graph. Core Lean.
- `ProofFormer/Autodiff.lean`: reverse-mode autodiff (roadmap phase T3). The
  backend's ops on the tape, each with its vector–Jacobian product, a
  mean-squared-error loss, and the block on the tape. Core Lean.
- `ProofFormer/Lens.lean`: a layer with its backward map as a lens, how lenses
  compose, and that the tape's backward pass on a stack of layers is the composite
  lens. Core Lean.
- `ProofFormer/Train.lean` and `TrainMain.lean`: `lake exe proofformer-train` checks the tape's forward
  value against `BlockT.run` (bit for bit), its gradients against central finite
  differences, and trains a student block to imitate a random teacher with AdamW
  (seeded, so the loss curve is reproducible). Core Lean.
- `ProofFormer/Demo.lean`: `#guard` checks, and `lake exe proofformer-demo`, which
  runs one block with the same weights over a vector, a tree and a function.
- `ProofFormer/Proofs/*.lean`: the theorems (Mathlib).

`lakefile.toml` lists these modules in two libraries. `ProofFormerCore` holds the
core-Lean modules that others import, compiled to native code, so checking a page or a
checkpoint file runs its `#eval`s natively. `ProofFormer` holds the rest: the Mathlib
proofs, pages, checkpoints and mains. A new module goes in one of the two lists.

## What is proved

- **Laws.** `Vec n`, `Tree` and `Dist p` (weights in any monoid) are lawful
  applicatives. For trees, the key step is `zip_assoc`: refining three trees does
  not depend on the bracketing.
- **Agreement with linear algebra.** On `Vec`, the generic `dot` is Mathlib's
  `dotProduct` and `mulMV` is `Matrix.mulVec`.
- **Symmetry.** Attention ignores the order of the keys and values
  (`attention_perm_keys`). Self-attention, and a whole block, are
  permutation-equivariant (`attention_perm`, `Block.run_perm`,
  `softmax_attention_perm` over `ℝ`).
- **The continuous dot product is exact.** `chebT` is Mathlib's Chebyshev `T`;
  `∫_{-1}^{1} T_k` and `∫_{-1}^{1} T_j T_k` match the closed forms the code uses
  (`integral_T`, `integral_T_mul_T`); so for any two Chebyshev series the
  executable `CFun.dot` equals the integral that is the counit of `CVec`
  (`CFun.integral_eval_mul_eval`, `CFun.dot_toCVec`).

- **The tensor block is the proved block.** `BlockT.run_dense` (core Lean, any
  scalar type): on the `Dense` backend the tensor block equals `Block.run`, so
  `BlockT.run_dense_perm` gets permutation equivariance for free. `Flat` is not
  proved; it adds in the same order as `Dense`, and the suite finds the two equal
  bit for bit on `Float`.

- **Trees run on tensors.** `Lowering.block_run` (core Lean) needs only that a
  map between containers commutes with `map`, `pair` and the counit.
  `Tree.block_run_leaves` (Mathlib, any commutative semiring): the leaves of a
  block run on a tree are the block run on the vector of leaves, so, with
  `BlockT.run_dense`, a tree block is a tensor block. Distributions do not lower
  this way, since their `pair` is the independent product.

- **The gradients are the derivatives.** `lossAndGrad_hasFDerivAt`: over `ℝ`, the
  gradient that `lossAndGrad` returns is the derivative of the loss (Mathlib's
  `HasFDerivAt`) with respect to all seven weight tensors, unless an entry that the
  ReLU reads is exactly zero. `lossAndGrad` is the function that training runs, at
  `Array ℝ` in place of `FloatArray`. It rests on one lemma per operation
  (`Proofs/Vjp.lean`) and on `backwardOf_sound` (core Lean), which covers any graph,
  so values that are read twice too.
- **The tape's forward pass is the block.** `lossAndGrad_forward` (core Lean, any
  kind of number): on `Float`, bit for bit.

## What is not proved

- Anything about `Float` rounding: the theorems are over `ℝ`, about the same
  generic code.
- How well a truncated series approximates a non-polynomial function, so the
  ReLU and softmax steps of the continuous block are tested, not proved.
- The tensor form of the continuous block, `CSeq.blockT`. It agrees with
  `CSeq.block` to 5.6e-16 on 100 random inputs; the two only group sums
  differently.
- How far rounding moves the gradients. On `Float` they are checked against finite
  differences (relative error under 1e-6).

## Build

```bash
lake exe cache get        # Mathlib's prebuilt files
lake build                # checks every proof and #guard
lake exe proofformer-demo
lake exe proofformer-tensor-suite
lake exe proofformer-train
```
