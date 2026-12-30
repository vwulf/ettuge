#!/usr/bin/env bash
# Services on a real cluster: two programs with different datasets share a model server, and reach
# nothing else. Then every way out that we know of, from a pod with the same rights.
# Needs a cluster: kind create cluster --name ele
set -euo pipefail
cd "$(dirname "$0")/.."
. EleCluster/common.sh
P=python:3.13-alpine
places() { echo "{\"datasets\":{$(at_ wiki shared wiki),$(at_ news shared news)},\"services\":{$1}}" > "$D/places.json"; }
to() { echo "\"$1\":{\"cluster\":{\"service\":\"$2\",\"port\":$3}}"; }
address() { k get service "$1" -o jsonpath='{.spec.clusterIP}'; }

for a in ask-wiki ask-news; do $B remove $a > /dev/null 2>&1 || true; done
docker image inspect $P > /dev/null 2>&1 || docker pull -q $P > /dev/null
docker save --platform "$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}')" -o "$D/p.tar" $P
kind load image-archive "$D/p.tar" --name "$C" > /dev/null 2>&1; rm "$D/p.tar"
k create namespace ele > /dev/null 2>&1 || true

# Two servers of one kind, and a Service in front of each. Only one is `model`.
for s in llama other; do
  python3 - $s EleCluster/fake-model.py $P <<'X' | k apply -f - > /dev/null
import json, sys
name, source, image = sys.argv[1:]
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": [
  {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "ele-" + name, "labels": {"serves": name}}, "spec": {
    "terminationGracePeriodSeconds": 0,
    "containers": [{"name": "main", "image": image, "imagePullPolicy": "Never", "args": ["python3", "-I", "-c", open(source).read(), name],
      "readinessProbe": {"httpGet": {"path": "/", "port": 8080}, "periodSeconds": 1}}]}},
  {"apiVersion": "v1", "kind": "Service", "metadata": {"name": name}, "spec": {"selector": {"serves": name}, "ports": [{"port": 80, "targetPort": 8080}]}}]}))
X
done
k apply -f - > /dev/null <<< '{"apiVersion":"v1","kind":"Service","metadata":{"name":"headless"},"spec":{"clusterIP":"None","selector":{"serves":"llama"},"ports":[{"port":80}]}}'
wiki=$($B store "$D/shared/wiki" 1 7); news=$($B store "$D/shared/news" 2 7); chmod -R a+rX "$D/shared"
docker exec "$N" rm -rf /ele-shared; docker cp -q "$D/shared" "$N:/ele-shared"
volume shared /ele-shared
k wait pod/ele-llama pod/ele-other --for=condition=Ready --timeout=60s > /dev/null || fail "the servers do not run"

# What stops a program before it is sent anywhere.
refuses() { if out=$($B ask-wiki --deploy ask-wiki -- 7 stay 2>&1); then fail "$2: it was deployed"; fi; has "$out" "$1" "$2"; }
places ""; refuses "the row names the service model" "a service with no place stops the program"
places "$(to model nobody 80)"; refuses "the service nobody" "so does one that the cluster does not have"
places "$(to model llama 9090)"; refuses "has no TCP port 9090" "or a port that it does not"
places "$(to model headless 80)"; refuses "has no IPv4 address of its own" "or one without an address"
places "$(to model llama 80),$(to spare llama 80)"; refuses "are the same service" "and two names for one"
if out=$(ELE_PLACES=$D/none $B ask-wiki 7 2>&1); then fail "it ran outside the cluster"; fi
has "$out" "only on a cluster" "outside a cluster it is refused, not given the network"

