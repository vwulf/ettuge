#!/usr/bin/env bash
# Build .lake/cuda/libtileproofcuda.so from native/tileproof-cuda.c, the C shim
# tileproof-cuda launches its kernels through, and libmockcuda.so from
# native/mock-cuda.c, a stand-in for the CUDA driver to test the shim with no GPU
# (TILEPROOF_CUDA=.lake/cuda/libmockcuda.so). Linux only; needs a C compiler and
# nothing of CUDA's. Run from the package directory before `lake build tileproof-cuda`.
set -euo pipefail

out=.lake/cuda
mkdir -p "$out"
flags=(-O2 -std=gnu11 -Wall -Wextra -fPIC -shared)
cc "${flags[@]}" -I"$(lean --print-prefix)/include" native/tileproof-cuda.c -o "$out/libtileproofcuda.so" -ldl -lm
cc "${flags[@]}" native/mock-cuda.c -o "$out/libmockcuda.so" -lm
echo "built $out/libtileproofcuda.so and $out/libmockcuda.so"
