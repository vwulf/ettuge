#!/usr/bin/env bash
# Download SmolLM2-135M (Hugging Face, Apache 2.0: tokenizer, config, 270 MB of
# BF16 weights) at a pinned revision into
# .lake/smollm2 and check the files' SHA-256. Usage: scripts/fetch-smollm2.sh [--tokenizer-only]
set -euo pipefail
cd "$(dirname "$0")/.."
REV=93efa2f097d58c2a74874c7e644dbc9b0cee75a2
BASE="https://huggingface.co/HuggingFaceTB/SmolLM2-135M/resolve/$REV"
DIR=.lake/smollm2
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 3 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch tokenizer.json 9ca9acddb6525a194ec8ac7a87f24fbba7232a9a15ffa1af0c1224fcd888e47c
fetch config.json 1d556eab73b69c7f11f64c557a2f9c6f440bd4c6b89bb2584a6b498c92603843
if [ "${1:-}" != "--tokenizer-only" ]; then
  fetch model.safetensors 80521b40281d6ce74e35c9282c22539e75aa0ac8578892b2a59955ef78d55da1
fi
