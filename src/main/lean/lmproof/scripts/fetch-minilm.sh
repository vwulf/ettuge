#!/usr/bin/env bash
# Download the three models that LMProof.MiniLM runs, at pinned revisions, into
# .lake/minilm, .lake/minilm-rerank and .lake/minilm-squad2, and check the files' SHA-256.
# All are on Hugging Face: two of 91 MB, Apache 2.0, and one of 133 MB, CC BY 4.0.
set -euo pipefail
cd "$(dirname "$0")/.."
fetch() {
  local base=$1 dir=$2 name=$3 sum=$4
  mkdir -p "$dir"
  if [ ! -f "$dir/$name" ] || ! echo "$sum  $dir/$name" | sha256sum -c --quiet - 2>/dev/null; then
    curl -sSfL --retry 5 --retry-delay 20 -o "$dir/$name" "https://huggingface.co/$base/$name"
  fi
  echo "$sum  $dir/$name" | sha256sum -c -
}
fetch sentence-transformers/all-MiniLM-L6-v2/resolve/1110a243fdf4706b3f48f1d95db1a4f5529b4d41 .lake/minilm config.json 953f9c0d463486b10a6871cc2fd59f223b2c70184f49815e7efbcab5d8908b41
fetch sentence-transformers/all-MiniLM-L6-v2/resolve/1110a243fdf4706b3f48f1d95db1a4f5529b4d41 .lake/minilm tokenizer.json be50c3628f2bf5bb5e3a7f17b1f74611b2561a3a27eeab05e5aa30f411572037
fetch sentence-transformers/all-MiniLM-L6-v2/resolve/1110a243fdf4706b3f48f1d95db1a4f5529b4d41 .lake/minilm model.safetensors 53aa51172d142c89d9012cce15ae4d6cc0ca6895895114379cacb4fab128d9db
fetch cross-encoder/ms-marco-MiniLM-L6-v2/resolve/233902d25c440f23af6f7d6e94d2946bac0bee0a .lake/minilm-rerank config.json 380e02c93f431831be65d99a4e7e5f67c133985bf2e77d9d4eba46847190bacc
fetch cross-encoder/ms-marco-MiniLM-L6-v2/resolve/233902d25c440f23af6f7d6e94d2946bac0bee0a .lake/minilm-rerank tokenizer.json d241a60d5e8f04cc1b2b3e9ef7a4921b27bf526d9f6050ab90f9267a1f9e5c66
fetch cross-encoder/ms-marco-MiniLM-L6-v2/resolve/233902d25c440f23af6f7d6e94d2946bac0bee0a .lake/minilm-rerank model.safetensors 821d1aa69520101d6e0737f78a042ae25b19e5cb9160701909d10434f4aeb0ae
fetch deepset/minilm-uncased-squad2/resolve/934656cdda79824eabf503ed56e15c01ddbdbe3f .lake/minilm-squad2 config.json 688d980e03e028843d378fb3bf9919dc4b677b24e2a6ef37c97815d5c056151b
fetch deepset/minilm-uncased-squad2/resolve/934656cdda79824eabf503ed56e15c01ddbdbe3f .lake/minilm-squad2 vocab.txt 07eced375cec144d27c900241f3e339478dec958f92fddbc551f295c992038a3
fetch deepset/minilm-uncased-squad2/resolve/934656cdda79824eabf503ed56e15c01ddbdbe3f .lake/minilm-squad2 model.safetensors 240478c7251d5e55be35feb47177054b960259b9328af662ea3cee87ce9755a6
