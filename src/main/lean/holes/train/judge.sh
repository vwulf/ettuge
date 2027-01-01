#!/usr/bin/env bash
# Judges a training run's answers on a machine without a GPU. Started by holes-judge.yml.
#
#   judge.sh run BATCH…     each batch from the volume, verdicts back to it, then the scores
#   judge.sh trial          answers in the repository whose verdicts are known
#   judge.sh trial-mathlib  the original proofs of some Mathlib problems, and the same with a `sorry`
#
# Run in the folder of the package, with problems.jsonl and $CUT in place.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# The keys to the volume leave the environment here, and only volume.sh is given them. The
# judge's containers get none of this script's environment in any case.
key=${VOLUME_KEY:-} secret=${VOLUME_SECRET:-}; unset VOLUME_KEY VOLUME_SECRET
volume() { AWS_ACCESS_KEY_ID=$key AWS_SECRET_ACCESS_KEY=$secret "$here/volume.sh" "$@"; }
BOX=${BOX-debian:stable-slim}   # Empty judges without containers: only for answers that are trusted.

judge() { # ANSWERS.gz VERDICTS.gz
  gunzip -c "$1" > answers.jsonl
  # The same answer to the same problem is judged once. Many tries repeat.
  python3 - <<'P'
import json
first, again = {}, []
for l in open("answers.jsonl"):
    a = json.loads(l)
    again.append((a["by_"], first.setdefault((a["id"], a["answer"]), a)["by_"], a["id"]))
with open("once.jsonl", "w") as f:
    for a in first.values():
        f.write(json.dumps(a, ensure_ascii=False) + "\n")
json.dump(again, open("again.json", "w"))
print(f"{len(again)} answers, {len(first)} different")
P
  time .lake/build/bin/holes judge --root "$CUT" problems.jsonl once.jsonl --ms 30000 --chunk 20 \
    ${BOX:+--box "$BOX"} --out judged.jsonl
  OUT=$2 python3 - <<'P'
import gzip, json, os
got = {(v["id"], v["by_"]): v for v in map(json.loads, open("judged.jsonl"))}
with gzip.open(os.environ["OUT"], "wt") as f:
    for by, first, i in json.load(open("again.json")):
        f.write(json.dumps({**got[(i, first)], "by_": by}, ensure_ascii=False) + "\n")
P
}

case $1 in
  trial)
    python3 - <<'P'
import gzip, json
rows = [r for r in map(json.loads, gzip.open("data/context.jsonl.gz")) if r["by_"].startswith("file-4b#")]
with gzip.open("trial.jsonl.gz", "wt") as f:
    for r in rows:
        f.write(json.dumps({k: r[k] for k in ("id", "by_", "answer")}) + "\n")
json.dump({r["id"] + r["by_"]: r["ok"] for r in rows}, open("known.json", "w"))
P
    judge trial.jsonl.gz trial-verdicts.jsonl.gz
    python3 - <<'P'
import gzip, json
known = json.load(open("known.json"))
got = {v["id"] + v["by_"]: v["ok"] for v in map(json.loads, gzip.open("trial-verdicts.jsonl.gz"))}
assert got == known, [k for k in known if got.get(k) != known[k]]
print(len(got), "verdicts, all as known")
P
    python3 "$here/score.py" --problems problems.jsonl trial-verdicts.jsonl.gz ;;
  trial-mathlib)
    python3 - <<'P'
import gzip, json, random
ps = [p for p in map(json.loads, open("problems.jsonl")) if p["pkg"] == "mathlib"]
# Whole files, since most of the time goes into opening a file and not into the proofs.
files = sorted({p["file"] for p in ps})
few = set(random.Random(0).sample(files, 60))
with gzip.open("trial.jsonl.gz", "wt") as f:
    for p in ps:
        if p["file"] in few:
            f.write(json.dumps({"id": p["id"], "by_": "original", "answer": p["reference"]}) + "\n")
            f.write(json.dumps({"id": p["id"], "by_": "sorry", "answer": "sorry"}) + "\n")
P
    judge trial.jsonl.gz trial-verdicts.jsonl.gz
    python3 - <<'P'
import gzip, json
got = [json.loads(l) for l in gzip.open("trial-verdicts.jsonl.gz")]
wrong = [v for v in got if v["ok"] != (v["by_"] == "original")]
assert got and not wrong, (len(wrong), wrong[:5])
print(len(got), "verdicts, all as they should be")
P
    ;;
  run)
    shift; judged=()
    for b in "$@"; do
      echo "waiting for $b"
      volume get "holes-train/$RUN/outbox/$b.jsonl.gz" "$b.jsonl.gz" "${WAIT:-200}"
      judge "$b.jsonl.gz" "$b-verdicts.jsonl.gz"
      volume put "$b-verdicts.jsonl.gz" "holes-train/$RUN/inbox/$b.jsonl.gz"
      judged+=("$b-verdicts.jsonl.gz")
      python3 "$here/score.py" --problems problems.jsonl "${judged[@]}" | tee score.md
    done
    cat score.md >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    volume get "holes-train/$RUN/times.jsonl" times.jsonl && cat times.jsonl
    # Artifacts are not readable from every place the analysis runs; the job log is.
    echo "BEGIN-DATA"; cat "${judged[@]}" | gunzip -c | gzip -9 | base64 -w 0; echo; echo "END-DATA" ;;
esac
