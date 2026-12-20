# torchproof: libtorch from Lean

Paper: [torchproof: libtorch from Lean, checked against proofs](https://vwulf.github.io/ettuge/FP/torchproof-paper.pdf). Walkthrough with every check's output: [torchproof, step by step](https://vwulf.github.io/ettuge/FP/torchproof-step-by-step).

A Lean 4 binding to libtorch through the C shim of
[tch-rs](https://github.com/LaurentMazare/tch-rs) (`torch-sys/libtch`), in the
style of tch: the shim turns C++ into plain C functions (`atg_*` for the ~2,700
ATen ops), and Lean calls those. This is phase **T4** of the ProofFormer tensor
roadmap; the ProofFormer backend on top of it is T5.

Status: every op in the shim is bound. About twenty hand-written operations
(`TorchProof.Tensor`) cover a ProofFormer block and its gradients; the other
2,666 are generated (`TorchProof.Ops`).

## How it fits together

- `ffi/torchproof.cpp`: Lean glue. A tensor is a Lean external object whose
  finalizer calls `at_free`, so Lean's reference counting frees it. After each
  shim call the pending libtorch error, if any, becomes an `IO.userError`.
- `TorchProof/FFI.lean`: the `@[extern]` declarations (`Tensor.matmul`,
  `Tensor.linear`, `Tensor.softmax`, `Tensor.backward`, `Tensor.grad`, …).
- `scripts/build-shim.sh`: fetches libtorch (the torch 2.15.0 wheel from PyPI,
  which carries headers and shared libraries) and the shim at a pinned tch-rs
  commit, then builds `.lake/shim/libtorchproof.so` (`.dylib` on macOS). On Linux
  the PyPI wheel is the CUDA build, whose CPU library also loads `libcudart` and
  `libcupti`; the script takes those from NVIDIA's PyPI wheels. No GPU is needed.
  On macOS (Apple silicon) the wheel is the `macosx_14_0_arm64` one, whose CPU
  library includes the MPS device. The dylib leaves its Lean runtime symbols to
  be found in the executable at load time (`-undefined dynamic_lookup`), and the
  executables' link flags keep `lean_mk_io_user_error`, which Lean code never
  calls, from being dead-stripped.
- `Gen.lean`: `torchproof-gen`, written in Lean, reads tch's
  `torch_api_generated.cpp` and writes `TorchProof/Ops.lean` (one `@[extern]`
  per op, named as in torch: `Ops.max_pool2d`, `Ops.scaled_dot_product_attention`)
  and `ffi/ops.cpp`. Its header has the table of how C parameters become Lean
  arguments: optional tensors are `Option Tensor`, int lists `Array Int64`,
  strings `String`, dtypes and devices tch's `Int32` codes. Ops with several
  outputs return tuples; list results are `Array Tensor`. Both generated files
  are committed, and CI checks they match the pinned shim.
- `ffi/torchproof.h`: helpers shared by both C++ files (the tensor object, errors,
  tuples, list conversion).
- `Main.lean`: `torchproof-smoke`, the spike's checks.
- `OpsCheck.lean`: `torchproof-ops`, one check per kind of argument or result
  the generator handles (lists in and out, optional lists, tuples, strings,
  scalars, optional tensors, `Option Float`, errors, in-place ops, autograd).

## Build

```bash
./scripts/build-shim.sh        # once: ~550 MB download, ~4 min of C++
lake build
.lake/build/bin/torchproof-smoke
.lake/build/bin/torchproof-ops

# after bumping the tch pin:
lake exe torchproof-gen .lake/tch/torch_api_generated.cpp
```

The smoke test checks a round trip, shapes, `matmul`, `linear`, `softmax`, that
a libtorch shape error comes back as an IO error, `backward` on `Σ x²`, and that
2,000 tensors of 800 kB leave resident memory almost unchanged (on Linux, where
`/proc` gives it), and prints whether libtorch sees an MPS device.

`Device` (`.cpu`, `.cuda i`, `.mps`) and `Kind` (`.float32`, `.float64`) name
tch's codes. The hand-bound `sum` and `softmax` keep their input's dtype, so they
run in Float32 on MPS, which has no Float64.

Ops whose names end in `_` work in place, as in torch: they change their first
tensor, which other Lean values may share, so use them only on tensors you own.
Scalars are passed as `Float`.

## Pins

torch 2.15.0 and tch-rs `b02073c` move together: tch checks the libtorch
version it was generated for. Bump both at once.
