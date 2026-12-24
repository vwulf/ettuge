#!/usr/bin/env bash
# Download TAMEV-Micro (Hugging Face Tamkimd/tamev-micro-minilm, Apache 2.0: a
# decision model that scores a list of options against a context, a MiniLM-L6
# encoder with a bilinear pointer head; 91 MB of float32) at a pinned revision
# into .lake/tamev, with its tokenizer and the config of its backbone
# (sentence-transformers/all-MiniLM-L6-v2, Apache 2.0, also pinned), and check
# the files' SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=c1b95679390911748aad57f634bed70e5f87a084
BASE="https://huggingface.co/Tamkimd/tamev-micro-minilm/resolve/$REV"
BACKBONE="https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/resolve/1110a243fdf4706b3f48f1d95db1a4f5529b4d41"
DIR=.lake/tamev
mkdir -p "$DIR"
fetch() {
  local url=$1 name=$2 sum=$3
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$url"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch "$BASE/config.json" config.json cbd3c2c982c02cff3801c81cc84978f93cf757845aa918a10969d1e7b0f884d4
fetch "$BACKBONE/config.json" backbone-config.json 953f9c0d463486b10a6871cc2fd59f223b2c70184f49815e7efbcab5d8908b41
fetch "$BASE/tokenizer.json" tokenizer.json da0e79933b9ed51798a3ae27893d3c5fa4a201126cef75586296df9b4d2c62a0
fetch "$BASE/model.safetensors" model.safetensors c7a8a1270e5abbc0e9b7415abfbfaa8fdabe2ae74bdb19ceccf0e4856c901a66
