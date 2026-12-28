#!/usr/bin/env bash
# Download SmolLM2-360M (Hugging Face, Apache 2.0: tokenizer, config, 724 MB of
# BF16 weights) at a pinned revision into
# .lake/smollm2-360m and check the files' SHA-256. Its tokenizer is SmolLM2-135M's.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=f8027fd0eaeea54caa13c31d31b9fdc459c38b49
BASE="https://huggingface.co/HuggingFaceTB/SmolLM2-360M/resolve/$REV"
DIR=.lake/smollm2-360m
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 3 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch tokenizer.json 9ca9acddb6525a194ec8ac7a87f24fbba7232a9a15ffa1af0c1224fcd888e47c
fetch config.json 34f7801487078de7e434e19162c497e5cc6ff397080e40e8586627cb68a5168a
fetch model.safetensors 7aaff6661428bed033abba9522bec81938678642cca3181fe752b6ca9e1e540f
