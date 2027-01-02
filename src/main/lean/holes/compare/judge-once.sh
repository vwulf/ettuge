#!/usr/bin/env bash
# judge-once.sh ANSWERS VERDICTS: `holes judge` in containers, the same answer to the same problem only once. Run in the package's folder.
set -euo pipefail
python3 - "$1" <<'P2'
import json, sys
first, again = {}, []
for l in open(sys.argv[1]):
    a = json.loads(l); again.append((a["by_"], first.setdefault((a["id"], a["answer"]), a)["by_"], a["id"]))
open("once.jsonl", "w").writelines(json.dumps(a, ensure_ascii=False) + "\n" for a in first.values())
json.dump(again, open("again.json", "w")); print(f"{len(again)} answers, {len(first)} different")
P2
.lake/build/bin/holes judge --root "$CUT" problems.jsonl once.jsonl --ms 30000 --chunk 20 ${BOX---box debian:stable-slim} --out judged.jsonl
python3 - "$2" <<'P2'
import json, sys
got = {(v["id"], v["by_"]): v for v in map(json.loads, open("judged.jsonl"))}
open(sys.argv[1], "w").writelines(json.dumps({**got[(i, first)], "by_": by}, ensure_ascii=False) + "\n" for by, first, i in json.load(open("again.json")))
P2
