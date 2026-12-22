#!/usr/bin/env bash
# Download TinyCLIP (Hugging Face wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M, MIT:
# Microsoft's TinyCLIP, distilled from OpenAI's CLIP on YFCC-15M; a 10-layer,
# 256-wide ViT-B/16-style image tower and a 3-layer, 256-wide text tower,
# 512-wide joint space; 93.8 MB of float32) at a pinned revision into
# .lake/tinyclip and check the files' SHA-256. Also the two test pictures the
# fixture was made from, from the copy transformers' own tests use
# (hf-internal-testing/fixtures_image_utils; its PROVENANCE.md gives the
# licences): a puppy (picsum.photos id 237, Unsplash licence) and a car
# (ybelkada/segment-anything, Apache 2.0).
set -euo pipefail
cd "$(dirname "$0")/.."
REV=a2a8c6eaa2549ad66eb7c31b85022bf58273a26c
BASE="https://huggingface.co/wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M/resolve/$REV"
IMG="https://huggingface.co/datasets/hf-internal-testing/fixtures_image_utils/resolve/4539dd3e9faa39d54e606b4c875f85c7561f5423"
DIR=.lake/tinyclip
mkdir -p "$DIR"
fetch() {
  local url=$1 name=$2 sum=$3
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$url/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch "$BASE" config.json c586d856dbd5589b67525db9e791ee0917402405672c7773aead373efb7d7bca
fetch "$BASE" preprocessor_config.json 910e70b3956ac9879ebc90b22fb3bc8a75b6a0677814500101a4c072bd7857bd
fetch "$BASE" tokenizer.json b556ac8c99757ffb677208af34bc8c6721572114111a6e0aaf5fa69ff0b8d842
fetch "$BASE" model.safetensors 9339ee3d736344d0ddcaa6c03edc9f89688f08caaea5401220885233da726fcc
fetch "$IMG" picsum_237_400x300.jpg 767997309fab65a354dbfcdd653e3fcf04f0bb0903a28c1d8751328deb5327ee
fetch "$IMG" car.png c6ae6440e3862dd9768cd9f7098b783ac980629dd7bc1fe69c10b39fca5a84cd
