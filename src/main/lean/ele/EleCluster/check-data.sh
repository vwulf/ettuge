#!/usr/bin/env bash
# Datasets on a real cluster: two programs share a drive, and each reads the one its row
# names. Then the ways in which a cluster shows the wrong folder without saying so.
# Needs a cluster: kind create cluster --name ele
set -euo pipefail
cd "$(dirname "$0")/.."
. EleCluster/common.sh
places() { echo "{\"datasets\":{$1}}" > "$D/places.json"; }

for a in wiki news; do $B remove $a > /dev/null 2>&1 || true; done

# The shared drive: three datasets, a link in the place of one, and a drive mounted inside another.
wiki=$($B store "$D/shared/wiki" 1 7); news=$($B store "$D/shared/news" 2 7)
mkdir "$D/shared/plans" "$D/shared/nest"; echo hush > "$D/shared/plans/secret.txt"; ln -s plans "$D/shared/link"
chmod -R a+rwX "$D/shared"
docker exec "$N" sh -c 'umount /ele-shared/nest/inner 2> /dev/null; rm -rf /ele-shared'
docker cp -q "$D/shared" "$N:/ele-shared"
docker exec "$N" sh -c 'mkdir -m 777 /ele-shared/nest/inner && mount -t tmpfs -o mode=777 tmpfs /ele-shared/nest/inner && cp /ele-shared/wiki/vectors.ele /ele-shared/nest/'
k create namespace ele > /dev/null 2>&1 || true
volume shared /ele-shared
volume nest /ele-shared/nest

# What stops a program before it is sent anywhere.
refuses() { if out=$($B wiki --deploy wiki -- 7 stay 2>&1); then fail "$2: it was deployed"; fi; has "$out" "$1" "$2"; }
places "$(at_ news shared news)"; refuses "does not say where it is on the cluster" "a dataset with no place stops the program"
places "$(at_ wiki nowhere wiki)"; refuses "the claim nowhere" "so does a claim that the cluster does not have"
places "$(at_ wiki shared ''),$(at_ plans shared plans)"; refuses "lies inside" "and a dataset that holds another"

# Two programs, one drive.
places "$(at_ wiki shared wiki),$(at_ news shared news),$(at_ plans shared plans)"
$B wiki --deploy wiki --replicas 2 -- 7 stay; $B news --deploy news -- 7 stay
$B keep wiki 2> /dev/null & here1=$!
$B keep news 2> /dev/null & here2=$!
trap 'kill $here1 $here2 2> /dev/null || true; rm -rf "$D"' EXIT
serve wiki 2; serve news 1
for p in $(k get pods -l ele.app=wiki -o name); do
  w=$(k logs "$p" -c main)
  has "$w" "wiki: $wiki" "it finds in its dataset what the search in memory finds"
  [ "$(grep '^sees' <<< "$w" | sort -u)" = "sees /data /data/wiki" ] || fail "it sees more: $w"
  hasnt "$w" "wrote to" "it sees no other dataset, and cannot write to its own"
done
n=$(k logs -l ele.app=news -c main)
has "$n" "news: $news" "the other program reads the other one"
[ "$(grep '^sees' <<< "$n" | sort -u)" = "sees /data /data/news" ] || fail "it sees more: $n"
hasnt "$n" "wrote to" "and only that"

# A shell in such a pod, and one with no dataset.
try='ls /data; cat /data/wiki/../plans/secret.txt; touch /data/wiki/x; mount -o remount,rw /data/wiki; umount /data/wiki; rm /data/wiki/vectors.ele; echo end'
s=$($B show busybox:1.37 --read wiki -- sh -c "$try 2>&1" | pod)
has "$s" "Read-only file system" "a shell cannot write there"
hasnt "$s" "hush" "nor read the dataset next to it"
has "$s" "permission denied" "nor mount it anew"
has "$($B show busybox:1.37 -- sh -c 'ls /data 2>&1; echo end' | pod)" "No such file" "with no dataset in the row there is none"
docker exec "$N" test -s /ele-shared/wiki/vectors.ele || fail "the dataset was changed"

# The program's own look at what is mounted. First what it says when all is well.
image=$(k get configmap wiki -o jsonpath='{.data.app}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["image"])')
wiki_at() { places "$(at_ wiki "$1" "$2")"; $B show "$image" --read wiki -- wiki 7; }
has "$(wiki_at shared wiki | pod)" "wiki: $wiki" "the same pod by itself runs"
o=$(wiki_at shared wikj | pod); has "$o" "the dataset wiki is empty" "a folder with its name misspelt, which Kubernetes makes, stops it"
o=$(wiki_at shared link | pod); has "$o" "is there a link in its place?" "so does a link to another dataset"
o=$(wiki_at nest "" | pod)
has "$o" "sees /data /data/wiki /data/wiki/inner" "a drive mounted inside a dataset is shown"
hasnt "$o" "wrote to" "and is read only too"
o=$(wiki_at nest "" | change "m[1].pop('recursiveReadOnly')" | pod)
has "$o" "/data/wiki/inner can be written to" "were it not, the program would stop"
o=$(wiki_at shared wiki | change "m[1].pop('recursiveReadOnly'); m[1]['readOnly']=False; s['volumes'][1]['persistentVolumeClaim']['readOnly']=False" | pod)
has "$o" "/data/wiki can be written to" "as it would if the dataset were not read only"
o=$(wiki_at shared wiki | change "m.append(dict(m[1], mountPath='/data/plans', subPath='plans'))" | pod)
has "$o" "/data/plans is there, and the program did not ask for it" "or if there were one more"

kill $here1 $here2; wait $here1 $here2 2> /dev/null || true
$B remove wiki; $B remove news
docker exec "$N" sh -c 'umount /ele-shared/nest/inner; rm -rf /ele-shared'
unvolume shared nest
echo "all held"