# Two programs, one model server.
places "$(to model llama 80),$(to other other 80)"
llama=$(address llama); other=$(address other)
ip() { k get pod "$1" -o jsonpath='{.status.podIP}'; }
node=$(k get node "$N" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
gateway=$(docker exec "$N" cat /etc/cni/net.d/10-kindnet.conflist 2> /dev/null | grep -o '"subnet": *"[^"/]*' | grep -o '[0-9.]*$' | sed 's/0$/1/' | head -1)
dns=$(kubectl --context "kind-$C" -n kube-system get service kube-dns -o jsonpath='{.spec.clusterIP}')
api=$(kubectl --context "kind-$C" -n default get service kubernetes -o jsonpath='{.spec.clusterIP}')
targets=("other:$other:80" "model-unlisted:$llama:9090" "model-pod:$(ip ele-llama):9090" "other-pod:$(ip ele-other):8080"
  "node-api:$node:6443" "node-kubelet:$node:10250" "gateway-kubelet:${gateway:-10.244.0.1}:10250" "api:$api:443" "dns:$dns:53")
plain=("${targets[@]#*:}")
$B ask-wiki --deploy ask-wiki --replicas 2 -- 7 stay "${plain[@]}"; $B ask-news --deploy ask-news -- 7 stay "${plain[@]}"
$B keep ask-wiki 2> /dev/null & here1=$!
$B keep ask-news 2> /dev/null & here2=$!
trap 'kill $here1 $here2 2> /dev/null || true; rm -rf "$D"' EXIT
serve ask-wiki 2; serve ask-news 1
says() { # APP, what its search finds, a word for the message
  local o; o=$(k logs -l ele.app="$1" -c main --tail=-1)
  has "$o" "the model says: llama read '$2'" "$1 asks the model about its own dataset"
  has "$o" "the model, as a stream, says: llama read '$2'" "and reads the answer as a stream"
  [ "$(grep -c '^no way to' <<< "$o")" = $((${#plain[@]} * $3)) ] || fail "$1 did not try everything: $o"
  hasnt "$o" "reached" "nothing else that its handler tries is reached"
}
says ask-wiki "wiki: $wiki" 2; says ask-news "news: $news" 1

# Python in such a pod, with every way out that we know of.
probe() { $B show $P "$@" -- python3 -I -c "$(cat EleCluster/probe.py)" "model:$llama:80" "${targets[@]}"; }
o=$(probe --reach model | pod)
has "$o" "REACHED model plainly" "a pod with the service in its row reaches it"
[ "$(grep REACHED <<< "$o" | grep -cv '^REACHED model ')" = 0 ] || fail "it reaches more: $(grep REACHED <<< "$o")"
has "$o" "end" "and by no way anything else"
[ "$(grep -c "^REACHED model udp\|^REACHED model ping\|^REACHED model raw" <<< "$o")" = 0 ] || fail "not only TCP: $o"
ok "and that by TCP only"
o=$(probe --reach model --reach other | pod)
has "$o" "REACHED other plainly" "with two services in the row it reaches both"
hasnt "$o" "REACHED other-pod" "but not what is behind them"
o=$(probe --net | pod)
has "$o" "REACHED node-kubelet by-device" "with the whole network all this is reached, so the probe can tell"
has "$o" "REACHED dns udp" "and a name server"

# The routes alone would not do: why there is a filter.
o=$(probe --reach model | change "
g=s['initContainers'][0]; g['image']='busybox:1.37'; g['command']=['sh','-c','set -e; g=\$(ip route | sed -n \"s/^default via \\\\([^ ]*\\\\).*/\\\\1/p\"); ip route flush dev eth0; ip route add $llama/32 via \$g dev eth0 onlink']; g['args']=[]" | pod)
has "$o" "shut node-kubelet plainly" "with one route and no filter the node seems out of reach"
# Whether the node answers differs: it did for TCP on one cluster, and did not on GitHub's.
has "$o" "REACHED node-kubelet udp-by-device" "but a socket bound to the network card still sends to it"

# Nobody calls it, either.
in=$($B show $P --reach model -- python3 -I -m http.server 8000 | k create -f - -o name)
open=$($B show $P --net -- python3 -I -m http.server 8000 | k create -f - -o name)
k wait "$in" "$open" --for=condition=Ready --timeout=30s > /dev/null
sleep 1
call() { # POD
  if k exec ele-other -- python3 -I -c "import socket; socket.create_connection(('$(k get "$1" -o jsonpath='{.status.podIP}')', 8000), 3)" 2> /dev/null
  then echo answered; else echo silent; fi
}
has "$(call "$open")" "answered" "a pod with the network can be called by another"
has "$(call "$in")" "silent" "one with a service cannot"
k delete "$in" "$open" --wait=false > /dev/null

# The program's own look at the network.
image=$(k get configmap ask-wiki -o jsonpath='{.data.app}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["image"])')
mine() { $B show "$image" --read wiki --reach model -- ask-wiki 7; }
has "$(mine | pod)" "the model says: llama" "the same pod by itself runs"
has "$(mine | change "s['initContainers']=[]" | pod)" "not started: the network is open" "were there no filter, the program would not start"
o=$(mine | change "s['containers'][0]['env']=[e for e in s['containers'][0]['env'] if e['name']!='ELE_SERVICES']" | pod)
has "$o" "nobody said where the service model is" "nor if it were not told where its service is"

kill $here1 $here2; wait $here1 $here2 2> /dev/null || true
$B remove ask-wiki; $B remove ask-news
k delete pod/ele-llama pod/ele-other service/llama service/other service/headless --wait=false > /dev/null
unvolume shared; docker exec "$N" rm -rf /ele-shared
echo "all held"
