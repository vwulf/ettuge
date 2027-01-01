#!/usr/bin/env bash
# Fetch MLX and its C API, and build .lake/shim/libmlxproof.{so,dylib}. Run it once, before
# `lake build`. No Python runs: a wheel is a zip, and only the library and its headers are used.
#
#   MLX:    Apple's own wheels on PyPI, pinned by SHA-256. On a Mac (arm64, macOS 15 or later)
#           `mlx-metal`, with the compiled Metal kernels; on Linux (x86_64, aarch64) `mlx-cpu`.
#   mlx-c:  Apple's C API at v0.8.0, the release made for this MLX, compiled into the shim.
set -euo pipefail
cd "$(dirname "$0")/.."

MLX=0.32.4
MLXC=a26f2d584a14ec619ae8db9a09be03becd47598a # v0.8.0
MLXC_SHA=b2cd55408fb15e5cf44c622355ff3445b58fb835f691db07d620047dff24548c
PYPI=https://files.pythonhosted.org/packages

root=$PWD/.lake
mkdir -p "$root/shim"
case "$(uname -s)/$(uname -m)" in
  Linux/x86_64)
    url=$PYPI/a4/0f/1f3e0d30ccae2f7e9cd270633f8fd79d470248c07be3d501cebf9271783f/mlx_cpu-$MLX-py3-none-manylinux_2_35_x86_64.whl
    sha=0e0a24fa2ce8b6b94d2e6a90604e8813aa8e29fcb918bb2aa01cfb6d133d8cee ;;
  Linux/aarch64)
    url=$PYPI/06/05/d4098fa8941a29f070b8addcf93dad7ead8447e1c6dda29fba87ff844731/mlx_cpu-$MLX-py3-none-manylinux_2_35_aarch64.whl
    sha=1289e85e64af1fd16380bf331438bfe4afe875d27afc3e0bcf35f427c488fadd ;;
  Darwin/arm64)
    url=$PYPI/54/8c/9754dd6c4db485037f59cc8be6495738e14cdeb8bf19d5bddb5e96da890f/mlx_metal-$MLX-py3-none-macosx_15_0_arm64.whl
    sha=9f0a3cc26d89724434d9684932fc6f3e4e83669d2a895d858ed2c8a55eb84e8b ;;
  *) echo "there is no MLX wheel for $(uname -s)/$(uname -m)" >&2; exit 1 ;;
esac

digest() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi | cut -d' ' -f1; }
fetch() { # URL SHA FILE
  curl -sSfL --retry 3 -o "$3" "$1"
  [ "$(digest "$3")" = "$2" ] || { echo "$3: wrong SHA-256" >&2; exit 1; }
}

if [ ! -f "$root/mlx/$sha" ]; then
  echo "fetching MLX $MLX"
  rm -rf "$root/mlx"; mkdir -p "$root/mlx"
  fetch "$url" "$sha" "$root/mlx.whl"
  unzip -q "$root/mlx.whl" -d "$root/mlx"
  rm "$root/mlx.whl"
  touch "$root/mlx/$sha"
fi
if [ ! -f "$root/mlx-c/$MLXC_SHA" ]; then
  echo "fetching mlx-c"
  rm -rf "$root/mlx-c"; mkdir -p "$root/mlx-c"
  fetch "https://github.com/ml-explore/mlx-c/archive/$MLXC.tar.gz" "$MLXC_SHA" "$root/mlx-c.tar.gz"
  tar -xzf "$root/mlx-c.tar.gz" -C "$root/mlx-c" --strip-components 1
  rm "$root/mlx-c.tar.gz"
  touch "$root/mlx-c/$MLXC_SHA"
fi

lean_include=$(lean --print-prefix)/include
CC=${CC:-cc}; CXX=${CXX:-c++}
flags="-O2 -fPIC -I$root/mlx-c -I$root/mlx/mlx/include -I$lean_include"

# Compile $1 to $2 unless its stamp, a hash of all that goes in, is there: a fresh checkout is newer than
# objects from CI's cache, so file times would not do.
build() {
  local how=$CXX std=-std=c++20 stamp
  case $1 in *.c) how=$CC; std="-std=gnu11 -Wall" ;; esac
  stamp=$({ cat "$1" "$lean_include/lean/lean.h"; echo "$flags $std $MLX $MLXC"; "$how" --version; } | digest)
  if [ ! -f "$2" ] || [ "$(cat "$2.stamp" 2>/dev/null)" != "$stamp" ]; then
    echo "compiling $(basename "$1")"
    $how $std $flags -c "$1" -o "$2"
    echo "$stamp" > "$2.stamp"
  fi
}
pids=()
for f in ffi/mlxproof.c "$root"/mlx-c/mlx/c/*.cpp; do
  build "$f" "$root/shim/$(basename "${f%.*}").o" & pids+=($!)
  if [ ${#pids[@]} -ge 4 ]; then wait "${pids[0]}"; pids=("${pids[@]:1}"); fi
done
for p in "${pids[@]}"; do wait "$p"; done

if [ "$(uname -s)" = Darwin ]; then
  lib=libmlxproof.dylib
  # Lean's own functions come from the executable, when it is loaded.
  link=(-dynamiclib -undefined dynamic_lookup -install_name "@rpath/$lib" -Wl,-rpath,@loader_path/../mlx/mlx/lib)
else
  lib=libmlxproof.so
  link=(-shared '-Wl,-rpath,$ORIGIN/../mlx/mlx/lib')
fi
"$CXX" -o "$root/shim/$lib" "$root"/shim/*.o -L"$root/mlx/mlx/lib" -lmlx "${link[@]}"
echo "built $root/shim/$lib"
