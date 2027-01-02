#!/usr/bin/env python3
"""Answers to the held-out holes, from `ask.py`, in the form `holes judge` reads.

  unpack.py --root CUT --out answers.jsonl ANSWERS.jsonl.gz ...

Answers that are no answer, such as a changed statement, go to answers.jsonl.none, and count as wrong.
"""
import argparse, json
from forms import HERE, Holes
from plan import read

a = argparse.ArgumentParser()
a.add_argument("answers", nargs="+"); a.add_argument("--root", required=True); a.add_argument("--out", required=True)
a = a.parse_args()
s = Holes(HERE.parent / "data" / "problems.jsonl.gz", a.root)
by = {p["id"]: p for p in s.problems}
with open(a.out, "w") as out, open(a.out + ".none", "w") as none:
    for r in (r for f in a.answers for r in read(f) if r["set"] == "holes"):
        i, got = s.answer(by[r["key"]], r["how"], r["text"])
        who = f"{r['name']}|{r['how']}|{r['key']}|{r['try']}"
        (out if i else none).write(json.dumps({"id": i, "by_": who, "answer": got} if i else {"by_": who, "ok": False, "why": got}, ensure_ascii=False) + "\n")
