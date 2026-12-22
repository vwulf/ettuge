#!/usr/bin/env bash
# Download TinyMixtral-4x248M-MoE (Hugging Face Isotonic/TinyMixtral-4x248M-MoE,
# Apache 2.0: a Mixtral with 4 experts, top-2 routing, 12 layers; config and
# 2.8 GB of float32 weights) at a pinned revision into .lake/tinymixtral and
# check the files' SHA-256. The tokenizer is fetched only for the fixture script.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=1e3516176a6279ce93923060fcad848dc043af79
BASE="https://huggingface.co/Isotonic/TinyMixtral-4x248M-MoE/resolve/$REV"
DIR=.lake/tinymixtral
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 3 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json 0bee33074cf01800335217b2d75a8bbf85b52298435d90f4133f6a0d43f83932
fetch tokenizer.json b0fa9ac9c95f5e2abba10c7d723866b1050e6003d451cfe041e79ab535c03b12
fetch model-00001-of-00001.safetensors 4a4eb4b724ba2c8e706ee7f0d2c8f7667be745e035acbdac3407f5041d8eae15
