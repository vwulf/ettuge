#!/usr/bin/env bash
# Download Qwen3 (Apache 2.0) with 4-bit weights, as MLX's community publishes it, at a pinned revision with SHA-256 checked:
#
#   scripts/fetch-qwen3.sh 0.6B     335 MB, into .lake/qwen3/0.6B; also 1.7B (968 MB) and 4B (2.3 GB)
set -euo pipefail
cd "$(dirname "$0")/.."
sum() { if command -v sha256sum >/dev/null; then sha256sum -c --quiet -; else shasum -a 256 -c - >/dev/null; fi; }
fetch() { # URL SHA FILE
  if [ ! -f "$3" ] || ! echo "$2  $3" | sum 2>/dev/null; then
    curl -sSfL --retry 8 --retry-delay 15 --retry-all-errors -o "$3" "$1"
  fi
  echo "$2  $3" | sum
  echo "$3: OK"
}
model() { # SIZE REVISION CONFIG_SHA WEIGHTS_SHA
  local base="https://huggingface.co/mlx-community/Qwen3-$1-4bit/resolve/$2" dir=".lake/qwen3/$1"
  mkdir -p "$dir"
  fetch "$base/config.json" "$3" "$dir/config.json"
  fetch "$base/tokenizer.json" aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4 "$dir/tokenizer.json"
  fetch "$base/model.safetensors" "$4" "$dir/model.safetensors"
}
case "${1:-}" in
  0.6B) model 0.6B 73e3e38d981303bc594367cd910ea6eb48349da8 \
      15d3ac26c043ae477273ed5802ee0f0b33bb14f18c9d3dd70910c02d906e3f1f \
      392e8d466d56100ada00eb82031fb854297fc9e389b7d303eba3af114e87bce2 ;;
  1.7B) model 1.7B 3b1b1768f8f8cf8351c712464f906e86c2b8269e \
      507a6701220524eb8b283425bf0856a9ae4f21f4052e563896ddd668994b1dc7 \
      0e86d9677e519323849eac1bc272caae88567a481ff188c431f70be543d9995f ;;
  4B) model 4B 4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25 \
      b5efdcf3b0035a3638e7228dad4d85f5c4a23f156eb7cdb0b44c8366a5d34d9b \
      e240c0bdc0ebb0681bf0da0f98d9719fd6ebe269a3633f81542c13e81345651d ;;
  *) echo "usage: scripts/fetch-qwen3.sh 0.6B | 1.7B | 4B" >&2; exit 2 ;;
esac
