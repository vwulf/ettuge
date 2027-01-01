# jaxproof: XLA from Lean

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [jaxproof: a Transformer Block Traced to StableHLO and Run on XLA from Lean, with No Python](jaxproof-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/jaxproof-paper)). The code is in [`jaxproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/jaxproof).

jaxproof is the JAX counterpart of [torchproof](torchproof-step-by-step). A tensor backend whose operations build StableHLO programs instead of computing traces the [ProofFormer](proofformer) block, as JAX traces a Python function. A printer writes the program as MLIR text, and a small C shim runs it on XLA through the PJRT C API, with no Python.

Gradients are programs too, and a whole AdamW step over a batch is one compiled program.

## What is proved {#proved}

- The traced program means exactly the proved block, for every width and any scalar type. The theorem is in core Lean.

## What is tested {#tested}

- Over 500 seeds XLA agrees with the proved block to 6.5e-16, and a printer with one wrong operation fails every seed.
- The same shim runs the block on an Apple GPU and on an NVIDIA A100 through each vendor's plugin, within 3.2e-7 in Float32 on both. TPUs are not tried yet.

## Related pages {#related}

- [One Block, Three Ways](transformer-torch-jax-triton): torch, JAX and Triton side by side.
- [ProofFormer](proofformer): the block that is traced.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
