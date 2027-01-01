#!/usr/bin/env bash
# One round of practice on a rented GPU, from an empty machine to the final answers.
#
#   RUN=first pod.sh        on a Runpod pod with a network volume at /workspace
#
# It never judges anything: answers go to $OUT/outbox on the volume, and the workflow
# holes-judge.yml, on another machine, puts verdicts in $OUT/inbox. Every finished step leaves its
# file on the volume, so a new pod with the same RUN goes on where the last one stopped.
# Whatever happens, the pod removes itself at the end, or after HOURS.
set -euo pipefail

RUN=${RUN:?a name for the run}
HOURS=${HOURS:-5}            # The machine is given up after this long, finished or not.
ARMS=${ARMS:-own removed}    # own: proofs it found itself. removed: also the cut proofs of problems it missed.
TRIES=${TRIES:-4}            # practice tries for each problem and view
SCORED_TRIES=${SCORED_TRIES:-4}
FROM=${FROM:-}               # Where to go on from: RUN/ARM of the earlier rounds, in order, such as "first/own".
PER_THEOREM=${PER_THEOREM:-3}
PRACTICE=${PRACTICE:-own}    # own: problems from our packages. mathlib: from Mathlib, which `holes find` does not cover.
MOST=${MOST:-3000}           # practice problems at most
# TEST_ONLY trains nothing: each model answers the held-out Mathlib problems, and the pod ends. A model is
# "base" or its rounds joined by +, such as TEST_ONLY="base first/own+second/own".
TEST_ONLY=${TEST_ONLY:-}
MODEL=${MODEL:-Qwen/Qwen3.5-4B-Base}
REV=${REV:-1001bb4d826a52d1f399e183466143f4da7b741b}
CUT_AT=db271cb1737c2ae448dd3aabefa4f4fed9201bc3
MATHLIB_AT=fc4f59e577feb1a4956671bc04ac18aaaf8cd842   # v4.36.0
KEEP=${KEEP:-}               # Set to keep the pod at the end (it then goes on costing money).

here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
OUT=/workspace/holes-train/$RUN
FAST=/root/holes-train       # The container's own disk: quick, and lost with the pod.
mkdir -p "$OUT"/{outbox,inbox,logs} "$FAST"
# Runpod's image puts these caches on the volume, which is slow with small files, and small.
export UV_CACHE_DIR=$FAST/uv-cache HF_HOME=$FAST/hf-home
exec > >(tee -a "$OUT/logs/pod.log") 2>&1

give_up_pod() {
  [ -n "$KEEP" ] && { echo "KEEP is set: the pod stays, and goes on costing money"; return 0; }
  [ -n "${RUNPOD_POD_ID:-}" ] || return 0
  echo "removing pod $RUNPOD_POD_ID"
  sync
  for _ in 1 2 3 4 5; do
    runpodctl pod delete "$RUNPOD_POD_ID" && return 0
    # Stopping also ends the charge for the GPU, and is what Runpod's guide shows from inside a pod.
    runpodctl pod stop "$RUNPOD_POD_ID" && return 0
    sleep 20
  done
  echo "COULD NOT REMOVE THE POD: remove it in the console" | tee "$OUT/outbox/pod-still-running"
}
finish() {
  code=$?
  # The clock below is no longer needed, unless it is what ended this.
  pkill -P "$clock" sleep || true
  echo "{\"step\":\"end\",\"code\":$code,\"at\":$(date +%s)}" >> "$OUT/times.jsonl"
  give_up_pod
}
( sleep "$(python3 -c "print(int($HOURS * 3600))")" && { echo "out of time after $HOURS h"; give_up_pod; } ) &
clock=$!
trap finish EXIT

now() { date +%s; }
# step NAME FILE COMMAND…: skipped if FILE is there already.
step() {
  local name=$1 file=$2 t; shift 2
  [ -e "$file" ] && { echo "== $name: done before"; return 0; }
  echo "== $name"; t=$(now)
  "$@" 2>&1 | tee "$OUT/logs/$name.log"
  [ -e "$file" ] || { echo "$name left no $file"; exit 1; }
  echo "{\"step\":\"$name\",\"seconds\":$(($(now) - t)),\"at\":$(now)}" >> "$OUT/times.jsonl"
}

echo "{\"step\":\"start\",\"at\":$(now),\"gpu\":\"$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)\",\"commit\":\"$(git -C "$repo" rev-parse HEAD)\"}" >> "$OUT/times.jsonl"

