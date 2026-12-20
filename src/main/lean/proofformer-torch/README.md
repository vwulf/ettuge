# proofformer-torch: the ProofFormer block on libtorch

Roadmap phase **T5**. This package is a `Backend` instance for
[ProofFormer](../proofformer)'s tensor block over [torchproof](../torchproof)
tensors, and the checks that tie it to the proved code.

- `ProofFormerTorch/Backend.lean`: `TorchOn p s` is a libtorch tensor of shape
  `s` on a `Placement` `p`, a device and a dtype. `Torch` is Float64 on the CPU;
  `TorchMps` is Float32 on Apple's GPU (MPS has no Float64), and
  `Placement.cpu32` is Float32 on the CPU, to compare MPS with. One instance,
  `Backend (TorchOn p) Float`, serves every placement. Each backend operation is
  one libtorch call: `F.linear`, `q @ kᵀ`, `a @ v`, `softmax(x / scale)` and
  broadcast adds, each keeping its inputs' device and dtype. `ofDense` builds
  Float64 on the CPU, casts there, then moves to the device. The operations are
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
  3. Float32, on the CPU and, where libtorch reports an MPS device, on Apple's
     GPU (roadmap phase **T6**): the same suite and gradients within Float32
     tolerances, and MPS's block output against Float32 on the CPU. Without
     MPS (as on Linux CI) the MPS part prints that it was skipped.
  4. A timing against the flat CPU backend.

Results on the cloud container's CPU:

| Check | Max difference |
| --- | --- |
| agreement with `Block.run` | 4.4e-16 |
| permutation equivariance | 4.4e-16 |
| gradients vs the tape (relative) | 7.7e-16 |
| one block of 64 tokens, d = 32 | Flat 22 ms, Torch 4 ms (5 runs) |

Float32 on an Apple-silicon Mac (macOS 15, torch 2.15.0). Tolerances: 1e-6 for
the suite and the cross-check (about eight Float32 ulps on entries of order one),
1e-5 relative for gradients.

| Check | Float32 CPU | MPS |
| --- | --- | --- |
| round trip (Float64 → Float32 → Float64) | 3.0e-8 | 3.0e-8 |
| softmax rows sum to one | 1.3e-7 | 1.5e-7 |
| agreement with `Block.run` | 2.6e-7 | 2.4e-7 |
| permutation equivariance | 2.4e-7 | 2.4e-7 |
| gradients vs the tape (relative) | 4.1e-7 | 3.5e-7 |
| MPS block output vs Float32 CPU (relative) | | 1.5e-7 |

At this size MPS is slower than the CPU: one block of 64 tokens takes about
10 to 50 ms on MPS against 1 to 6 ms for Float64 on the CPU, since every operation is
a separate kernel launch and the result is copied back.

## Literate pages: ProofFormer on libtorch, end to end

Rendered at [ProofFormer on libtorch](https://vwulf.github.io/ettuge/FP/proofformer-torch-literate/)
by Verso from `ProofFormerTorchPages/`. Every number on them is computed by
libtorch while Lean elaborates the page, and each section ends at a
`## Checkpoint:` with `#guard`s, so `lake build` fails if a claim stops holding.

- `EndToEnd`: every lowering on torch. The vector block against `Block.run`, a
  block on a tree as a block on its leaves (`Shaped.toVec`), the continuous block
  on Chebyshev coefficients (`CSeq.blockT`), and the teacher–student AdamW run of
  `ProofFormer.Train` with torch's autograd, which matches the tape's loss curve
  to `1e-15`.
- `FaithfulSoftmax`: the paper's exercise 8. The softmax of the continuous block
  taken on the node grid with Fejér quadrature weights, against the post's
  coefficient-wise softmax and a 400-node reference. The coefficient-wise kernel's
  rows integrate to up to 2.2 instead of 1 and its output stays 0.41 off at every
  `n`; the faithful one converges spectrally, to `3e-15` at `n = 32`.
- `InnerProductError`: the paper's exercise 9. `⟨a, b⟩_W` in double precision
  (ProofFormer's loop and torch's BLAS) against its exact rational value, with
  the `γ_{2n+2}` bound. Worst observed errors are 2–12 units against bounds of
  10–130.

The code the pages run is in `ProofFormerTorch/` (`Lowered`, `Faithful`,
`DotError`, `Fmt`).

### How the pages call libtorch at build time

`lean` can only run an `@[extern]` function while elaborating if the compiled
code is loaded. torchproof's library (and this package's, and ProofFormer's
core) are therefore `precompileModules := true`: Lake builds each as a shared
library linked to the shim and hands it to `lean` through the module setup.
Verso's `verso-literate` re-elaborates each page but ignores those libraries, so
`scripts/literate.sh` renders once, reruns it per page with the libraries in
`LD_PRELOAD`, and renders again. The Pages workflow uses that script for this
package.

One thing to know when writing pages: the backend's operations are pure, and
Lean computes a closed pure value once and shares it. A libtorch leaf
accumulates gradients in place, so leaves for training must be made in `IO`
(`BlockT.leavesOfFlat`), or a second run inherits the first one's gradients.

## No Mathlib

ProofFormer's tensor modules are core Lean, but its package requires Mathlib
for the proofs. This package therefore doesn't require `proofformer`. Its
lakefile compiles the modules it imports straight from `../proofformer`
(`ProofFormerCore`), so Mathlib is never fetched or built.

## Build

```bash
(cd ../torchproof && ./scripts/build-shim.sh)   # libtorch and the shim, once
lake build                                      # also elaborates the pages
.lake/build/bin/proofformer-torch-check
scripts/literate.sh                             # the HTML site (Linux)
```

## Next

T8 compiles tileproof's kernels to Metal, the other Mac item on the roadmap.
