#!/usr/bin/env bash
# Download OLMoE-1B-7B-0924 (Hugging Face allenai/OLMoE-1B-7B-0924, Apache 2.0: 16 layers
# of 64 experts, top-8 routing; config and 13.8 GB of bfloat16 weights in three files) at a
# pinned revision into .lake/olmoe and check the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=6d84c48581ece794365f2b8e9cfb043c68ade9c5
BASE="https://huggingface.co/allenai/OLMoE-1B-7B-0924/resolve/$REV"
DIR=.lake/olmoe
mkdir -p "$DIR"
sum() { if command -v sha256sum >/dev/null; then sha256sum -c --quiet -; else shasum -a 256 -c - >/dev/null; fi; }
fetch() {
  local name=$1 want=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$want  $DIR/$name" | sum 2>/dev/null; then
    curl -sSfL --retry 3 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$want  $DIR/$name" | sum
  echo "$name: OK"
}
fetch config.json 3643aa880d2f1c9b418156269ae791c73e5612d6b6b6fde0724d927cf89b6335
fetch model-00001-of-00003.safetensors 5e3cff7e367794685c241169072c940d200918617d5e2813f1c387dff52d845e
fetch model-00002-of-00003.safetensors 15ef5c730ee3cfed7199498788cd2faf337203fc74b529625e7502cdd759f4a7
fetch model-00003-of-00003.safetensors a9abac4ac1b55c9adabac721a02fa39971f103eea9a65c310972b1246de76e04
