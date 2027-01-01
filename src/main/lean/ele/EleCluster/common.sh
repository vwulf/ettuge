# What the checks on a real cluster share. Read by them from Ele's own folder.
B=.lake/build/bin/ele-cluster
C=${ELE_CLUSTER:-ele}
N=$C-control-plane
D=$(mktemp -d)
k() { kubectl --context "kind-$C" -n ele "$@"; }
fail() { echo "FAIL: $1"; k get pods -o wide || true; exit 1; }
ok() { echo "ok    $1"; }
has() { grep -qF -- "$2" <<< "$1" || fail "$3: wanted '$2' in: $1"; ok "$3"; }
hasnt() { if grep -qF -- "$2" <<< "$1"; then fail "$3: '$2' in: $1"; fi; ok "$3"; }
# The output of a pod that runs to its end, the pod given as JSON.
pod() {
  local p; p=$(k create -f - -o name)
  for _ in $(seq 120); do case $(k get "$p" -o jsonpath='{.status.phase}') in Succeeded | Failed) break ;; esac; sleep 0.25; done
  k logs "$p" -c main 2>&1 || k describe "$p"
  k delete "$p" --wait=false > /dev/null
}
# A pod changed by a line of Python, in which `s` is its spec and `m` what its program is shown.
change() { python3 -c "import json,sys; p=json.load(sys.stdin); s=p['spec']; m=s['containers'][0]['volumeMounts']; exec(sys.argv[1]); print(json.dumps(p))" "$1"; }
at_() { echo "\"$1\":{\"cluster\":{\"claim\":\"$2\",\"folder\":\"$3\"}}"; }
export ELE_PLACES=$D/places.json
# A claim for a folder of the cluster's own machine.
volume() { # NAME PATH
  k delete persistentvolumeclaim "$1" --ignore-not-found > /dev/null; k delete persistentvolume "ele-$1" --ignore-not-found > /dev/null
  k apply -f - > /dev/null <<< "{\"apiVersion\":\"v1\",\"kind\":\"PersistentVolume\",\"metadata\":{\"name\":\"ele-$1\"},\"spec\":{\"capacity\":{\"storage\":\"1Gi\"},
    \"accessModes\":[\"ReadOnlyMany\"],\"storageClassName\":\"\",\"claimRef\":{\"name\":\"$1\",\"namespace\":\"ele\"},\"hostPath\":{\"path\":\"$2\",\"type\":\"Directory\"}}}"
  k apply -f - > /dev/null <<< "{\"apiVersion\":\"v1\",\"kind\":\"PersistentVolumeClaim\",\"metadata\":{\"name\":\"$1\"},\"spec\":{\"accessModes\":[\"ReadOnlyMany\"],
    \"storageClassName\":\"\",\"volumeName\":\"ele-$1\",\"resources\":{\"requests\":{\"storage\":\"1Gi\"}}}}"
  k wait "persistentvolumeclaim/$1" --for=jsonpath='{.status.phase}'=Bound --timeout=30s > /dev/null || fail "the claim $1 is not bound"
}
unvolume() { for c in "$@"; do k delete persistentvolumeclaim "$c" > /dev/null; k delete persistentvolume "ele-$c" > /dev/null; done; }
# Wait until so many copies of an app serve.
serve() { for _ in $(seq 120); do [ "$($B status "$1" | grep -c ready)" = "$2" ] && return; sleep 0.5; done; fail "$1 does not run: $(k logs -l ele.app="$1" -c main)"; }
# Python and a shell on the nodes, for the servers and the attempts to get out.
P=python:3.13-alpine
images_there() {
  local i; for i in $P busybox:1.37; do
    docker image inspect "$i" > /dev/null 2>&1 || docker pull -q "$i" > /dev/null
    docker save --platform "$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}')" -o "$D/i.tar" "$i"
    kind load image-archive "$D/i.tar" --name "$C" > /dev/null 2>&1; rm "$D/i.tar"
  done
}
# A stand-in for a model server, and a Service in front of it. With a Secret, it wants the key `token` in that.
model_server() { # NAME [SECRET]
  python3 - EleCluster/fake-model.py $P "$@" <<'X' | k apply -f - > /dev/null
import json, sys
source, image, name, *secret = sys.argv[1:]
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": [
  {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "ele-" + name, "labels": {"serves": name}}, "spec": {
    "terminationGracePeriodSeconds": 0,
    "volumes": [{"name": "key", "secret": {"secretName": s}} for s in secret],
    "containers": [{"name": "main", "image": image, "imagePullPolicy": "Never", "args": ["python3", "-I", "-c", open(source).read(), name],
      "volumeMounts": [{"name": "key", "mountPath": "/key"} for s in secret],
      "readinessProbe": {"httpGet": {"path": "/", "port": 8080}, "periodSeconds": 1}}]}},
  {"apiVersion": "v1", "kind": "Service", "metadata": {"name": name}, "spec": {"selector": {"serves": name}, "ports": [{"port": 80, "targetPort": 8080}]}}]}))
X
}
