#!/usr/bin/env bash
# Download models, each at a pinned revision with its SHA-256 checked, and put links to them in .lake/models:
#
#   scripts/fetch.sh SmolLM2-135M SmolLM2-360M SmolLM2-1.7B Qwen3-0.6B Qwen3-1.7B Qwen3-4B      7.9 GB in all
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .lake/models
for m in "$@"; do
  case "$m" in
    SmolLM2-*) ../retrieval-test/scripts/fetch.sh "${m#SmolLM2-}"; dir=../../../retrieval-test/.lake/retrieval/${m#SmolLM2-} ;;
    Qwen3-*) ../lmproof-mlx/scripts/fetch-qwen3.sh "${m#Qwen3-}"; dir=../../../lmproof-mlx/.lake/qwen3/${m#Qwen3-} ;;
    *) echo "no model $m" >&2; exit 2 ;;
  esac
  ln -sfn "$dir" ".lake/models/$m"
done
