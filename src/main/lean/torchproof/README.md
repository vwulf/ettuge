# torchproof: libtorch from Lean

A Lean 4 binding to libtorch through the C shim of
[tch-rs](https://github.com/LaurentMazare/tch-rs) (`torch-sys/libtch`), in the
style of tch: the shim turns C++ into plain C functions (`atg_*` for the ~2,700
ATen ops), and Lean calls those. This is phase **T4** of the Funcformer tensor
roadmap; the Funcformer backend on top of it is T5.

Status: **spike**. About twenty hand-bound operations, enough for a Funcformer
block and its gradients. The rest will be generated from the shim's header.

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
- `Main.lean`: `torchproof-smoke`, the spike's checks.

## Build

```bash
./scripts/build-shim.sh        # once: ~550 MB download, ~1.5 min of C++
lake build
.lake/build/bin/torchproof-smoke
```

The smoke test checks a round trip, shapes, `matmul`, `linear`, `softmax`, that
a libtorch shape error comes back as an IO error, `backward` on `Σ x²`, and that
2,000 tensors of 800 kB leave resident memory almost unchanged.

## Pins

torch 2.15.0 and tch-rs `b02073c` move together: tch checks the libtorch
version it was generated for. Bump both at once.
