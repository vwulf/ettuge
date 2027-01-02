#!/usr/bin/env bash
# Paxos among twelve pods on a real cluster: each agent is a pod of its own, a carrier brings their messages, and they share a model.
# Needs a cluster (kind create cluster --name ele), kubectl, and `lake build` here and of ele-cluster in ../ele.
#
#   ./check-cluster.sh                                  with a pretend model, which takes no weights and about three minutes
#   MODEL=DIR SCENES=one,down SEEDS=1 ./check-cluster.sh   with the model in DIR, as the service of ../lmproof-cluster, which has to be built
#
# MEMORY (in MB) and CPUS are the model's share of the machine.
set -euo pipefail
cd "$(dirname "$0")"
PAXOS=$PWD/.lake/build/bin/paxos-cluster JUDGE=$PWD/.lake/build/bin/paxos-models OUT=$PWD/.lake/cluster
SERVE=$PWD/../lmproof-cluster/.lake/build/bin/lmproof-serve MODEL=${MODEL:+$(realpath "${MODEL}")}
SCENES=${SCENES:-one,late,three,down} SEEDS=${SEEDS:-2}
cd ../ele
. EleCluster/common.sh
mkdir -p "$OUT"
agents=$(seq -f 'agent-%g' 12)
here=()
trap 'kill ${here[@]} 2> /dev/null || true; rm -rf "$D"' EXIT
keep() { $B keep "$1" 2> /dev/null & here+=($!); }
log() { k logs -l "ele.app=$1" -c main --tail=-1; }
for a in carrier $agents model; do $B remove $a > /dev/null 2>&1 || true; done
k create namespace ele > /dev/null 2>&1 || true

# Who is where: each agent and the model is a service by its own name.
services=; for a in model $agents; do services+="${services:+,}\"$a\":{\"cluster\":{\"service\":\"$a\",\"port\":80}}"; done
echo "{\"datasets\":{$(at_ smollm2 small smollm2)},\"services\":{$services}}" > "$D/places.json"

t=$SECONDS
if [ -n "$MODEL" ]; then
  mkdir -p "$D/small/smollm2"; cp -L "$MODEL"/{config.json,model.safetensors,tokenizer.json} "$D/small/smollm2"; chmod -R a+rX "$D/small"
  docker exec "$N" rm -rf /ele-small; docker cp -q "$D/small" "$N:/ele-small"; rm -rf "$D/small"
  volume small /ele-small
  $SERVE model --deploy model --memory "${MEMORY:-10240}" --cpus "${CPUS:-4}"
else
  $PAXOS pretend --deploy model
fi
keep model; serve model 1
for a in $agents; do $PAXOS agent "${a#agent-}" --deploy "$a" --memory 256 > /dev/null; keep "$a"; done
for a in $agents; do serve "$a" 1; done
echo "a model and twelve agents run after $((SECONDS - t)) s"

# The carrier plays the scenes, and its log is judged.
play() { # SCENES SEEDS [PAUSE]
  $B remove carrier > /dev/null 2>&1 || true
  $PAXOS carrier --deploy carrier -- "$@" > /dev/null; keep carrier; serve carrier 1
}
# Its pod may not be started yet when it is asked for.
played() { # NAME
  for _ in $(seq "${WAIT:-3600}"); do log carrier > "$D/$1" 2> /dev/null || true; grep -qx played "$D/$1" && { cp "$D/$1" "$OUT/$1"; return; }; sleep 2; done
  cp "$D/$1" "$OUT/$1"; fail "the carrier has not ended: $(tail -n 3 "$D/$1")"
}
name=${MODEL:+$(basename "$MODEL")}; name=${name:-pretend}
t=$SECONDS; play "$SCENES" "$SEEDS"; played "$name.jsonl"
echo "$(grep -c '"consensus"' "$D/$name.jsonl") runs of $(grep -c '"raw"' "$D/$name.jsonl") turns in $((SECONDS - t)) s"
$JUDGE judge "$D/$name.jsonl" | tail -n +2
hasnt "$(cat "$D/$name.jsonl")" '"safe":false' "never two values, nor a foreign one"
hasnt "$(cat "$D/$name.jsonl")" '"proved":false' "and each run is one that the theorems are about"
for a in $agents; do log "$a"; done > "$OUT/$name-agents.jsonl"
echo "the guard held back $(grep -c '"held":true' "$OUT/$name-agents.jsonl" || true) answers, and $(grep -c '"trouble":"' "$OUT/$name-agents.jsonl" || true) were lost"

if [ -z "$MODEL" ]; then
  [ "$(grep -c '"consensus":true' "$D/$name.jsonl")" = "$(grep -c '"consensus"' "$D/$name.jsonl")" ] || fail "no consensus in some run"
  ok "consensus in every run"
  # An acceptor's pod is taken away in the middle. The one that follows has no notes, so it takes no part; eight are enough.
  play one 1 500
  for _ in $(seq 600); do [ "$(log carrier 2> /dev/null | grep -c '"raw"')" -ge 6 ] && break; sleep 0.1; done
  k delete pod -l ele.app=agent-12 --wait=false --grace-period=0 --force > /dev/null 2>&1
  serve agent-12 1
  played killed.jsonl
  has "$(cat "$D/killed.jsonl")" '"chosen":["MANGO"]' "with an acceptor's pod taken away, the value is chosen all the same"
  has "$(cat "$D/killed.jsonl")" '"proved":true' "and safely"
  has "$(log agent-12)" "a run that I did not see begin" "the new pod does not know what was promised, and is asked"
  hasnt "$(log agent-12)" '"raw"' "but takes no part"
fi
kill "${here[@]}"; wait "${here[@]}" 2> /dev/null || true
for a in carrier $agents model; do $B remove $a; done
[ -z "$MODEL" ] || { unvolume small; docker exec "$N" rm -rf /ele-small; }
echo "all held"
