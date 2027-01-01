#!/usr/bin/env bash
# Download what the experiment needs into .lake/retrieval, each file at a pinned revision with its SHA-256 checked:
#
#   scripts/fetch.sh questions      SQuAD v1.1's validation set, and the pages of this site on the day of the first run
#   scripts/fetch.sh 135M           SmolLM2-135M-Instruct (Hugging Face, Apache 2.0), 269 MB; also 360M (724 MB) and
#                                   1.7B (3.4 GB)
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=.lake/retrieval
mkdir -p "$DIR"
sum() { if command -v sha256sum >/dev/null; then sha256sum -c --quiet -; else shasum -a 256 -c - >/dev/null; fi; }
fetch() { # URL SHA FILE
  if [ ! -f "$3" ] || ! echo "$2  $3" | sum 2>/dev/null; then
    curl -sSfL --retry 8 --retry-delay 15 --retry-all-errors -o "$3" "$1"
  fi
  echo "$2  $3" | sum
  echo "$3: OK"
}
model() { # SIZE REVISION CONFIG_SHA WEIGHTS_SHA
  local base="https://huggingface.co/HuggingFaceTB/SmolLM2-$1-Instruct/resolve/$2"
  mkdir -p "$DIR/$1"
  fetch "$base/config.json" "$3" "$DIR/$1/config.json"
  fetch "$base/tokenizer.json" 9ca9acddb6525a194ec8ac7a87f24fbba7232a9a15ffa1af0c1224fcd888e47c "$DIR/$1/tokenizer.json"
  fetch "$base/model.safetensors" "$4" "$DIR/$1/model.safetensors"
}
case "${1:-}" in
  questions)
    fetch https://raw.githubusercontent.com/rajpurkar/SQuAD-explorer/master/dataset/dev-v1.1.json \
      95aa6a52d5d6a735563366753ca50492a658031da74f301ac5238b03966972c9 "$DIR/squad.json"
    # The questions are about these pages as they were.
    PAGES=2f4e2f3bbef9d86640b537bd080e723c6379fca9
    git cat-file -e "$PAGES^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$PAGES"
    mkdir -p "$DIR/pages"
    git -C "$(git rev-parse --show-toplevel)" archive "$PAGES" src/main/md/pl src/main/md/kannada/eke src/main/md/deep-dives/textbooks \
      | tar -x -C "$DIR/pages" --strip-components 3
    echo "$DIR/pages: OK" ;;
  135M) model 135M 12fd25f77366fa6b3b4b768ec3050bf629380bac \
      8eb740e8bbe4cff95ea7b4588d17a2432deb16e8075bc5828ff7ba9be94d982a \
      5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c ;;
  360M) model 360M a10cc1512eabd3dde888204e902eca88bddb4951 \
      224f72354f10d617a359cc82ad15a3c96e866b9b2ffadb81997eeea9e88e22ee \
      e6bffe7435d7ddc10fd3b9a9efd429dafbacb1cb17015fb5562664e7532bf86e ;;
  1.7B) model 1.7B 31b70e2e869a7173562077fd711b654946d38674 \
      994f50b16abb4ae00880baefe03c10260b5bd608d2bf586f7056ca05a534feea \
      f55217be716b6a997b97b9d8d7eb6fad02e00858f5010ec24f64603c3a98a0e8 ;;
  *) echo "usage: scripts/fetch.sh questions | 135M | 360M | 1.7B" >&2; exit 2 ;;
esac
