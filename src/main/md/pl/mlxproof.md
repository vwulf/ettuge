# mlxproof: Apple's MLX from Lean

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). It has no paper of its own yet: the write-ups are sections of the [torchproof](torchproof-paper.pdf) and [lmproof](lmproof-paper.pdf) papers (PDFs, draft). The code is in [`mlxproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/mlxproof).

mlxproof does for Macs what [torchproof](torchproof-step-by-step) does for libtorch: it calls [MLX](https://github.com/ml-explore/mlx), Apple's array library, through its official C API. An array's type says its device, number type and shape, so arrays that don't fit don't compile, and the C side compares every result with its type.

Two packages use it. [`proofformer-mlx`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer-mlx) runs the [ProofFormer](proofformer) block. [`lmproof-mlx`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-mlx) runs language models: Mixtral and OLMoE with 4-bit weights, and Llama models such as SmolLM2.

## What is proved {#proved}

Nothing about MLX itself. Its kernels are Apple's, and they are tested. What the types rule out is a wrong shape, number type or device.

## What is tested {#tested}

- Every operation is compared with its definition, on the CPU and on a Mac's GPU.
- The ProofFormer block on a Mac's GPU agrees with the proved block to 2.4e-7 in Float32, and MLX's gradients with the Lean tape to 4.7e-7.
- OLMoE writes 71 tokens a second on an M1 MacBook Air, against 62 from MLX's own Python package.

## Related pages {#related}

- [torchproof](torchproof-step-by-step) and [jaxproof](jaxproof): the other two bindings.
- [lmproof](lmproof): the models it runs.
- [A History of Experiments](lean-stack-experiments): the runs made on it.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
