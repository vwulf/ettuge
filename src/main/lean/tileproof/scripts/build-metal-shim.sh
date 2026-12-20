#!/usr/bin/env bash
# Build .lake/metal/libtileproofmetal.dylib from native/tileproof-metal.m, the
# Objective-C shim tileproof-metal launches its kernels through. macOS only;
# needs only the Command Line Tools (clang and the Metal framework), not Xcode.
# Run from the package directory before `lake build tileproof-metal`.
set -euo pipefail

if [ "$(uname -s)" != Darwin ]; then echo "Metal needs macOS" >&2; exit 1; fi
out=.lake/metal
mkdir -p "$out"
LEAN_INCLUDE=$(lean --print-prefix)/include
src=native/tileproof-metal.m
lib=$out/libtileproofmetal.dylib
if [ ! -f "$lib" ] || [ "$src" -nt "$lib" ]; then
  # Lean's runtime symbols come from the executable at load time.
  clang -O2 -fobjc-arc -fPIC -shared -I"$LEAN_INCLUDE" "$src" -o "$lib" \
    -framework Metal -framework MetalPerformanceShaders -framework Foundation -undefined dynamic_lookup
fi
echo "built $lib"
