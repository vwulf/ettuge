#!/usr/bin/env bash
# Fetch XLA's CPU PJRT plugin (OpenXLA's `xla-cpu-pjrt` wheel on PyPI) and build
# the C shim jaxproof links against. No Python: the wheel is a zip, and only the
# plugin (`xla_cpu_pjrt.so`, a C API, no Python symbols) and its header are used.
#
#   scripts/fetch-pjrt.sh        # -> .lake/pjrt/{xla_cpu_pjrt.so,pjrt_c_api.h,libjaxproofpjrt.so}
#
# Linux only: the wheel is built for manylinux x86_64 and aarch64, not macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
out=.lake/pjrt
mkdir -p "$out"

case "$(uname -m)" in
  x86_64)
    url=https://files.pythonhosted.org/packages/5d/ca/5487881b30d07396c168749ead36f57dbc4538cafdc535943afc81b3e5a2/xla_cpu_pjrt-0.0.1-py3-none-manylinux_2_27_x86_64.whl
    sha=55837b6b7b47daa717f2d9a5a03563ea0ceaa338d06a81a1e2d3f060d960decc ;;
  aarch64)
    url=https://files.pythonhosted.org/packages/c9/2d/2c6703356beded886d95f9e37adb49aeca7b21e7617f2ff59893f038f61e/xla_cpu_pjrt-0.0.1-py3-none-manylinux_2_27_aarch64.whl
    sha=8f613be6e891858f40d64f9799319502fff42689661944fc18a6ffd8210b30c9 ;;
  *) echo "no xla-cpu-pjrt wheel for $(uname -m)" >&2; exit 1 ;;
esac

if [ ! -f "$out/xla_cpu_pjrt.so" ]; then
  whl="$out/xla_cpu_pjrt.whl"
  curl -sSfL -o "$whl" "$url"
  echo "$sha  $whl" | sha256sum -c -
  unzip -o -j -q "$whl" xla_plugins/xla_cpu_pjrt/xla_cpu_pjrt.so xla_plugins/xla_cpu_pjrt/include/pjrt_c_api.h -d "$out"
  rm "$whl"
fi

lean_prefix="$(lean --print-prefix)"
cc -O2 -fPIC -shared -std=c11 -Wall -Wextra \
  -I "$out" -I "$lean_prefix/include" \
  native/jaxproof-pjrt.c -o "$out/libjaxproofpjrt.so" -ldl
echo "built $out/libjaxproofpjrt.so"
