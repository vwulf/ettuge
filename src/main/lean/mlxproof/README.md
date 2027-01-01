# mlxproof: MLX from Lean, with shapes in the types

[MLX](https://github.com/ml-explore/mlx) is Apple's array library for its own GPUs. mlxproof calls it from Lean
through its official C API, [mlx-c](https://github.com/ml-explore/mlx-c), as [torchproof](../torchproof) calls libtorch.
An array's type says its device, its dtype and its shape, so arrays that do not fit do not compile, with sizes that are
known only when the program runs as well as with numbers. No Python runs, and the package is core Lean only.

```lean
def layer {D t} {n d h : Nat} (w : Arr D t [h, d]) (b : Arr D t [h]) (x : Arr D t [n, d]) : Arr D t [n, h] :=
  (x.matmul w.transpose + b.broadcast _).relu        -- `x.matmul w` would not compile
```

Two packages use it: ProofFormer's block in [`proofformer-mlx`](../proofformer-mlx), and language models of 4 bits in
[`lmproof-mlx`](../lmproof-mlx).

```sh
scripts/build-shim.sh                    # once: fetches MLX and mlx-c, builds the shim (needs a C compiler)
lake build && .lake/build/bin/mlxproof-check
```

It runs on Macs with Apple silicon and macOS 15 or later, on the CPU and the GPU, and on Linux on the CPU. MLX is Apple's own
wheel from PyPI (0.32.4) and mlx-c its v0.8.0, both pinned by SHA-256. A wheel is a zip, from which only
the library and its headers are taken.

## How it fits together

| What | Where |
|---|---|
| The shim over mlx-c | [`ffi/mlxproof.c`](ffi/mlxproof.c), `MlxProof.Raw` |
| Typed arrays, products with 4-bit weights (`QMat`), gradients (`valueAndGrad`) | `MlxProof.Arr` |

* **Operations are pure functions.** MLX only notes what is to be computed, and computes it when a number is read (`floats`,
  `nats`) or when told to (`eval`, `evalLater`). Reading is `IO`.
* **Errors come when a number is read.** Where MLX refuses an operation, its result carries the message, and so does
  everything computed from it.
* **A wrong type cannot become a wrong number.** The types are written by hand, so the shim compares
  the dtype and shape of every result with its type. A difference is an error like the others.
* **Gradients are MLX's own.** `valueAndGrad` takes a Lean function of any number of arrays and gives its value and
  its derivative by each, with the shape of each. MLX starts them on its default device, which on a Mac is the GPU, so the
  shim sets that to the arrays' own device while it asks for a gradient. The setting is MLX's for the whole program: do not ask for gradients
  on both devices at the same time.

## What is checked

Nothing here is proved: MLX's kernels are Apple's, and they are tested. `mlxproof-check` compares every operation on
random arrays with its definition, written out in float64.

| | Operations | Furthest from the definition |
|---|---|---|
| CPU, float64 | 37 | 1.8e-15, but 1.3e-7 for `exp` and what uses it |
| CPU, float32 | 43 | 8.6e-6 (a product with 4-bit weights) |
| Mac's GPU, float32 | 43 | 2.3e-6 (the same) |

The numbers are relative to the largest entry. The check also reads eight kinds of errors, and compares
gradients with derivatives worked out by hand.

**MLX's float64 `exp` is right to about 7 digits only** (up to 2.5e-7 off on the CPU, seen in MLX from Python too), and so are
`sigmoid`, `softmax` and `logsumexp`. So float64 on MLX is not a reference for anything with a softmax.

What the types leave open is what is *in* an array of indices. MLX does not check that an index is in range, and `take` and
`gather` say so.
