#!/usr/bin/env bash
# Download Mamba-130M (Hugging Face state-spaces/mamba-130m-hf, Apache 2.0 as
# state-spaces/mamba-130m: the original Mamba, 24 layers, 768 wide, state 16,
# trained on the Pile; GPT-NeoX's tokenizer; 517 MB of float32) at a pinned
# revision into .lake/mamba130m and check the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=1e76775f628fbf1350fbe4dbb3d971ba64af25a1
BASE="https://huggingface.co/state-spaces/mamba-130m-hf/resolve/$REV"
DIR=.lake/mamba130m
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json 784825b6b6cdde47a1602278db0e66d6764169af4a8e662404701bc636a2686a
fetch tokenizer.json b074ad869d4f45d1265ca5c9814f78604f3d7e187acc063b15dd232b27585fcf
fetch model.safetensors 1a5ed29c492ef4d485df3b7c2c8109771696589855b2162ad1ba618b6067cbea
