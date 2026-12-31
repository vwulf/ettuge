#!/usr/bin/env bash
# Secrets on a real cluster: a program shows a model server the key that its row names, and is given
# no other. Then where else the key could have ended up. The keys are made up here.
# Needs a cluster: kind create cluster --name ele
set -euo pipefail
cd "$(dirname "$0")/.."
. EleCluster/common.sh
places() { echo "{\"services\":{\"model\":{\"cluster\":{\"service\":\"llama\",\"port\":80}}},\"secrets\":{$1}}" > "$D/places.json"; }
in_() { echo "\"$1\":{\"cluster\":{\"secret\":\"$2\",\"key\":\"$3\"}}"; }
secret() { # NAME KEY FILE...
  k create secret generic "$1" --from-file="$2=$3" --dry-run=client -o json | k apply -f - > /dev/null 2>&1
}
made_up() { echo "made-up-$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"; }

$B remove ask-key > /dev/null 2>&1 || true
for s in llama other empty; do k delete secret "ele-$s" --ignore-not-found > /dev/null; done
python_there
k create namespace ele > /dev/null 2>&1 || true
# With a line break at the end, as from an editor.
key=$(made_up); echo "$key" > "$D/key"; secret ele-llama token "$D/key"
hush=$(made_up); echo "$hush" > "$D/hush"; secret ele-other token "$D/hush"
echo > "$D/blank"; secret ele-empty token "$D/blank"
k delete pod ele-llama --ignore-not-found > /dev/null
model_server llama ele-llama
k wait pod/ele-llama --for=condition=Ready --timeout=60s > /dev/null || fail "the server does not run"

# What stops a program before it is sent anywhere.
refuses() { if out=$($B ask-key --deploy ask-key -- hi stay 2>&1); then fail "$2: it was deployed"; fi; has "$out" "$1" "$2"; }
places ""; refuses "the row names the secret model-key" "a secret with no place stops the program"
places "$(in_ model-key nobody token)"; refuses "the Secret nobody" "so does one that the cluster does not have"
places "$(in_ model-key ele-llama tokem)"; refuses "has no key tokem" "or a key that is not in it"
places "$(in_ model-key ele-llama token),$(in_ spare ele-llama token)"; refuses "are the same secret" "and two names for one"
places "\"model-key\":\"$key\""; refuses "should have a cluster" "and the key itself in the file"
hasnt "$out" "$key" "which is not repeated"
all="$(in_ model-key ele-llama token),$(in_ other ele-other token)"
places "$all"
if out=$(ELE_PLACES=$D/none $B ask-key hi 2>&1); then fail "it ran outside the cluster"; fi
has "$out" "only on a cluster" "outside a cluster it is refused"

# A program with a key.
o=$($B ask-key --deploy ask-key -- hi stay); has "$o" "with the secrets model-key" "it says what it is given"
$B keep ask-key 2> /dev/null & here=$!
trap 'kill $here 2> /dev/null || true; rm -rf "$D"' EXIT
serve ask-key 1
app=$(k get pods -l ele.app=ask-key -o name | head -1)
logs() { k logs "$app" -c main; }
o=$(logs)
has "$o" "the model says: llama read 'hi'" "a server that wants the key answers"
has "$o" "the key is ‹hidden›" "printed, the key is hidden"
[ "$(grep '^found' <<< "$o" | sort -u)" = "found /secrets/model-key" ] || fail "it finds more: $o"
ok "its handler finds that key, and no other in any file or variable"
hasnt "$o" "$key" "the log does not have it"

# Where else it could be.
b64=$(base64 -w0 < "$D/key"); b64=${b64%%=*}
for what in "configmaps" "pods" "events"; do
  o=$(k get $what -o json); hasnt "$o" "$key" "the cluster's $what do not have it"; hasnt "$o" "${b64:0:20}" "nor in base64"
done
image=$(k get configmap ask-key -o jsonpath='{.data.app}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["image"])')
c=$(docker create "$image"); docker export "$c" > "$D/i.tar"; docker rm "$c" > /dev/null
grep -qaF "the model says" "$D/i.tar" || fail "the image is not what was looked for"
if grep -qaF "$key" "$D/i.tar"; then fail "the image has the key"; fi; rm "$D/i.tar"
ok "nor does the image"

# A shell in such a pod, and one with no secret.
try='cat /secrets/*; echo x > /secrets/model-key; rm /secrets/model-key; ls /secrets /var/run/secrets; cat /secrets/../secrets/other; env; mount; echo end'
s=$($B show busybox:1.37 --secret model-key -- sh -c "$try 2>&1" | pod)
has "$s" "$key" "a shell with the secret reads it"
hasnt "$s" "$hush" "and not the other one"
has "$s" "Read-only file system" "and cannot change it"
has "$s" "/var/run/secrets: No such file" "and has no key to the cluster"
hasnt "$($B show busybox:1.37 -- sh -c "$try 2>&1" | pod)" "$key" "with no secret in the row there is none"

# A new key is noticed.
new=$(made_up); echo "$new" > "$D/key"; secret ele-llama token "$D/key"
# The cluster brings files up to date in a minute or so, and at once when the pod is touched.
k annotate --overwrite "$app" pod/ele-llama touched="$RANDOM" > /dev/null
last() { k logs "$app" -c main --tail=12 | grep '^the model says\|^no answer' | tail -1; }
for _ in $(seq 60); do [ "$(k exec ele-llama -- cat /key/token)" = "$new" ] && [[ "$(last)" = "the model says"* ]] && break; sleep 1; done
sleep 3
[ "$(k exec ele-llama -- cat /key/token)" = "$new" ] || fail "the server did not get the new key"
has "$(last)" "the model says" "after a change of the key the same pod goes on, with the new one"

# The program's own look.
mine() { $B show "$image" --secret model-key --reach model -- ask-key hi; }
has "$(mine | pod)" "the model says" "the same pod by itself runs"
V="[v for v in s['volumes'] if v['name']=='secrets'][0]['projected']"
o=$(mine | change "$V['sources'].append({'secret':{'name':'ele-other','items':[{'key':'token','path':'other'}]}})" | pod)
has "$o" "the secret other is there, and the program did not ask for it" "one secret more stops it"
o=$(mine | change "m[:]=[x for x in m if x['name']!='secrets']" | pod); has "$o" "the secret model-key is not there" "so does one that is missing"
o=$(mine | change "$V['sources'][0]['secret']['name']='ele-empty'" | pod); has "$o" "the secret model-key is empty" "or empty"
o=$(mine | change "s.pop('automountServiceAccountToken')" | pod); has "$o" "holds a key to the cluster itself" "or the cluster's own, which a pod gets unless it says otherwise"

kill $here; wait $here 2> /dev/null || true
$B remove ask-key
k delete pod/ele-llama service/llama secret/ele-llama secret/ele-other secret/ele-empty --wait=false > /dev/null
echo "all held"
