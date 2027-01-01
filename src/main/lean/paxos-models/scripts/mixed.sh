#!/usr/bin/env bash
# The dozen of six different models, and the same models in one role only, with agents in code in the other:
#
#   scripts/mixed.sh OUT STYLE SEEDS [all|light]      light leaves out SmolLM2-1.7B, which is 3.4 GB of the 8
#
# A run is stopped by itself if the Mac's memory gets critically short.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$1 style=$2 seeds=$3 which=${4:-all}
mkdir -p "$out"
m() { echo "$1=.lake/models/$1"; }
if [ "$which" = all ]; then big=$(m SmolLM2-1.7B); else big=$(m Qwen3-0.6B); fi
A=$(m Qwen3-4B) B=$(m Qwen3-1.7B) C=$(m Qwen3-0.6B) D=$(m SmolLM2-360M) E=$(m SmolLM2-135M)
play() {
  name=$1; shift
  echo "== $name $style"
  .lake/build/bin/paxos-models run "$out/$name-$style.jsonl" "$style" one,late,three,down "$seeds" "$@" > "$out/$name-$style.txt" 2>&1 &
  pid=$!
  while kill -0 $pid 2>/dev/null; do
    sleep 5
    # 1 is normal, 2 is a warning, 4 is critical.
    if [ "$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 1)" -ge 4 ]; then
      echo "memory is critically short: stopped"; kill $pid; wait $pid 2>/dev/null; exit 3
    fi
  done
  wait $pid; echo "exit $?"; cat "$out/$name-$style.txt"
}
play dozen "$A" "$B" "$big" "$C" "$D" "$E"
play acceptors code code code "$A" "$B" "$big" "$C" "$D" "$E" "$A" "$B" "$C"
play proposers "$A" "$B" "$big" code code code code code code code code code
