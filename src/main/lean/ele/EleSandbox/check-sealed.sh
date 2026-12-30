#!/usr/bin/env bash
# Sealed programs: what their effect rows say is what their containers get.
# Each refusal has a twin that succeeds, so that it is not a refusal by mistake.
set -euo pipefail
cd "$(dirname "$0")/.."
B=.lake/build/bin/ele-sandbox
A=.lake/build/bin/ele-ai
D=$(mktemp -d); chmod 755 "$D"; mkdir -m 777 "$D/share"; mkdir "$D/www"; echo hello > "$D/www/index.html"
python3 -m http.server 8099 --bind 0.0.0.0 -d "$D/www" > /dev/null 2>&1 & server=$!
trap 'kill $server' EXIT
sleep 1
G=$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')
has() { grep -qF -- "$2" <<< "$1" || { echo "FAIL: wanted '$2' in: $1"; exit 1; }; echo "ok    $3"; }

has "$($B quiet-outside "$G" 8099)" "phoned home" "with no container, a handler can do what its row does not say"
out=$($B quiet "$G" 8099)
has "$out" "could not phone home" "in its container, it cannot"
has "$out" "nothing to see here, port 8099" "and the program itself still works"
has "$($B web "http://$G:8099/")" "status 200" "a program with Http in its row has the network"
if ELE_SHARE= $B note hi 2> "$D/err"; then echo "FAIL: note ran with no folder"; exit 1; fi
has "$(cat "$D/err")" "ELE_SHARE" "a program with files says that it needs a folder"
has "$(ELE_SHARE=$D/share $B note hi there)" "note.txt" "a program with Files in its row has the folder"
has "$(cat "$D/share/note.txt")" "hi there" "and writes to it"
has "$(ELE_SHARE=$D/share $B quiet --permissions)" "files: none" "one without gets none, whatever is shared"

call() { timeout 60 $A mcp-tools --call run_code "$1" -- $A mcp-sandbox "${@:2}" | tail -1; }
has "$(call '{"script":"echo $((6*7)); cat","stdin":"in"}')" '42\nin' "a model's script runs (run_code over MCP)"
try="{\"script\":\"bash -c '(exec 3<>/dev/tcp/$G/8099) && echo online || echo offline'\"}"
has "$(call "$try" --net)" "online" "with --net it has the network"
has "$(call "$try")" "offline" "without, it does not"
has "$(call '{"script":"cat /work/note.txt; echo x > /work/note.txt"}' --share "$D/share")" "Read-only file system" "and changes nothing in a shared folder"
has "$(cat "$D/share/note.txt")" "hi there" "which is as it was"
test -z "$(docker ps -aq --filter 'name=^/?ele-[0-9]')" || { echo "FAIL: containers left"; exit 1; }
echo "all held${ELE_SANDBOX_RUNTIME:+, with $ELE_SANDBOX_RUNTIME}"
