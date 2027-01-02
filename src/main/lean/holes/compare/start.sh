#!/usr/bin/env bash
# The pod's start command: pod.sh, then the pod is removed. After a failure it waits 15 minutes for somebody to mend it
# and `touch /root/again`. MINUTES is the limit for all of it.
here=$(cd "$(dirname "$0")" && pwd); end=$(($(date +%s) + ${MINUTES:-285} * 60))
while left=$((end - $(date +%s))); [ "$left" -gt 0 ]; do
  KEEP=1 timeout -k 30 "$left" "$here/pod.sh" && break
  for _ in $(seq 90); do [ -e /root/again ] && break; sleep 10; done
  [ -e /root/again ] || break
  rm -f /root/again; git -C "$here" pull -q --ff-only
done
sync
for _ in 1 2 3 4 5; do runpodctl pod delete "$RUNPOD_POD_ID" && exit; runpodctl pod stop "$RUNPOD_POD_ID" && exit; sleep 20; done
