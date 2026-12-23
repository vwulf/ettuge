#!/usr/bin/env bash
# Download Qwen3.5-0.8B-Base (Hugging Face Qwen/Qwen3.5-0.8B-Base, Apache 2.0:
# a hybrid of Gated DeltaNet and gated attention, 24 layers, 1024 wide, 18 of
# them linear; a vision tower lmproof does not read; 1.7 GB of bfloat16) at a
# pinned revision into .lake/qwen35 and check the files' SHA-256. The model
# file is saved as model.safetensors.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=dc7cdfe2ee4154fa7e30f5b51ca41bfa40174e68
BASE="https://huggingface.co/Qwen/Qwen3.5-0.8B-Base/resolve/$REV"
DIR=.lake/qwen35
mkdir -p "$DIR"
fetch() {
  local name=$1 remote=$2 sum=$3
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$remote"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json config.json b90b86f35c8e6925ef74ee04d0e758f0a845c83a42089ad82bbaa948de9b4204
fetch tokenizer.json tokenizer.json fe000e3ed39ed12b8d2481d527d44f93c65d37e87645d2dcc80d1bf9d50d2927
fetch model.safetensors model.safetensors-00001-of-00001.safetensors c2b1e5a17d9c1e27685d92ed9b382911ebb99955ecd89052d1721241adfbab6c
