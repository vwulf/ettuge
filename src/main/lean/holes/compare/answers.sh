#!/usr/bin/env bash
# Puts the answers to one set, minif2f or holes, in ./answers: a run's, from the Runpod volume, or the trial's.
set -euo pipefail
mkdir -p answers
case ${GITHUB_REF_NAME:-} in
  */judge-*)
    run=${GITHUB_REF_NAME##*/judge-}; only=${run#*.}; run=${run%%.*}   # judge-RUN, or judge-RUN.minif2f and the like for one set or model
    case $only in "$1"*) ;; *) only=$1 ;; esac
    dc=$(echo "$DATACENTER" | tr '[:upper:]' '[:lower:]')
    aws s3 cp --only-show-errors --recursive --endpoint-url "https://s3api-$dc.runpod.io" --region "$DATACENTER" \
      --exclude "*" --include "$only-*.jsonl.gz" "s3://$VOLUME/holes-train/$run/outbox/" answers/
    # The holes were put to plain Qwen and to our trained models in the training runs.
    [ "$1" != holes ] || for f in first/inbox/before second/inbox/after-own third/inbox/after-own; do
      aws s3 cp --only-show-errors --endpoint-url "https://s3api-$dc.runpod.io" --region "$DATACENTER" \
        "s3://$VOLUME/holes-train/$f.jsonl.gz" "earlier/${f//\//-}.jsonl.gz"
    done ;;
  *)
    mkdir -p trial; CUT=${CUT:-}
    [ -n "$CUT" ] || { mkdir -p cut; git fetch -q --depth 1 origin db271cb1737c2ae448dd3aabefa4f4fed9201bc3; git archive FETCH_HEAD src/main/lean | tar x -C cut; CUT=cut/src/main/lean; }
    python3 "$(dirname "$0")/trial.py" make trial "$CUT"; cp "trial/$1.jsonl.gz" answers/ ;;
esac
ls -la answers; [ -n "$(ls answers)" ]
