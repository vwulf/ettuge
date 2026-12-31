#!/usr/bin/env bash
# Download MLX's 4-bit copy of OLMoE-1B-7B-0125 (Hugging Face mlx-community/OLMoE-1B-7B-0125-4bit,
# Apache 2.0, 3.9 GB) at a pinned revision into .lake/olmoe-mlx4 and check the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=23511b9407e0d69bebdcb091ef5353a59f464a99
BASE="https://huggingface.co/mlx-community/OLMoE-1B-7B-0125-4bit/resolve/$REV"
DIR=.lake/olmoe-mlx4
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
fetch config.json 70a9e612d081921d4aea864150c73f544c195167513e95cf257c8dfd18ee724d
fetch model.safetensors 48bcb84cd35c6ff273d0c2028319448d1ab9296a92710164276e8551059895a7
