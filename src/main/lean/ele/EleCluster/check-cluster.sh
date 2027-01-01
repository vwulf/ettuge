#!/usr/bin/env bash
# Programs on a real cluster: they come back when they are killed, so does what brings
# them back, an update keeps the promised number serving, and one with no network in its
# row has none. Needs a cluster: kind create cluster --name ele
set -euo pipefail
cd "$(dirname "$0")/.."
B=.lake/build/bin/ele-cluster
C=${ELE_CLUSTER:-ele}
k() { kubectl --context "kind-$C" -n ele "$@"; }
fail() { echo "FAIL: $1"; k get pods -o wide || true; k logs keep-web-0 --tail=5 || true; k logs -l ele.app=web -c cut --prefix || true; exit 1; }
ok() { echo "ok    $1"; }
has() { grep -qF -- "$2" <<< "$1" || fail "$3: wanted '$2' in: $1"; ok "$3"; }
rev() { $B status web | head -1 | grep -o '[0-9a-f]*$'; }
# As many as $1 serve, all of today's revision, and there is no other pod.
now() { local s; s=$($B status web) && [ "$(grep -c "$(head -1 <<< "$s" | grep -o '[0-9a-f]*$').*ready" <<< "$s")" = "$1" ] && [ "$(wc -l <<< "$s")" = $(($1 + 1)) ]; }
settles() { local t=$SECONDS; until now "$1"; do [ $((SECONDS - t)) -lt "$2" ] || fail "$3: not after $2 s: $($B status web)"; sleep 0.5; done; ok "$3 ($((SECONDS - t)) s)"; }
pods() { k get pods -l ele.app=web --field-selector=status.phase=Running -o jsonpath='{.items[*].metadata.name}'; }
all_gone() { for p in "$@"; do ! k get pod "$p" > /dev/null 2>&1 || return 1; done; }

for a in web online; do $B remove $a > /dev/null 2>&1 || true; done

$B tick --deploy web --replicas 3 -- one
$B keeper web
settles 3 60 "three copies run, started by a keeper in the cluster"

if out=$(timeout 20 $B keep web 2>&1); then fail "a second keeper ran"; fi
has "$out" "two could each stop a pod" "a second keeper refuses to run"

# One with no network in its row, and its twin that has it. Both try the same.
$B poll --deploy online --replicas 1 -- http://127.0.0.1:9/ > /dev/null
$B keep online 2> /dev/null & here=$!
watching=
trap 'kill $here $watching 2> /dev/null || true' EXIT
for p in $(pods); do
  out=$(k logs "$p" -c main)
  if grep -q "phoned home" <<< "$out"; then fail "$p has no network in its row, and phoned home"; fi
  grep -q "could not phone home" <<< "$out" || fail "$p did not try"
done
ok "with no network in the row, none of them reaches anything"
for _ in $(seq 40); do out=$(k logs -l ele.app=online -c main 2> /dev/null || true); grep -q phoned <<< "$out" && break; sleep 0.5; done
has "$out" "phoned home" "with it, a program does (kept from outside the cluster)"

# The same pod, with a shell in it that tries to get its network back.
api=$(k get svc -n default kubernetes -o jsonpath='{.spec.clusterIP}')
node=$(k get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
try="id -u; ip link set eth0 up 2>&1 || echo no-link; for a in $api:443 $node:6443 $node:10250; do nc -w 2 \${a%:*} \${a#*:} < /dev/null 2> /dev/null && echo open || echo shut; done; ls /var/run/secrets 2>&1; touch /x 2>&1; echo end"
shell() { $B show busybox:1.37 "$@" -- sh -c "$try" | k create -f - -o name; }
off=$(shell); on=$(shell --net)
for p in "$off" "$on"; do k wait "$p" --for=jsonpath='{.status.phase}'=Succeeded --timeout=30s > /dev/null || fail "$p did not end"; done
o=$(k logs "$off" -c main); n=$(k logs "$on" -c main)
[ "$(grep -c open <<< "$n")" = 3 ] || fail "with the network all three should be open: $n"
[ "$(grep -c shut <<< "$o")" = 3 ] || fail "without it all three should be shut: $o"
ok "a shell in such a pod reaches no server of the cluster either"
has "$o" "no-link" "and cannot turn the network on again"
has "$o" "65534" "it is not root"
has "$o" "Read-only file system" "it cannot change its files"
if grep -q kubernetes.io <<< "$o"; then fail "it has the cluster's keys"; fi
k delete "$off" "$on" --wait=false > /dev/null

# Killed in three ways: by the cluster, from inside, and together with what looks after them.
read -r p1 p2 p3 <<< "$(pods)"
k delete pod "$p1" --force --grace-period=0 > /dev/null 2>&1
settles 3 30 "one is deleted, and another takes its place"
id=$(k get pod "$p2" -o jsonpath='{.status.containerStatuses[0].containerID}'); id=${id#containerd://}
docker exec "$C-control-plane" sh -c "kill -9 \$(crictl inspect --output go-template --template '{{.info.pid}}' $id)"
sleep 1
settles 3 30 "one has its process killed, and another takes its place"
all_gone "$p1" "$p2" || fail "the dead ones should have been cleared away"
k delete pod keep-web-0 $(pods) --force --grace-period=0 > /dev/null 2>&1
settles 3 60 "all three are deleted at once with their keeper, and all come back"

# An update, during which the keeper is killed again and again. Every change is watched.
# Not through k, which would be a shell between us and what is to be stopped.
kubectl --context "kind-$C" -n ele get pods -l ele.app=web --watch --output-watch-events -o json > watch.json & watching=$!
sleep 2; before=$(rev)
$B tick --deploy web --replicas 3 -- two
for _ in 1 2 3; do sleep 4; k delete pod keep-web-0 --force --grace-period=0 > /dev/null 2>&1 || true; done
settles 3 90 "an update goes through, though the keeper is killed three times"
kill $watching; wait $watching 2> /dev/null || true
[ "$(rev)" != "$before" ] || fail "the revision should have changed"
read -r least most <<< "$(python3 EleCluster/watch.py 3 < watch.json)"; rm watch.json
[ "$least" = 3 ] || fail "during the update only $least served"
[ "$most" = 4 ] || fail "during the update there were $most"
ok "all the while at least $least served, and there were at most $most"

# An update to a program that ends soon after its start.
good=$(pods)
$B tick --deploy web --replicas 3 -- crash
sleep 15
for p in $good; do k get pod "$p" -o jsonpath='{.status.phase}' | grep -q Running || fail "$p was taken away for one that does not work"; done
ok "an update to a program that crashes leaves the old one serving"
$B tick --deploy web --replicas 2 -- two
settles 2 30 "and is taken back, now with two copies"

kill $here; wait $here 2> /dev/null || true
$B remove web; $B remove online
sleep 6
[ -z "$(k get pods,configmaps -l ele.app -o name)$(k get statefulsets,roles,serviceaccounts -l ele.keeper -o name)" ] || fail "something is left"
ok "removed, with nothing left"
echo "all held"
