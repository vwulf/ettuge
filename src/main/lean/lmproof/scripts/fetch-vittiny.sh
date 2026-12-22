#!/usr/bin/env bash
# Download ViT-Tiny (Hugging Face WinKawaks/vit-tiny-patch16-224, Apache 2.0:
# timm's ViT-Ti/16 at 224 px, trained on ImageNet-21k and fine-tuned on
# ImageNet-1k, converted to ViTForImageClassification; 12 layers, 192 wide,
# 3 heads; 22.9 MB of float32) at a pinned revision into .lake/vittiny and check
# the files' SHA-256. Also the test photo the fixture was made from (a puppy,
# picsum.photos id 237 under the Unsplash licence, as mirrored for
# transformers' own tests in hf-internal-testing/fixtures_image_utils).
set -euo pipefail
cd "$(dirname "$0")/.."
REV=77d1485af66b34d4ed0fe95dbb0c60c7496f950b
BASE="https://huggingface.co/WinKawaks/vit-tiny-patch16-224/resolve/$REV"
IMG="https://huggingface.co/datasets/hf-internal-testing/fixtures_image_utils/resolve/4539dd3e9faa39d54e606b4c875f85c7561f5423"
DIR=.lake/vittiny
mkdir -p "$DIR"
fetch() {
  local url=$1 name=$2 sum=$3
  if [ ! -f "$DIR/$name" ] || ! echo "$sum  $DIR/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$DIR/$name" "$url/$name"
  fi
  echo "$sum  $DIR/$name" | sha256sum -c -
}
fetch "$BASE" config.json 7e5aeb1add0a832153071a858bb18145cafb809e54e7fea4e5dc1183c82078f5
fetch "$BASE" model.safetensors a9146f3ee7cf6de399190132627e4aef1aeddd13692f5b333f24629dd36c37b0
fetch "$IMG" picsum_237_400x300.jpg 767997309fab65a354dbfcdd653e3fcf04f0bb0903a28c1d8751328deb5327ee
