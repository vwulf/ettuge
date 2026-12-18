#!/usr/bin/env bash
# Build and run the max-pool out-of-bounds repro against the libtorch that
# torchproof's build-shim.sh fetched. Exits 1 while libtorch has the bug.
set -euo pipefail
cd "$(dirname "$0")"
T=$(realpath ../../torchproof/.lake/libtorch)
out=${TMPDIR:-/tmp}/maxpool_oob
${CXX:-c++} -std=c++20 -O1 -I"$T/include" -I"$T/include/torch/csrc/api/include" \
  -D_GLIBCXX_USE_CXX11_ABI=1 maxpool_oob.cpp -o "$out" \
  -L"$T/lib" -ltorch_cpu -lc10 -Wl,-rpath,"$T/lib" -Wl,--allow-shlib-undefined
exec "$out"
