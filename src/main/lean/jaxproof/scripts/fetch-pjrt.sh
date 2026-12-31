#!/usr/bin/env bash
# Fetch a PJRT plugin and build the C shim jaxproof links against. No Python:
# a wheel is a zip, and only the plugin (a C API, no Python symbols) and the
# PJRT header are used.
#
#   scripts/fetch-pjrt.sh [cuda]
#
# Linux (x86_64, aarch64): OpenXLA's CPU plugin, the `xla-cpu-pjrt` wheel on
#   PyPI -> .lake/pjrt/{xla_cpu_pjrt.so,pjrt_c_api.h,libjaxproofpjrt.so}
# macOS (arm64): Apple's Metal plugin, the `jax-metal` 0.1.1 wheel on PyPI
#   (MIT licence) -> .lake/pjrt/{pjrt_plugin_metal_14.dylib,libjaxproofpjrt.dylib}.
#   The header comes from the x86_64 CPU wheel (the jax-metal wheel has none);
#   nothing else from that wheel is kept.
# With `cuda` (Linux x86_64), also the plugin JAX uses on NVIDIA GPUs, the
#   `jax-cuda12-pjrt` 0.12.2 wheel, and the NVIDIA libraries it loads, all from
#   PyPI at pinned versions -> .lake/pjrt/cuda/. pip only downloads them (about
#   3 GB); no Python runs with the plugin. The GPU's driver must already be
#   there. Then: source .lake/pjrt/cuda/env.sh
set -euo pipefail
cd "$(dirname "$0")/.."
out=.lake/pjrt
mkdir -p "$out"

cpu_x86_url=https://files.pythonhosted.org/packages/5d/ca/5487881b30d07396c168749ead36f57dbc4538cafdc535943afc81b3e5a2/xla_cpu_pjrt-0.0.1-py3-none-manylinux_2_27_x86_64.whl
cpu_x86_sha=55837b6b7b47daa717f2d9a5a03563ea0ceaa338d06a81a1e2d3f060d960decc
cpu_arm_url=https://files.pythonhosted.org/packages/c9/2d/2c6703356beded886d95f9e37adb49aeca7b21e7617f2ff59893f038f61e/xla_cpu_pjrt-0.0.1-py3-none-manylinux_2_27_aarch64.whl
cpu_arm_sha=8f613be6e891858f40d64f9799319502fff42689661944fc18a6ffd8210b30c9
metal_url=https://files.pythonhosted.org/packages/09/dc/6d8fbfc29d902251cf333414cf7dcfaf4b252a9920c881354584ed36270d/jax_metal-0.1.1-py3-none-macosx_13_0_arm64.whl
metal_sha=f1dbfecb298cdd3ba6da3ad6dc9a2adb63d71741f8b8ece28c296b32d608b6c8
cuda_sha=e14974cccb157c3b8c0eb7c286d39cd199a5f29b46c153d2b31505620a4941aa
cuda_libs=(nvidia-cublas-cu12==12.9.3.13 nvidia-cuda-cupti-cu12==12.9.79 nvidia-cuda-nvcc-cu12==12.9.86
  nvidia-cuda-nvrtc-cu12==12.9.86 nvidia-cuda-runtime-cu12==12.9.79 nvidia-cudnn-cu12==9.29.0.40
  nvidia-cufft-cu12==11.4.1.4 nvidia-cusolver-cu12==11.7.5.82 nvidia-cusparse-cu12==12.5.10.65
  nvidia-nccl-cu12==2.32.7 nvidia-nvjitlink-cu12==12.9.86)

sha256() { if command -v sha256sum >/dev/null; then sha256sum -c -; else shasum -a 256 -c -; fi; }

# fetch URL SHA FILE...: download a wheel, check it, unzip FILEs into $out.
fetch() {
  local url=$1 sha=$2; shift 2
  local whl="$out/plugin.whl"
  curl -sSfL -o "$whl" "$url"
  echo "$sha  $whl" | sha256
  unzip -o -j -q "$whl" "$@" -d "$out"
  rm "$whl"
}

case "$(uname -s)/$(uname -m)" in
  Linux/x86_64|Linux/aarch64)
    if [ "$(uname -m)" = x86_64 ]; then url=$cpu_x86_url sha=$cpu_x86_sha; else url=$cpu_arm_url sha=$cpu_arm_sha; fi
    [ -f "$out/xla_cpu_pjrt.so" ] ||
      fetch "$url" "$sha" xla_plugins/xla_cpu_pjrt/xla_cpu_pjrt.so xla_plugins/xla_cpu_pjrt/include/pjrt_c_api.h
    lib=libjaxproofpjrt.so
    flags=(-shared -ldl) ;;
  Darwin/arm64)
    [ -f "$out/pjrt_c_api.h" ] || fetch "$cpu_x86_url" "$cpu_x86_sha" xla_plugins/xla_cpu_pjrt/include/pjrt_c_api.h
    [ -f "$out/pjrt_plugin_metal_14.dylib" ] ||
      fetch "$metal_url" "$metal_sha" jax_plugins/metal_plugin/pjrt_plugin_metal_14.dylib
    lib=libjaxproofpjrt.dylib
    # Lean's runtime symbols resolve against the executable at load time.
    flags=(-dynamiclib -undefined dynamic_lookup -install_name @rpath/$lib) ;;
  *) echo "no PJRT plugin for $(uname -s)/$(uname -m)" >&2; exit 1 ;;
esac

if [ "${1:-}" = cuda ]; then
  [ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || { echo "the CUDA plugin is for Linux x86_64" >&2; exit 1; }
  plugin="$out/cuda/jax_plugins/xla_cuda12/xla_cuda_plugin.so"
  if [ ! -f "$plugin" ]; then
    # Only the plugin, by hash. The libraries are the ones jax-cuda12-plugin
    # 0.12.2 asks for; the plugin finds them beside it (its RUNPATH).
    printf '%s\n' "jax-cuda12-pjrt==0.12.2 --hash=sha256:$cuda_sha" > "$out/cuda.txt"
    python3 -m pip install -q --only-binary :all: --no-deps --require-hashes --target "$out/cuda" -r "$out/cuda.txt" & a=$!
    python3 -m pip install -q --only-binary :all: --no-deps --target "$out/cuda-libs" "${cuda_libs[@]}" & b=$!
    wait "$a"; wait "$b"
    mv "$out/cuda-libs/nvidia" "$out/cuda/nvidia"
    rm -r "$out/cuda-libs" "$out/cuda.txt"
  fi
  # What JAX's Python would set up: the libraries' folders, and where ptxas and
  # libdevice are.
  nv="$PWD/$out/cuda/nvidia"
  {
    echo "export JAXPROOF_PJRT='$PWD/$plugin'"
    echo "export XLA_FLAGS='--xla_gpu_cuda_data_dir=$nv/cuda_nvcc'"
    echo "export LD_LIBRARY_PATH='$(printf '%s:' "$nv"/*/lib)'\"\${LD_LIBRARY_PATH:-}\""
  } > "$out/cuda/env.sh"
  echo "fetched $plugin; source $out/cuda/env.sh to use it"
fi

lean_prefix="$(lean --print-prefix)"
cc -O2 -fPIC -std=c11 -Wall -Wextra \
  -I "$out" -I "$lean_prefix/include" \
  native/jaxproof-pjrt.c -o "$out/$lib" "${flags[@]}"
echo "built $out/$lib"
