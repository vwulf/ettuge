#!/usr/bin/env bash
# lean-checkpoint's own test: collect the sample page and compare the summary.
# Needs lean and lake on PATH (Lean v4.36.0).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
(cd "$here/.." && lake build -q)
bin="$here/../.lake/build/bin/lean-checkpoint"
out="$(mktemp -d)"
set +e
"$bin" collect "$here/sample/Sample.lean" --paper "$here/sample/sample-paper.tex" --out "$out/report.json" --html "$out/review.html" 2> "$out/summary.txt"
code=$?
set -e
cat "$out/summary.txt"
[ "$code" = 1 ] || { echo "expected exit 1 (one checkpoint fails), got $code"; exit 1; }
expect() { grep -qF -- "$1" "$out/summary.txt" || { echo "missing: $1"; exit 1; }; }
expect "[pass] [signed-off] triangle-numbers"
expect "[pass] [changed] gausss-formula"
expect "[fail] [open] a-wrong-expectation"
expect "[warn] [open] an-unfinished-proof"
grep -q '"text": "\\"outside\\""' "$out/report.json" || { echo "the message after the Notes heading should be outside every checkpoint"; exit 1; }
grep -q 'mathrm{triangle}(n) = n' "$out/report.json" || { echo "two_mul_triangle's statement should be typeset by LeanTeX"; exit 1; }
grep -q '"title": "Gauss"' "$out/report.json" || { echo "two_mul_triangle should be matched to the paper's Theorem (Gauss)"; exit 1; }
grep -q '"\\\\tri"' "$out/report.json" || { echo "the paper's macros should be in the report"; exit 1; }
grep -q 'id="report">{' "$out/review.html" || { echo "the report was not embedded in the page"; exit 1; }
python3 "$here/serve.py"
echo "ok"
