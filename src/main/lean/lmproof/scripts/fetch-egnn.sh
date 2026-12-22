#!/usr/bin/env bash
# Download owkin/apholo8-egnn (a VN-EGNN, Sestak et al. 2024: an E(3)-
# equivariant graph network with 8 virtual nodes, 5 layers of 100 features,
# trained to find protein binding sites from Cα coordinates and ESM-2 3B
# embeddings; MIT; 5.4 MB of float32) at a pinned revision into .lake/egnn
# and check the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=aebac723720d6bb6feae715715ea598bd9d1ed13
BASE="https://huggingface.co/owkin/apholo8-egnn/resolve/$REV"
DIR=.lake/egnn
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json 2723a4c1e411e26401dd1d73c111d4ccb7aea96fff4e2364dcbe54606ee75c98
fetch model.safetensors 1a53fb60b2ef83d81f4712d353bc2471c01595d522b5f7e9af4aa9fddb524a0f
