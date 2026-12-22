#!/usr/bin/env bash
# Download the transformer of hf-internal-testing/tiny-sd3-pipe (diffusers'
# own test pipeline for Stable Diffusion 3: an SD3Transformer2DModel with
# random weights, 1 layer, 4 heads of 8, 1.3 MB of float32) at a pinned
# revision into .lake/sd3tiny and check the files' SHA-256. No small trained
# SD3 transformer is published in diffusers' format; this one is what
# diffusers tests its SD3 code against.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=309fbef85960712c84ff0793d3594951235fff9b
BASE="https://huggingface.co/hf-internal-testing/tiny-sd3-pipe/resolve/$REV/transformer"
DIR=.lake/sd3tiny
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json e0ab5c9ee5f58659f7921273a553f56a15f791dc15425213e3b991b95f940ce5
fetch diffusion_pytorch_model.safetensors 8ec3dbd81a46df7a8fec37608af7d0f1b11f2392e7cd7f07502338d610025891
