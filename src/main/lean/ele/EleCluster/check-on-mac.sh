#!/usr/bin/env bash
# The checks on a real cluster, on a machine that has Docker and nothing else, such as a Mac.
#
#   EleCluster/check-on-mac.sh [cluster] [data] [services] [serve] [secrets]      all five, if none is named
#
# A sealed program has to be built on Linux. So Ele is built in a Linux container, and that one
# also has kind, kubectl and the checks. The cluster is made next to it by the same Docker, has
# a name of its own, and is taken away at the end, with every image and container made here.
# What Docker downloaded stays, and so does the build, for the next time: `--clean` removes both.
set -euo pipefail
cd "$(dirname "$0")/../.."   # the folder with ele and ledger
C=ele-mac-check
BOX=$C-box
LEAN=$(cat ele/lean-toolchain)
KIND=v0.33.0
KIND_arm64=20022bee6cfcd5086cb7234d218e3454e6090022f2a8f55d1fa7fcf42c3867a2
KIND_amd64=aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d

command -v docker > /dev/null || { echo "Docker is not installed"; exit 2; }
docker info > /dev/null 2>&1 || { echo "Docker does not answer: is it started?"; exit 2; }
if [ "${1:-}" = --clean ]; then
  docker volume rm -f $C-build > /dev/null; docker image rm -f $BOX > /dev/null; echo "removed"; exit
fi
[ $# -gt 0 ] || set -- cluster data services serve secrets
for c in "$@"; do [ -f "ele/EleCluster/check-$c.sh" ] && [ "$c" != on-mac ] || { echo "no check called $c"; exit 2; }; done
arch=$(docker version --format '{{.Server.Arch}}')
case $arch in arm64) sum=$KIND_arm64 ;; amd64) sum=$KIND_amd64 ;; *) echo "no kind for $arch"; exit 2 ;; esac
echo "here: $(uname -sm); Docker's Linux: $(docker info --format '{{.KernelVersion}} {{.Architecture}}, {{.NCPU}} CPUs, {{.MemTotal}} bytes of memory')"
if docker container inspect $BOX > /dev/null 2>&1 || docker container inspect $C-control-plane > /dev/null 2>&1; then
  echo "another run is going on, or was cut off: docker rm -f $BOX $C-control-plane"; exit 2
fi

ours() { docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E '^(ele-sealed/.*|ele-gate:1)$' | sort || true; }
before=$(ours)
net=$(docker network ls -q --filter name='^kind$')
tidy() {
  docker rm -fv $BOX $C-control-plane > /dev/null 2>&1 || true
  [ -n "$net" ] || docker network rm kind > /dev/null 2>&1 || true
  # Only what was not there before.
  comm -13 <(echo "$before") <(ours) | while read -r i; do [ -z "$i" ] || docker image rm "$i" > /dev/null 2>&1 || true; done
}
trap tidy EXIT

docker build -q -t $BOX - > /dev/null <<X
FROM docker:29-cli AS cli
FROM ubuntu:24.04
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates curl git gcc libc6-dev libcurl4t64 python3 > /dev/null
COPY --from=cli /usr/local/bin/docker /usr/local/bin/docker
RUN curl -fsSLo /usr/local/bin/kind https://github.com/kubernetes-sigs/kind/releases/download/$KIND/kind-linux-$arch && echo "$sum  /usr/local/bin/kind" | sha256sum -c - && chmod +x /usr/local/bin/kind
RUN curl -fsSL https://github.com/leanprover/elan/releases/latest/download/elan-\$(uname -m)-unknown-linux-gnu.tar.gz | tar -xzC /tmp && /tmp/elan-init -y --default-toolchain $LEAN > /dev/null && /root/.elan/bin/lean --version
ENV PATH=/root/.elan/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
X
echo "the box with the tools is built"

# It speaks to the Docker that it runs in.
docker run -d --init --name $BOX -v /var/run/docker.sock:/var/run/docker.sock -v $C-build:/w -e ELE_CLUSTER=$C $BOX sleep infinity > /dev/null
box() { docker exec -i -w /w/ele $BOX "$@"; }
docker exec $BOX sh -c 'mkdir -p /w/ele && cd /w && find . -mindepth 1 -maxdepth 2 ! -path ./ele ! -path ./ele/.lake ! -path ./ledger -exec rm -rf {} +'
COPYFILE_DISABLE=1 tar --exclude .lake -cf - ele ledger | docker exec -i -w /w $BOX tar --no-same-owner -xf -
t=$SECONDS
box lake build ele-cluster
echo "Ele is built ($((SECONDS - t)) s): $(box sh -c 'od -An -tx1 -j18 -N1 .lake/build/bin/ele-cluster | sed "s/ b7/for arm64/; s/ 3e/for amd64/"')"

box kind create cluster --name $C --wait 180s
# From in here the cluster is at its own address, not at a port of the Mac.
docker network connect kind $BOX
box sh -c "docker cp -q --follow-link $C-control-plane:/usr/bin/kubectl /usr/local/bin/kubectl && kind export kubeconfig --internal --name $C && kubectl --context kind-$C version && kubectl --context kind-$C get nodes -o wide"

for c in "$@"; do
  echo "== check-$c.sh"
  t=$SECONDS
  box "EleCluster/check-$c.sh"
  echo "== check-$c.sh passed ($((SECONDS - t)) s)"
done