setup() {
  command -v uv || pip install -q uv
  uv venv -q --python 3.12 "$FAST/venv"
  VIRTUAL_ENV=$FAST/venv uv pip install -q -r "$here/requirements.txt"
  [ -d "$FAST/cut" ] || {
    git -C "$repo" fetch -q --depth 1 origin $CUT_AT
    git -C "$repo" worktree add -q --detach "$FAST/cut" $CUT_AT
  }
  # The text of Mathlib's files is enough here: nothing is built on this machine.
  [ "$PRACTICE" != mathlib ] && [ -z "$TEST_ONLY" ] || {
    git init -q "$FAST/cut/src/main/lean/mathlib"
    git -C "$FAST/cut/src/main/lean/mathlib" fetch -q --depth 1 https://github.com/leanprover-community/mathlib4 $MATHLIB_AT
    git -C "$FAST/cut/src/main/lean/mathlib" checkout -q FETCH_HEAD
  }
  "$FAST/venv/bin/hf" download "$MODEL" --revision "$REV" --local-dir "$FAST/base" > /dev/null
  touch "$FAST/ready"
}
step setup "$FAST/ready" setup
export PATH=$FAST/venv/bin:$PATH TRITON_CACHE_AUTOTUNING=1

adapter() { echo "/workspace/holes-train/${1%/*}/${1#*/}.adapter"; }

if [ -n "$TEST_ONLY" ]; then
  for m in $TEST_ONLY; do
    name=${m##*+}; name=${name/\//-}; model=$FAST/base file=$OUT/outbox/test-$name.jsonl.gz
    [ -e "$file" ] && continue
    if [ "$m" != base ]; then
      model=$FAST/$name adapters=()
      for f in ${m//+/ }; do adapters+=("$(adapter "$f")"); done
      step "merge-$name" "$model/config.json" python "$here/merge.py" --model "$FAST/base" --out "$model" "${adapters[@]}"
    fi
    # The same --round for all, so that they get the same seeds.
    step "test-$name" "$file" python "$here/ask.py" --model "$model" --name "$name" --problems "$here/../data/mathlib-test.jsonl.gz" \
      --found "$here/../data/found.jsonl.gz" --root "$FAST/cut/src/main/lean" --batch "scored:file:$SCORED_TRIES" --out "$file"
    [ "$m" = base ] || rm -r "$model"
  done
  echo "all done"; exit 0
fi

# A later round starts from the model of the earlier ones, made again from their adapters.
start=$FAST/base name=base round=0 earlier=() adapters=()
for f in $FROM; do
  adapters+=("$(adapter "$f")")
  earlier=(--earlier "/workspace/holes-train/${f%/*}/${f#*/}.examples.jsonl.gz" "${earlier[@]}")   # the latest first
  name=${f/\//-} round=$((round + 1))
done
[ -z "$FROM" ] || { start=$FAST/$name; step merge "$start/config.json" python "$here/merge.py" --model "$FAST/base" --out "$start" "${adapters[@]}"; }

common=(--problems "$here/../data/problems.jsonl.gz" --found "$here/../data/found.jsonl.gz"
        --root "$FAST/cut/src/main/lean" --per-theorem "$PER_THEOREM" --round "$round" --most "$MOST")
case $PRACTICE in
  own) practice=(--batch "practice:file:$TRIES" --batch "practice:both:$TRIES") ;;
  mathlib) common+=(--practice "$here/../data/mathlib.jsonl.gz"); practice=(--batch "practice:file:$TRIES") ;;
  *) echo "PRACTICE is own or mathlib"; exit 1 ;;
esac

# 1. The model as it is: the held-out problems, for the score before, and practice.
step ask-before "$OUT/outbox/before.jsonl.gz" python "$here/ask.py" --model "$start" --name "$name" "${common[@]}" \
  --batch "scored:file:$SCORED_TRIES" --batch "scored:both:$SCORED_TRIES" "${practice[@]}" \
  --out "$OUT/outbox/before.jsonl.gz"

# 2. The other machine says which proofs are right.
wait_for() { until [ -e "$1" ]; do sleep 10; done; }
step judged "$OUT/inbox/before.jsonl.gz" wait_for "$OUT/inbox/before.jsonl.gz"

# 3 and 4. Learn from the right ones, then answer the held-out problems again. The adapter is small
# and goes on the volume. The merged model is large and can be made again, so it does not.
for arm in $ARMS; do
  extra=(); [ "$arm" = removed ] && extra=(--removed)
  step "pick-$arm" "$OUT/$arm.examples.jsonl.gz" python "$here/pick.py" "${common[@]}" "${extra[@]}" "${earlier[@]}" \
    --answers "$OUT/outbox/before.jsonl.gz" --verdicts "$OUT/inbox/before.jsonl.gz" --out "$OUT/$arm.examples.jsonl.gz"
  [ -e "$OUT/outbox/after-$arm.jsonl.gz" ] && continue
  step "learn-$arm" "$FAST/$RUN-$arm/config.json" python "$here/learn.py" --model "$start" \
    --examples "$OUT/$arm.examples.jsonl.gz" --adapter "$OUT/$arm.adapter" --merged "$FAST/$RUN-$arm"
  step "ask-after-$arm" "$OUT/outbox/after-$arm.jsonl.gz" python "$here/ask.py" --model "$FAST/$RUN-$arm" --name "${FROM:+$RUN-}$arm" \
    "${common[@]}" --batch "scored:file:$SCORED_TRIES" --batch "scored:both:$SCORED_TRIES" --out "$OUT/outbox/after-$arm.jsonl.gz"
done
echo "all done"
