#!/usr/bin/env bash
# Download polymathic-ai/FNO-turbulent_radiative_layer_2D (a Fourier neural
# operator from neuraloperator 0.3.0, trained on The Well's 2-D turbulent
# radiative layer: 16 input channels (4 time steps of 4 fields), 4 outputs,
# 4 blocks of 128 channels, 16 × 16 modes; 76 MB of float32) at a pinned
# revision into .lake/fno and check the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=49357c80caeecf58a34964c648f8660db5764422
BASE="https://huggingface.co/polymathic-ai/FNO-turbulent_radiative_layer_2D/resolve/$REV"
DIR=.lake/fno
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json f61fd87f2fec488e686ef7b5a58cddcf97cdb78731f5e947cc5b0b77ac100b41
fetch model.safetensors 4e518e0a553a660beea0037b1abb37a374e2599b4132f79a48474b11f7ecc519
