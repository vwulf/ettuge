#!/usr/bin/env bash
# Download yujiepan/deepseek-v3.1-tiny-random (Hugging Face; a DeepSeek-V3.1
# with randomly initialised weights at a tiny size: 2 layers, hidden 8, 4 heads,
# MLA with q rank 32 and kv rank 384, one dense layer then one MoE layer of 32
# experts, top 8 in 4 of 8 groups, one shared expert, YaRN RoPE; 9.9 MB of
# bfloat16; the extra layer 2 is DeepSeek's multi-token-prediction head, which
# neither side runs) at a pinned
# revision into .lake/tinydeepseek and check the files' SHA-256. No trained
# MLA checkpoint this small exists in the stock Hugging Face format, so the
# check is of the architecture, not of a trained model. The tokenizer is
# fetched only for the fixture script. (yujiepan/deepseek-v3-tiny-random was
# the first pick: its router bias is all NaN, so its routing is undefined.)
set -euo pipefail
cd "$(dirname "$0")/.."
REV=d3186cba82fd4af2da91374fb717ce3de443a6d9
BASE="https://huggingface.co/yujiepan/deepseek-v3.1-tiny-random/resolve/$REV"
DIR=.lake/tinydeepseek
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 3 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json 45a22f508430e06d03449223cf7702330d10073046eb0d943b79041ca25c2868
fetch tokenizer.json a59031bae85a334b70c9f91582c76b3b11a9c7f7500c62a820f3f9433f92e877
fetch model.safetensors 5d0260eb708d0e3cd43e4b374eb0df160a0032948f72bbec48782bd7aae59e1e
