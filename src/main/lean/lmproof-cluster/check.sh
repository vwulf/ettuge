#!/usr/bin/env bash
# The small-model cluster on a real one: a server with SmolLM2, and two programs with a collection each that ask it.
# Needs a cluster (kind create cluster --name ele), the models and questions in ../retrieval-test/.lake/retrieval (its
# README says how to get them), and `lake build` here and in ../ele. About two and a half minutes.
#
#   ./check.sh [QUESTIONS]               so many from each of the two sets, 6 if not said
#   MODEL=1.7B ./check.sh [QUESTIONS]    with the large model, which takes 8 GB of memory, and about five minutes on four processors
set -euo pipefail
cd "$(dirname "$0")"
ASK=$PWD/.lake/build/bin/lmproof-ask SERVE=$PWD/.lake/build/bin/lmproof-serve
FILES=$PWD/../retrieval-test/.lake/retrieval SITE=$PWD/../../md MODEL=${MODEL:-135M} COUNT=${1:-6}
cd ../ele
. EleCluster/common.sh
address() { k get service "$1" -o jsonpath='{.spec.clusterIP}'; }
at="$(at_ wiki small wiki),$(at_ site small site),$(at_ smollm2 small smollm2)"
places() { echo "{\"datasets\":{$at},\"services\":{$1}}" > "$D/places.json"; }

case $MODEL in 1.7B) size="--memory 10240 --cpus 4" ;; 360M) size="--memory 3072" ;; *) size= ;; esac
apps="model ask-wiki ask-site"
for a in $apps; do $B remove $a > /dev/null 2>&1 || true; done
images_there
k create namespace ele > /dev/null 2>&1 || true
model_server other

# The collections and the weights, on a volume of the cluster's own machine. Anybody may read them there: what a program
# is shown is a matter of its row.
mkdir "$D/small" "$D/small/smollm2"
$ASK make-wiki "$FILES/squad.json" "$D/small/wiki"; $ASK make-site "${PAGES:-$SITE}" "$D/small/site"
cp -L "$FILES/$MODEL"/{config.json,model.safetensors,tokenizer.json} "$D/small/smollm2"
chmod -R a+rX "$D/small"
docker exec "$N" rm -rf /ele-small; docker cp -q "$D/small" "$N:/ele-small"; rm -rf "$D/small/smollm2"
volume small /ele-small
k wait pod/ele-other --for=condition=Ready --timeout=60s > /dev/null || fail "the other server does not run"

