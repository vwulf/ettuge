#!/usr/bin/env bash
# Download MLX's 4-bit copy of Qwen3.6-35B-A3B (Hugging Face mlx-community/Qwen3.6-35B-A3B-4bit,
# Apache 2.0, 20.4 GB) at a pinned revision into .lake/qwen36-mlx4 and check the files' SHA-256.
# A download that was cut off goes on where it stopped.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=38740b847e4cb78f352aba30aa41c76e08e6eb46
BASE="https://huggingface.co/mlx-community/Qwen3.6-35B-A3B-4bit/resolve/$REV"
DIR=.lake/qwen36-mlx4
mkdir -p "$DIR"
sum() { if command -v sha256sum >/dev/null; then sha256sum -c --quiet -; else shasum -a 256 -c - >/dev/null; fi; }
fetch() {
  local name=$1 want=$2
  if [ ! -f "$DIR/$name" ]; then
    curl -sSfL --retry 8 -C - -o "$DIR/$name.part" "$BASE/$name"
    mv "$DIR/$name.part" "$DIR/$name"
  fi
  echo "$want  $DIR/$name" | sum
  echo "$name: OK"
}
fetch config.json a822a9e48b0aafbe3144ec37d4fb067e178ed96615ce6e4420b3149893cc5767
fetch tokenizer.json 87a7830d63fcf43bf241c3c5242e96e62dd3fdc29224ca26fed8ea333db72de4
fetch model-00001-of-00004.safetensors 09f3e6ecb0b7af6e6a38bc8169a134c821b0924c2679b2bb8f4426ad38d032b8
fetch model-00002-of-00004.safetensors 31dcdb1c49eebdb1505bd14e3cb33f9cf900bd2546b638f2464694ae763a033f
fetch model-00003-of-00004.safetensors 3e66de06a1f03dade16a612a368cfce4a4c9caa4efd7d28185454384082cec03
fetch model-00004-of-00004.safetensors a5d0cf03519c26f8b506df6b0ba60526e5c08c8cea22d0c21ce92950e58a5422
