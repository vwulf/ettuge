#!/usr/bin/env bash
# Installs a pinned gVisor and tells Docker about it, as the runtime `runsc`. For CI on Linux x86_64; needs sudo.
set -euo pipefail
version=20261102
sum=2e6671bb2d033b871c5811ab57e16ac570988b0e0054c525f911cfaf191bab3ca4efb08e0a98daa4b9e7d248f9e5776ef2ef2f8a6b82d829646a42924c98bb05
dir=$(mktemp -d)
curl -sSfL -o "$dir/gvisor.tar.bz2" "https://storage.googleapis.com/gvisor/releases/release/$version/x86_64/gvisor.tar.bz2"
echo "$sum  $dir/gvisor.tar.bz2" | sha512sum -c -
sudo mkdir -p /opt/gvisor
sudo tar xjf "$dir/gvisor.tar.bz2" -C /opt/gvisor
sudo /opt/gvisor/runsc install
sudo systemctl restart docker
docker info | grep Runtimes
