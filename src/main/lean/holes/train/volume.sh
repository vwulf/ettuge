#!/usr/bin/env bash
# Moves files between this machine and a Runpod network volume, without a pod.
#
#   volume.sh get REMOTE LOCAL [MINUTES]    waits up to MINUTES for the file to be there
#   volume.sh put LOCAL REMOTE
#
# Needs VOLUME, DATACENTER (such as EU-RO-1) and a Runpod S3 key in AWS_ACCESS_KEY_ID and
# AWS_SECRET_ACCESS_KEY. ENDPOINT replaces the address, for a trial.
set -euo pipefail
dc=$(echo "$DATACENTER" | tr '[:upper:]' '[:lower:]')
s3() { aws s3 --endpoint-url "${ENDPOINT:-https://s3api-$dc.runpod.io}" --region "$DATACENTER" "$@"; }
errors=$(mktemp)
case $1 in
  get)
    end=$(($(date +%s) + ${4:-0} * 60))
    until s3 cp --only-show-errors "s3://$VOLUME/$2" "$3.part" 2> "$errors"; do
      # A wrong key will not come right by waiting.
      grep -qiE "404|not found|NoSuchKey|does not exist" "$errors" || { cat "$errors" >&2; exit 2; }
      [ "$(date +%s)" -lt "$end" ] || { echo "$2 did not appear" >&2; exit 1; }
      sleep 15
    done
    mv "$3.part" "$3" ;;
  # The pod might see a file while it is still arriving, so it arrives under another name.
  put)
    s3 cp --only-show-errors "$2" "s3://$VOLUME/$3.part"
    s3 mv --only-show-errors "s3://$VOLUME/$3.part" "s3://$VOLUME/$3" ;;
  *) echo "get or put" >&2; exit 2 ;;
esac
