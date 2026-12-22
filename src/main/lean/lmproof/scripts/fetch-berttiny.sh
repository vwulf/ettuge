#!/usr/bin/env bash
# Download BERT-Tiny (Hugging Face google/bert_uncased_L-2_H-128_A-2, Apache 2.0:
# Google's 2-layer, 128-wide, 2-head uncased BERT from "Well-Read Students Learn
# Better", with its masked-LM head; 17.6 MB of float32 and the WordPiece
# vocabulary) at a pinned revision into .lake/berttiny and check the files'
# SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=30b0a37ccaaa32f332884b96992754e246e48c5f
BASE="https://huggingface.co/google/bert_uncased_L-2_H-128_A-2/resolve/$REV"
DIR=.lake/berttiny
mkdir -p "$DIR"
fetch() {
  local name=$1 sum=$2
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$BASE/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch config.json 508e1f01aae55d73355cbdd82609be2f43ba5a0d3428837adbe56cf8391f8b39
fetch vocab.txt 07eced375cec144d27c900241f3e339478dec958f92fddbc551f295c992038a3
fetch model.safetensors 7fb69ad9f6866d8983183c930e33828f326470bf6ad8bbb2ad4ed957a92e9414