here=()
trap 'kill ${here[@]} 2> /dev/null || true; rm -rf "$D"' EXIT
keep() { $B keep "$1" 2> /dev/null & here+=($!); }
places '"model":{"cluster":{"service":"model","port":80}}'
node=$(k get node "$N" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
api=$(kubectl --context "kind-$C" -n default get service kubernetes -o jsonpath='{.spec.clusterIP}')
dns=$(kubectl --context "kind-$C" -n kube-system get service kube-dns -o jsonpath='{.spec.clusterIP}')
tries=("try:$(address other):80" "try:$node:6443" "try:$node:10250" "try:$api:443" "try:$dns:53")
t=$SECONDS
$SERVE model --deploy model $size -- "${tries[@]}"; keep model; serve model 1
echo "the model answers after $((SECONDS - t)) s, its image made and loaded"

# Both are asked the same questions: the first of each set.
python3 -I - "$FILES/items.json" "$COUNT" > "$D/questions" <<'X'
import json, sys
items = json.load(open(sys.argv[1]))
for s in ("squad", "ettuge"):
    for i in [i for i in items if i["set"] == s][:int(sys.argv[2])]: print(i["question"])
X
mapfile -t questions < "$D/questions"
model=$(address model)
t=$SECONDS
for d in wiki site; do
  $ASK $d --deploy ask-$d -- "${tries[@]}" "try:$model:80" "${questions[@]}" stay; keep ask-$d
done
log() { k logs -l "ele.app=$1" -c main --tail=-1; }
answered() { # HOW-MANY
  for _ in $(seq 1800); do
    [ "$(log ask-wiki 2> /dev/null | grep -c '"question"')" -ge "$1" ] && [ "$(log ask-site 2> /dev/null | grep -c '"question"')" -ge "$1" ] && return
    sleep 0.5
  done; fail "no answers: $(log ask-wiki) $(log ask-site)"
}
answered ${#questions[@]}
echo "$((2 * ${#questions[@]})) questions in $((SECONDS - t)) s, from before the two programs were sent"

# What each could see, and whom it could call.
for a in $apps; do log $a > "$D/$a.log"; done
for d in wiki site; do
  grep -qx "sees $d" "$D/ask-$d.log" || fail "ask-$d sees: $(grep ^sees "$D/ask-$d.log")"
  ok "ask-$d sees its own collection and no other"
  [ "$(grep -c '^no way to' "$D/ask-$d.log")" = ${#tries[@]} ] && [ "$(grep '^reached' "$D/ask-$d.log")" = "reached $model:80" ] || fail "ask-$d: $(grep -v question "$D/ask-$d.log")"
  ok "it reaches the model and nobody else"
done
[ "$(grep -c '^no way to' "$D/model.log")" = ${#tries[@]} ] || fail "the model did not try everything: $(cat "$D/model.log")"
hasnt "$(cat "$D/model.log")" "reached" "the model reaches nobody"
spec() { k get pod -l "ele.app=$1" -o json | python3 -c 'import json,sys; print(sorted(m["subPath"] for p in json.load(sys.stdin)["items"] for m in p["spec"]["containers"][0]["volumeMounts"] if "subPath" in m))'; }
[ "$(spec model)" = "['smollm2']" ] || fail "the model's pod is shown $(spec model)"
ok "and its pod is shown its weights alone"

# What they said. Each has the passages for one half of the questions.
for d in wiki site; do
  for s in squad ettuge; do
    python3 -I -c "import json,sys; json.dump([i for i in json.load(open(sys.argv[1])) if i['set']==sys.argv[2]], open(sys.argv[3],'w'))" "$FILES/items.json" $s "$D/$s.json"
    echo "  $s, asked of $d: $($ASK judge "$D/$s.json" "$D/ask-$d.log" | sed 's/^[^:]*: //')"
  done
done
counts() { $ASK judge "$D/$2.json" "$D/ask-$1.log" | grep -o '[0-9]* right' | cut -d' ' -f1; }
# The log also has a line for each call that was tried again. An answer has the question in it.
lost() { grep '"question"' "$1" | grep '"error"' | head -3; }
for d in wiki site; do [ -z "$(lost "$D/ask-$d.log")" ] || fail "errors: $(lost "$D/ask-$d.log")"; done
ok "every question had a reply"
[ "$(counts wiki squad)" -gt "$(counts site squad)" ] && [ "$(counts site ettuge)" -gt "$(counts wiki ettuge)" ] || fail "a collection does not help its own program"
ok "each answers more of its own questions than the other program does"

# The model's pod is taken away while both are asking.
for d in wiki site; do $B remove ask-$d; done; kill "${here[@]:1}"; here=("${here[0]}")
for d in wiki site; do $ASK $d --deploy ask-$d -- "${questions[@]}" stay > /dev/null; keep ask-$d; done
answered 3
k delete pod -l ele.app=model --wait=false > /dev/null; t=$SECONDS
answered ${#questions[@]}
echo "the model's pod was taken away: the rest was answered $((SECONDS - t)) s later"
for d in wiki site; do
  log ask-$d > "$D/again"
  [ -z "$(lost "$D/again")" ] || fail "errors: $(lost "$D/again")"
  ok "ask-$d had every reply, after $(grep -c llm.retry "$D/again" || true) calls that it tried again"
  [ "$(grep '"question"' "$D/again")" = "$(grep '"question"' "$D/ask-$d.log")" ] || fail "other answers: $(diff <(grep question "$D/again") <(grep question "$D/ask-$d.log"))"
  ok "and the same ones as before"
done
mkdir -p "$OLDPWD/.lake/cluster"; cp "$D"/*.log "$OLDPWD/.lake/cluster"

kill "${here[@]}"; wait "${here[@]}" 2> /dev/null || true
for a in $apps; do $B remove $a; done
k delete pod/ele-other service/other --wait=false > /dev/null
unvolume small; docker exec "$N" rm -rf /ele-small
echo "all held"
