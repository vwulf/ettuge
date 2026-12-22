#!/usr/bin/env bash
# Download the first block of ESMFold's folding trunk (biohub/esmfold_v1,
# formerly facebook/esmfold_v1, MIT; Lin et al. 2023): an Evoformer-style
# block on a single sequence, 1024-wide sequence state and 128-wide pair
# state, 80 float32 tensors, 57 MB. The checkpoint is one 8.4 GB PyTorch
# zip, so this reads only the block's byte ranges (scripts/
# esmfold-block0.ranges: offset and length of each tensor's stored data, in
# the order of scripts/esmfold-block0.json) and writes them after that
# header as .lake/esmfold/block0.safetensors, then checks its SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
REV=75a3841ee059df2bf4d56688166c8fb459ddd97a
URL="https://huggingface.co/biohub/esmfold_v1/resolve/$REV/pytorch_model.bin"
SUM=05f6e1912bdf437ac7e969f7ea98ccc4cf04f34f1dcbada5b23fb3815d30ba03
DIR=.lake/esmfold
OUT=$DIR/block0.safetensors
mkdir -p "$DIR"
if [ -f "$OUT" ] && echo "$SUM  $OUT" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$OUT: OK"; exit 0
fi
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
n=$(stat -c %s scripts/esmfold-block0.json)
# The safetensors prefix: the header's length, 8 bytes little-endian.
printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x\\x00\\x00\\x00\\x00' $((n & 255)) $((n >> 8 & 255)) $((n >> 16 & 255)) $((n >> 24 & 255)))" > "$TMP/out"
cat scripts/esmfold-block0.json >> "$TMP/out"
while read -r off len; do
  curl -sSfL --retry 5 --retry-delay 20 -r "$off-$((off + len - 1))" -o "$TMP/part" "$URL"
  [ "$(stat -c %s "$TMP/part")" = "$len" ] || { echo "short read at $off" >&2; exit 1; }
  cat "$TMP/part" >> "$TMP/out"
done < scripts/esmfold-block0.ranges
mv "$TMP/out" "$OUT"
echo "$SUM  $OUT" | sha256sum -c -
