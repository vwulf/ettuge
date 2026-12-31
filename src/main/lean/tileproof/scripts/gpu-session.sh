#!/usr/bin/env bash
# Everything tileproof and jaxproof are waiting to do on an NVIDIA GPU, from an
# empty Ubuntu machine to the results, with nobody watching.
#
#   scripts/gpu-session.sh OUT          # on a rented A100, from a clone of the repository
#   MOCK=1 scripts/gpu-session.sh OUT   # a rehearsal on any Linux machine, with no GPU
#
# Setup (Lean, both builds, Triton, NVIDIA's libraries) runs at once, not in turn.
# Then, one at a time so nothing disturbs a timing:
#   1. every kernel suite on the GPU, against the interpreter;
#   2. our kernels timed against hand-written Triton;
#   3. the same block through XLA: jaxproof's checks, and the block of (2) timed.
# A step that fails is recorded and the next one runs. OUT/summary.txt says what
# happened, and OUT/done appears last, whatever happened. It rents and removes
# nothing: whoever starts the machine sets its time limit.
#
# The kernels are compiled for sm_80, so the GPU has to be an A100 (or another
# sm_8x). MOCK uses native/mock-cuda.c for the first two and XLA's CPU client for
# the third, at small sizes; its times mean nothing.
set -uo pipefail

OUT=$(mkdir -p "${1:?usage: gpu-session.sh OUT}" && cd "$1" && pwd)
MOCK=${MOCK:-}
here=$(cd "$(dirname "$0")/.." && pwd)
jax=$(cd "$here/../jaxproof" && pwd)
WORK=${WORK:-$HOME/gpu-session}   # the machine's own disk: Lean and Python's packages
mkdir -p "$WORK" "$OUT/logs"
rm -f "$OUT/done" "$OUT/summary.txt"
export PIP_NO_CACHE_DIR=1 PIP_ROOT_USER_ACTION=ignore PIP_DISABLE_PIP_VERSION_CHECK=1
export TRITON_DEFAULT_FP_FUSION=1
export PATH=$WORK/lean/bin:$PATH
started=$(date +%s)
trap 'echo "total $(( $(date +%s) - started )) s" >> "$OUT/summary.txt"; touch "$OUT/done"' EXIT

# step NAME LIMIT COMMAND…: its output in logs/NAME.log, its fate in summary.txt.
step() {
  local name=$1 limit=$2 t code; shift 2
  t=$(date +%s)
  timeout -k 10 "$limit" "$@" > "$OUT/logs/$name.log" 2>&1
  code=$?
  echo "$name: $([ $code = 0 ] && echo ok || echo "FAILED ($code)"), $(( $(date +%s) - t )) s" | tee -a "$OUT/summary.txt"
  return $code
}

get_lean() {
  set -e
  [ -x "$WORK/lean/bin/lean" ] && return 0
  local v; v=$(sed 's/.*:v//' "$here/lean-toolchain")
  curl -sSfL --retry 3 -o "$WORK/lean.tar.zst" \
    "https://github.com/leanprover/lean4/releases/download/v$v/lean-$v-linux.tar.zst"
  echo "2b7ab1ed8b92d2e6abfaf41344823b510064dbc9c0260cac73eb496ab2dea6eb  $WORK/lean.tar.zst" | sha256sum -c -
  python3 -m pip install -q --target "$WORK/zstd" zstandard
  mkdir -p "$WORK/lean.part"
  PYTHONPATH=$WORK/zstd python3 -c 'import sys, zstandard
zstandard.ZstdDecompressor().copy_stream(open(sys.argv[1], "rb"), sys.stdout.buffer)' "$WORK/lean.tar.zst" |
    tar x -C "$WORK/lean.part" --strip-components 1
  mv "$WORK/lean.part" "$WORK/lean"
  rm "$WORK/lean.tar.zst"
}
get_triton() {
  [ -d "$WORK/py/triton" ] || python3 -m pip install -q --only-binary :all: --target "$WORK/py" triton==3.9.0 numpy
}
build_tileproof() {
  set -e
  cd "$here"; scripts/build-cuda-shim.sh; lake build tileproof-cuda
  .lake/build/bin/tileproof-cuda print out/cuda
}
build_jaxproof() { set -e; cd "$jax"; lake build jaxproof-check; }
get_plugin() { set -e; cd "$jax"; if [ -n "$MOCK" ]; then scripts/fetch-pjrt.sh; else scripts/fetch-pjrt.sh cuda; fi; }
cubins() { cd "$here" && PYTHONPATH=$WORK/py python3 scripts/cuda-cubins.py out/cuda; }
export -f get_lean get_triton build_tileproof build_jaxproof get_plugin cubins
export here jax WORK MOCK

{ nvidia-smi || echo "no nvidia-smi"; nproc; free -g; git -C "$here" rev-parse HEAD; } > "$OUT/logs/machine.log" 2>&1

# Setup. The compiler's work starts as soon as Lean has printed the kernels.
step triton 600 bash -c get_triton & triton=$!
step lean 600 bash -c get_lean || exit 1
step plugin 900 bash -c get_plugin & plugin=$!
step build-tileproof 900 bash -c build_tileproof & tp=$!
# The shim jaxproof links needs the plugin's header.
( wait_for=$jax/.lake/pjrt/libjaxproofpjrt.so
  for _ in $(seq 900); do [ -e "$wait_for" ] && break; sleep 1; done
  step build-jaxproof 900 bash -c build_jaxproof ) & jp=$!
wait $triton; wait $tp && step cubins 1200 bash -c cubins
wait $plugin; wait $jp
[ -n "$MOCK" ] && tokens=256 seeds=10 || tokens=4096 seeds=40
# The block's reference on one CPU core, which takes minutes: ready by the time
# the first two parts are done.
step jax-reference 900 "$jax/.lake/build/bin/jaxproof-check" block-ref $tokens "$WORK/block-ref" & ref=$!

# The GPU.
cd "$here"
if [ -n "$MOCK" ]; then
  export TILEPROOF_CUDA=$here/.lake/cuda/libmockcuda.so
  # The kernels the stand-in knows.
  step check 600 .lake/build/bin/tileproof-cuda check out/cuda 24 \
    "ProofFormer block" vadd matmul softmaxLoop linearBiasRelu attentionRes
  step bench 600 .lake/build/bin/tileproof-cuda bench out/cuda 0 1 1 --small
else
  step check 900 .lake/build/bin/tileproof-cuda check out/cuda 24
  step bench 1800 .lake/build/bin/tileproof-cuda bench out/cuda
  # shellcheck disable=SC1091
  . "$jax/.lake/pjrt/cuda/env.sh"
fi
cp out/cuda/bench.tsv "$OUT/" 2>/dev/null
cd "$jax"
jp=.lake/build/bin/jaxproof-check
wait $ref
JAXPROOF_DTYPE=f64 step jax-block-f64 600 $jp block $tokens 100 "$WORK/block-ref"
JAXPROOF_DTYPE=f32 step jax-block-f32 600 $jp block $tokens 100 "$WORK/block-ref"
JAXPROOF_DTYPE=f32 JAXPROOF_TF32=1 step jax-block-tf32 600 $jp block $tokens 100 "$WORK/block-ref"
JAXPROOF_DTYPE=f64 step jax-check-f64 900 $jp $seeds
JAXPROOF_DTYPE=f32 step jax-check-f32 900 $jp $seeds
