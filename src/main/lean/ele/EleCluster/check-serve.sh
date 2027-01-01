#!/usr/bin/env bash
# An Ele program as a service on a real cluster: it can be called, by programs that name it, and can call nobody. Then
# every way out that we know of from such a pod, also from the port that it answers on.
# Needs a cluster: kind create cluster --name ele
set -euo pipefail
cd "$(dirname "$0")/.."
. EleCluster/common.sh
to() { echo "\"$1\":{\"cluster\":{\"service\":\"$2\",\"port\":$3}}"; }
places() { echo "{\"datasets\":{$(at_ wiki shared wiki),$(at_ news shared news)},\"services\":{$1}}" > "$D/places.json"; }
address() { k get service "$1" -o jsonpath='{.spec.clusterIP}'; }
ip() { k get pod "$1" -o jsonpath='{.status.podIP}'; }

for a in parrot ask-wiki ask-news; do $B remove $a > /dev/null 2>&1 || true; done
images_there
k create namespace ele > /dev/null 2>&1 || true
model_server other
wiki=$($B store "$D/shared/wiki" 1 7); news=$($B store "$D/shared/news" 2 7); chmod -R a+rX "$D/shared"
docker exec "$N" rm -rf /ele-shared; docker cp -q "$D/shared" "$N:/ele-shared"
volume shared /ele-shared
k wait pod/ele-other --for=condition=Ready --timeout=60s > /dev/null || fail "the other server does not run"

# What stops it before it is sent anywhere.
refuses() { if out=$($B parrot --deploy parrot 2>&1); then fail "$2: it was deployed"; fi; has "$out" "$1" "$2"; }
places ""; refuses "the row names the service model" "a service with no place stops the program that is it"
places "$(to model other 80)"; refuses "is there already and is not parrot's" "so does one that is somebody else's"
if out=$(ELE_PLACES= $B parrot 2>&1); then fail "it ran outside the cluster"; fi
has "$out" "only on a cluster" "outside a cluster it is refused, not given the network"

# One server, and two programs that share it. Its callers are deployed after it, when it has an address.
places "$(to model parrot 80),$(to other other 80)"
node=$(k get node "$N" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
dns=$(kubectl --context "kind-$C" -n kube-system get service kube-dns -o jsonpath='{.spec.clusterIP}')
api=$(kubectl --context "kind-$C" -n default get service kubernetes -o jsonpath='{.spec.clusterIP}')
other=$(address other)
targets=("other:$other:80" "other-pod:$(ip ele-other):8080" "node-api:$node:6443" "node-kubelet:$node:10250" "api:$api:443" "dns:$dns:53")
plain=("${targets[@]#*:}")
here=()
trap 'kill ${here[@]} 2> /dev/null || true; rm -rf "$D"' EXIT
run() { local a=$1; shift; $B "$a" --deploy "$a" "$@"; $B keep "$a" 2> /dev/null & here+=($!); }
run parrot --replicas 2 -- "${plain[@]}"; serve parrot 2
run ask-wiki -- 7 stay; run ask-news -- 7 stay; serve ask-wiki 1; serve ask-news 1
o=$(k logs -l ele.app=ask-wiki -c main --tail=-1)
has "$o" "the model says: wiki: $wiki" "a program asks an Ele program about its own dataset"
has "$o" "the model, as a stream, says: wiki: $wiki" "and reads the answer as a stream"
has "$(k logs -l ele.app=ask-news -c main --tail=-1)" "the model says: news: $news" "another one shares it"
o=$(k logs -l ele.app=parrot -c main --tail=-1)
[ "$(grep -c '^no way to' <<< "$o")" = $((${#plain[@]} * 2)) ] || fail "the server did not try everything: $o"
hasnt "$o" "reached" "the server itself reaches nobody"

# Python in such a pod, with every way out that we know of.
probe() { $B show $P "$@" -- python3 -I -c "$(cat EleCluster/probe.py)" "${targets[@]}"; }
o=$(probe --serve model | pod)
has "$o" "shut node-api from-port" "nor does Python in such a pod, also from the port that it answers on"
hasnt "$o" "REACHED" "by any way"
has "$o" "end" "having tried them all"
o=$(probe --serve model | change "a=s['initContainers'][0]['args']; a[0]=a[0].replace(' tcp flags & (syn | ack) != syn','')" | pod)
has "$o" "REACHED other from-port" "were every packet from that port let out, it would get out by it"
o=$(probe --serve model --reach other | pod)
has "$o" "REACHED other plainly" "one that may also call a service reaches that"
[ "$(grep REACHED <<< "$o" | grep -cv '^REACHED other ')" = 0 ] || fail "it reaches more: $(grep REACHED <<< "$o")"
ok "and nothing else"

# It is called on its own port only.
two="import http.server as h, threading as t; f=lambda p: h.ThreadingHTTPServer(('', p), h.SimpleHTTPRequestHandler).serve_forever(); t.Thread(target=f, args=(8000,)).start(); f(8080)"
in=$($B show $P --serve model -- python3 -I -c "$two" | k create -f - -o name)
k wait "$in" --for=condition=Ready --timeout=30s > /dev/null || fail "a pod that listens is not ready"
call() { # PORT
  if k exec ele-other -- python3 -I -c "import socket; socket.create_connection(('$(ip "${in#pod/}")', $1), 3)" 2> /dev/null; then echo answered; else echo silent; fi
}
has "$(call 8080)" "answered" "a pod that is a service can be called on its port"
has "$(call 8000)" "silent" "and on no other"
k delete "$in" --wait=false > /dev/null
in=$($B show $P --serve model -- python3 -I -c "import time; time.sleep(60)" | k create -f - -o name)
if k wait "$in" --for=condition=Ready --timeout=6s > /dev/null 2>&1; then fail "a pod that does not listen counts as ready"; fi
ok "one that does not listen yet is not ready"
k delete "$in" --wait=false > /dev/null

# The program's own look at the network, and the end.
image=$(k get configmap parrot -o jsonpath='{.data.app}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["image"])')
has "$($B show "$image" --serve model -- parrot | change "s['initContainers']=[]" | pod)" "not started: the network is open" "were there no filter, the program would not start"
kill "${here[@]}"; wait "${here[@]}" 2> /dev/null || true
for a in parrot ask-wiki ask-news; do $B remove $a; done
if k get service parrot > /dev/null 2>&1; then fail "its Service is still there"; fi
ok "taken away, its Service goes with it"
k delete pod/ele-other service/other --wait=false > /dev/null
unvolume shared; docker exec "$N" rm -rf /ele-shared
echo "all held"
