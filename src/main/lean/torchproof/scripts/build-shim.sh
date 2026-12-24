#!/usr/bin/env bash
# Fetch libtorch and tch's C shim, then build .lake/shim/libtorchproof.so (Linux)
# or .lake/shim/libtorchproof.dylib (macOS). Run from the package directory, once,
# before `lake build`. Re-running skips what is already there.
#
#   libtorch: the torch 2.15.0 wheel from PyPI, which ships headers and shared
#             libraries. On Linux that wheel is the CUDA build; its CPU library
#             also needs libcudart and libcupti, taken from NVIDIA's PyPI wheels.
#             No GPU is needed to run on the CPU.
#   shim:     torch-sys/libtch from tch-rs at TCH_COMMIT (it pins torch 2.15.0).
set -euo pipefail

TORCH_VERSION=2.15.0
TCH_COMMIT=b02073c9c9c878b951a1ddcc12b5056907f1457c
PY_TAG=cp313
NV_VERSION=13.5.76

root=$(pwd)/.lake
mkdir -p "$root/libtorch" "$root/tch" "$root/shim"

case "$(uname -s)" in
  Linux)  plat=manylinux_2_28_x86_64; ext=so ;;
  Darwin) plat=macosx_14_0_arm64; ext=dylib ;;
  *) echo "unsupported OS" >&2; exit 1 ;;
esac

# Pick a wheel from PyPI's JSON for package $1 at version $2 whose file name
# contains every remaining argument; print its URL.
wheel_url() {
  python3 - "$@" <<'PY'
import json, sys, urllib.request
pkg, ver, *needles = sys.argv[1:]
d = json.load(urllib.request.urlopen(f"https://pypi.org/pypi/{pkg}/{ver}/json"))
for u in d["urls"]:
    if all(n in u["filename"] for n in needles):
        print(u["url"]); break
else:
    sys.exit(f"no {pkg} {ver} wheel matching {needles}")
PY
}

# Extract members under the given prefixes from wheel $1 into $2.
unzip_prefix() {
  python3 - "$@" <<'PY'
import sys, zipfile
whl, dest, *prefixes = sys.argv[1:]
z = zipfile.ZipFile(whl)
z.extractall(dest, [n for n in z.namelist() if any(n.startswith(p) for p in prefixes)])
PY
}

if [ ! -f "$root/libtorch/lib/libc10.$ext" ]; then
  echo "fetching torch $TORCH_VERSION ($plat)"
  url=$(wheel_url torch "$TORCH_VERSION" "$PY_TAG-$PY_TAG" "$plat")
  curl -sSL -o "$root/torch.whl" "$url"
  unzip_prefix "$root/torch.whl" "$root/wheel" torch/include/ torch/lib/
  rm -rf "$root/libtorch/include" "$root/libtorch/lib"
  mv "$root/wheel/torch/include" "$root/wheel/torch/lib" "$root/libtorch/"
  rm -rf "$root/wheel" "$root/torch.whl"
  if [ "$ext" = so ]; then
    for pkg in nvidia-cuda-runtime nvidia-cuda-cupti; do
      url=$(wheel_url "$pkg" "$NV_VERSION" x86_64 manylinux)
      curl -sSL -o "$root/nv.whl" "$url"
      unzip_prefix "$root/nv.whl" "$root/wheel" nvidia/
      cp "$root"/wheel/nvidia/cu13/lib/*.so* "$root/libtorch/lib/"
      rm -rf "$root/wheel" "$root/nv.whl"
    done
  fi
fi

if [ ! -f "$root/tch/torch_api_generated.cpp" ]; then
  echo "fetching tch's libtch at $TCH_COMMIT"
  for f in torch_api.h torch_api.cpp torch_api_generated.h torch_api_generated.cpp \
      stb_image.h stb_image_resize.h stb_image_write.h; do
    curl -sSL -o "$root/tch/$f" "https://raw.githubusercontent.com/LaurentMazare/tch-rs/$TCH_COMMIT/torch-sys/libtch/$f"
  done
fi

LEAN_INCLUDE=$(lean --print-prefix)/include
T="$root/libtorch"
CXXFLAGS="-std=c++20 -O2 -fPIC -I$T/include -I$T/include/torch/csrc/api/include -I$root/tch -I$LEAN_INCLUDE -D_GLIBCXX_USE_CXX11_ABI=1"
CXX=${CXX:-c++}

# An object is up to date when its stamp matches: the hash of its source, our
# header, Lean's header and the compiler's flags. File times would not do: a fresh
# checkout is newer than objects restored from CI's cache, so all were recompiled.
if command -v sha256sum >/dev/null; then sha() { sha256sum; }; else sha() { shasum -a 256; }; fi
build() { # source object
  local stamp
  stamp=$({ cat "$1" ffi/torchproof.h "$LEAN_INCLUDE/lean/lean.h"; echo "$CXXFLAGS $TORCH_VERSION $TCH_COMMIT"; "$CXX" --version; } | sha)
  if [ ! -f "$2" ] || [ "$(cat "$2.stamp" 2>/dev/null)" != "$stamp" ]; then
    echo "compiling $(basename "$1")"
    $CXX $CXXFLAGS -c "$1" -o "$2"
    echo "$stamp" > "$2.stamp"
  fi
}
build "$root/tch/torch_api.cpp" "$root/shim/torch_api.o"
build "$root/tch/torch_api_generated.cpp" "$root/shim/torch_api_generated.o"
build ffi/torchproof.cpp "$root/shim/torchproof.o"
build ffi/ops.cpp "$root/shim/ops.o"

if [ "$ext" = so ]; then
  rpath='-Wl,-rpath,$ORIGIN/../libtorch/lib'
else
  # Lean's runtime symbols come from the executable, and tch's Rust stream
  # callbacks are never called; macOS's linker needs both left for load time.
  rpath='-Wl,-rpath,@loader_path/../libtorch/lib -undefined dynamic_lookup'
fi
$CXX -shared -o "$root/shim/libtorchproof.$ext" "$root"/shim/*.o -L"$T/lib" -ltorch_cpu -lc10 $rpath
echo "built $root/shim/libtorchproof.$ext"
