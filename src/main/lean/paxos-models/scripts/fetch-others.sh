#!/usr/bin/env bash
# Models that run in Python (scripts/writer.py and scripts/decider.py), each at a pinned revision, into .lake/models. Needs huggingface_hub.
#
#   scripts/fetch-others.sh LFM2.5-230M LFM2.5-350M LFM2.5-1.2B Laya Laya-typed-decisions
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .lake/models
for m in "$@"; do
  case "$m" in
    LFM2.5-230M) repo=LiquidAI/LFM2.5-230M rev=40cb2ad3b3044d5a41eee083a6103c8b523afa45 ;;
    LFM2.5-350M) repo=LiquidAI/LFM2.5-350M rev=9921cd4d82c0e3986887aa4b376f9446729ef8a3 ;;
    LFM2.5-1.2B) repo=LiquidAI/LFM2.5-1.2B-Instruct rev=b9d816ab510f9a28dca37cb182e9da8b0226e13c ;;
    Laya) repo=convaiinnovations/laya rev=ed6524f5ce8961e6b8dbd25004fa9b8ac8e80ec5 ;;
    Laya-typed-decisions) repo=convaiinnovations/laya-typed-decisions rev=4d97aac55f30519d9a992818523e81cd33eedc94 ;;
    *) echo "no model $m" >&2; exit 2 ;;
  esac
  "${PYTHON:-python3}" - "$repo" "$rev" ".lake/models/$m" <<'P'
import sys
from huggingface_hub import snapshot_download
keep = ["encoder/*", "tokenizer/*", "rl_agent_config.json", "model.safetensors"] if "laya" in sys.argv[1] else ["*.json", "*.jinja", "*.safetensors"]
snapshot_download(sys.argv[1], revision=sys.argv[2], local_dir=sys.argv[3], allow_patterns=keep)
P
done
