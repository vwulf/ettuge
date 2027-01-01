# proofformer-mlx: ProofFormer's block on MLX

[ProofFormer](../proofformer)'s transformer block, run by Apple's MLX through [mlxproof](../mlxproof), on a Mac's GPU or on a
CPU. It is the counterpart of [proofformer-torch](../proofformer-torch), of [jaxproof](../jaxproof) and of [tileproof](../tileproof).

MLX's arrays have their shapes in their types, so they are a `Backend` of ProofFormer as they are (`ProofFormerMlx.Backend`),
and `BlockT.run`, the same function that runs on libtorch and is traced for XLA, builds MLX's graph. ProofFormer proves
what that function computes on exact tensors. That MLX computes the same is tested, by `proofformer-mlx-check`:

| Furthest from the reference (relative) | CPU, float64 | CPU, float32 | Mac's GPU, float32 |
|---|---|---|---|
| The block, against `Block.run` | 1.8e-8 | 2.6e-7 | 2.4e-7 |
| The block at random widths, against ProofFormer's flat backend | 3.8e-8 | 2.9e-7 | 3.7e-7 |
| The loss and all gradients, against ProofFormer's tape | 3.6e-8 | 1.5e-6 | 4.7e-7 |

* `Block.run` is the proved code. The random widths go up to 40 for `d` and `k`, and 48 for `h` and the tokens.
* The gradients are MLX's own, of the mean squared error by all seven parameters. For the tape that they are compared with,
  ProofFormer [proves](../proofformer) that it computes the derivative, over the reals.
* A block with a wrong ReLU is tried as well, and has to be caught.
* float64 is no better than 1e-8 since [MLX's `exp` is not](../mlxproof#what-is-checked).

```sh
../mlxproof/scripts/build-shim.sh        # once
lake build && .lake/build/bin/proofformer-mlx-check
```
