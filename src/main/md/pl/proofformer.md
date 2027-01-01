# ProofFormer: a Transformer with Proofs

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [ProofFormer: Funcformer in Lean](proofformer-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/proofformer-paper)). The code is in [`proofformer`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer).

ProofFormer is a port to Lean of Laakkonen's *Generalized Transformers from Applicative Functors* (Funcformer), written up for self-study. One transformer block runs on vectors, trees, probability distributions and Chebyshev functions.

The same block also runs as a tensor program on dense backends, with trees and Chebyshev functions lowered onto them, and trains on CPU with a Lean autodiff tape. It is the block that [torchproof](torchproof-step-by-step), [jaxproof](jaxproof), [tileproof](tileproof-use-examples) and [mlxproof](mlxproof) each run, and that their results are compared with.

## What is proved {#proved}

- Vectors, trees and finite distributions are lawful applicatives.
- Attention ignores the order of its keys and values, and the whole block is equivariant under permutation.
- The Chebyshev weight matrix computes the L² inner product on [-1, 1] exactly.
- The block written against a tensor interface is the same block.
- The gradient that the training code computes is the derivative of the loss, over ℝ.

## What is tested {#tested}

- The flat array backend agrees with the proved block bit for bit.
- Floating point is not covered by the proofs, and neither is the approximation of ReLU and softmax by truncated series.

## Related pages {#related}

- [ProofFormer on tensors, compiled](https://vwulf.github.io/ettuge/FP/proofformer-literate/): the tensor half as literate Lean, with a checkpoint at each step.
- [One Block, Three Ways](transformer-torch-jax-triton): the block on torch, JAX and Triton side by side.
- [ProofFormer on libtorch](torchproof-use-proofformer): the block, its training and two of the paper's exercises on torch.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
