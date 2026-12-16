# proofformer-torch: the ProofFormer block on libtorch

Roadmap phase **T5**. This package is a `Backend` instance for
[ProofFormer](../proofformer)'s tensor block over [torchproof](../torchproof)
tensors, and the checks that tie it to the proved code.

- `ProofFormerTorch/Backend.lean`: `Torch s` is a Float64 CPU libtorch tensor of
  shape `s`. Each backend operation is one libtorch call: `F.linear`,
  `q @ kᵀ`, `a @ v`, `softmax(x / scale)` and broadcast adds. The operations are
  pure functions of their inputs, as in tch-rs, so `run` performs the IO call
  where the value is needed. A libtorch error can't come back from a pure
  function, so `run` prints it and exits. The typed shapes rule out the usual
  cause, a shape mismatch.
- `Main.lean`: `proofformer-torch-check`:
  1. The backend suite from `ProofFormer.TensorSuite` over 200 seeds. It checks
     the round trip, that softmax rows sum to one, agreement with `Block.run`
     (the code the theorems are about) and permutation equivariance.
  2. Torch's autograd against ProofFormer's tape. For each of 50 seeds it
     compares the loss, the output and all seven parameter gradients of one
     block under mean squared error.
  3. A timing against the flat CPU backend.

Results on the cloud container's CPU:

| Check | Max difference |
| --- | --- |
| agreement with `Block.run` | 4.4e-16 |
| permutation equivariance | 4.4e-16 |
| gradients vs the tape (relative) | 7.7e-16 |
| one block of 64 tokens, d = 32 | Flat 22 ms, Torch 4 ms (5 runs) |

## No Mathlib

ProofFormer's tensor modules are core Lean, but its package requires Mathlib
for the proofs. This package therefore doesn't require `proofformer`. Its
lakefile compiles the modules it imports straight from `../proofformer`
(`ProofFormerCore`), so Mathlib is never fetched or built.

## Build

```bash
(cd ../torchproof && ./scripts/build-shim.sh)   # libtorch and the shim, once
lake build
.lake/build/bin/proofformer-torch-check
```

## Next

T6 runs the same backend on Apple's GPU (MPS). That needs a device parameter on
`Torch`, and Float32, because MPS has no Float64. The checks would then use a
Float32 tolerance.
