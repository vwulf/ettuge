#!/usr/bin/env bash
# Pythagoras-Prover 4B beside plain Qwen3.5 4B and our two trained ones, on a rented GPU. Trains nothing, judges nothing.
#
#   RUN=compare HOURS=5 pod.sh        on a Runpod pod with the network volume of the training runs at /workspace
#
# Every batch of answers goes to $OUT/outbox on the volume when it is done, the ones that matter most first, so a run
# that reaches HOURS has still answered whole rounds of 8 tries. The pod removes itself at the end, or after HOURS.
set -euo pipefail
RUN=${RUN:?a name for the run} HOURS=${HOURS:-5} KEEP=${KEEP:-}
QWEN=Qwen/Qwen3.5-4B-Base QWEN_REV=1001bb4d826a52d1f399e183466143f4da7b741b
PYTH=Pythagoras-LM/Pythagoras-Prover-4B PYTH_REV=${PYTH_REV:?the commit of the model}
CUT_AT=db271cb1737c2ae448dd3aabefa4f4fed9201bc3
here=$(cd "$(dirname "$0")" && pwd); repo=$(git -C "$here" rev-parse --show-toplevel)
VOL=${VOL:-/workspace/holes-train} FAST=${FAST:-/root/holes-train}; OUT=$VOL/$RUN
mkdir -p "$OUT"/{outbox,logs} "$FAST"
export UV_CACHE_DIR=$FAST/uv-cache HF_HOME=$FAST/hf-home TRITON_CACHE_AUTOTUNING=1
exec > >(tee -a "$OUT/logs/pod.log") 2>&1

give_up_pod() {
  [ -n "$KEEP" ] && { echo "KEEP is set: the pod stays, and goes on costing money"; return 0; }
  [ -n "${RUNPOD_POD_ID:-}" ] || return 0
  sync
  for _ in 1 2 3 4 5; do
    runpodctl pod delete "$RUNPOD_POD_ID" && return 0
    runpodctl pod stop "$RUNPOD_POD_ID" && return 0
    sleep 20
  done
  echo "COULD NOT REMOVE THE POD: remove it in the console" | tee "$OUT/outbox/pod-still-running"
}
began=$(date +%s)
finish() { code=$?; pkill -P "$clock" sleep || true; echo "{\"step\":\"end\",\"code\":$code,\"at\":$(date +%s)}" >> "$OUT/times.jsonl"; give_up_pod; }
( sleep "$(python3 -c "print(int($HOURS * 3600))")" && { echo "out of time after $HOURS h"; give_up_pod; } ) &
clock=$!
trap finish EXIT
echo "{\"step\":\"start\",\"at\":$began,\"gpu\":\"$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)\",\"commit\":\"$(git -C "$repo" rev-parse HEAD)\"}" >> "$OUT/times.jsonl"

if [ ! -e "$FAST/ready" ]; then
  command -v uv || pip install -q uv
  uv venv -q --python 3.12 "$FAST/venv"
  VIRTUAL_ENV=$FAST/venv uv pip install -q -r "$here/../train/requirements.txt"
  git -C "$repo" fetch -q --depth 1 origin $CUT_AT
  git -C "$repo" worktree add -q --detach "$FAST/cut" $CUT_AT
  "$FAST/venv/bin/hf" download $QWEN --revision $QWEN_REV --local-dir "$FAST/base" > /dev/null
  "$FAST/venv/bin/hf" download $PYTH --revision "$PYTH_REV" --local-dir "$FAST/pythagoras" > /dev/null
  touch "$FAST/ready"
fi
export PATH=$FAST/venv/bin:$PATH

# ask NAME MODEL SET HOW FIRST TRIES [MORE…]
ask() {
  local file=$OUT/outbox/$3-$1-$4-$5.jsonl.gz
  [ -e "$file" ] && return 0
  echo "== $file, $((($(date +%s) - began) / 60)) min in"
  python "$here/ask.py" --name "$1" --model "$2" --set "$3" --how "$4" --first "$5" --tries "$6" "${@:7}" \
    --root "$FAST/cut/src/main/lean" --out "$file" 2>&1 | tee "$OUT/logs/$3-$1-$4-$5.log"
  grep '^{"step": "ask"' "$OUT/logs/$3-$1-$4-$5.log" >> "$OUT/times.jsonl"
}

for r in first second third; do [ -e "$VOL/$r/own.adapter/adapter_config.json" ] || { echo "no adapter of round $r"; exit 1; }; done

P=(pythagoras "$FAST/pythagoras")
# Ours answer at once, without a plan, so all 32 tries are cheap.
ask plain "$FAST/base" minif2f continue 0 32
# The first eight tries of Pythagoras, in the form it was trained on. Its failing answers run on to 30,000 tokens, so
# this takes two hours, and everything cheaper comes before more of it.
ask "${P[@]}" minif2f chat 0 8 --dtype bfloat16
# Ours (8 tries) and plain Qwen (4) have answered the holes in this form in the training runs, the first try without chance.
for m in second-own third-own; do
  adapters=("$VOL/first/own.adapter" "$VOL/second/own.adapter"); [ $m = third-own ] && adapters+=("$VOL/third/own.adapter")
  [ -e "$FAST/$m/config.json" ] || python "$here/../train/merge.py" --model "$FAST/base" --out "$FAST/$m" "${adapters[@]}"
  ask $m "$FAST/$m" minif2f continue 0 32
done
# The same question as ours get: the file, carried on.
ask "${P[@]}" holes continue 0 8 --dtype bfloat16
# Its own form on our holes, and then the rest of the 32 tries its published score is from, as far as the time goes.
# An answer that says the same thing 20 times over is stopped there.
for first in 0 2 4 6; do ask "${P[@]}" holes chat $first 2 --dtype bfloat16 --stop-loops; done
for first in 8 16 24; do ask "${P[@]}" minif2f chat $first 8 --dtype bfloat16 --stop-loops; done
echo "all done"
