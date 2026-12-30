"""Scores answer files: python3 table.py NAME=A.jsonl[,B.jsonl] ...

An answer is right when it holds one of the accepted answers as whole words (score.py).
Intervals are 95%, by resampling questions.
"""
import json
import random
import sys

from score import contains

items = {i["id"]: i for i in json.load(open("items.json"))}
CONDS = ["none", "right", "wrong", "top1", "top5", "rev5", "five", "joined1", "reread1", "reread5"]
R = random.Random(1)


def interval(xs):
    m = sorted(sum(R.choices(xs, k=len(xs))) / len(xs) for _ in range(2000))
    return f"{m[50]:+.0%} to {m[1949]:+.0%}"


for arg in sys.argv[1:]:
    name, files = arg.split("=")
    ok = {}
    for f in files.split(","):
        for line in open(f):
            r = json.loads(line)
            if r["id"] in items:
                ok[r["id"], r["cond"]] = contains(r["out"], items[r["id"]]["answers"])
    for s in ("squad", "ettuge", "ettuge-reworded"):
        ids = [i for i in items if items[i]["set"] == s]
        # the same questions in every column (--half leaves some out)
        ids = [i for i in ids if all((i, c) in ok for c in CONDS if any(k[1] == c for k in ok))]
        have = [c for c in CONDS if ids and (ids[0], c) in ok]
        print(f"{name:6}{s:16}{len(ids):4}", *[f"{c} {sum(ok[i, c] for i in ids) / len(ids):.0%}" for c in have], sep="  ")
        pairs = [("none", "right"), ("right", "top1"), ("top1", "top5"), ("top5", "rev5"),
                 ("top1", "reread1"), ("top5", "reread5")]
        print(" " * 28, *[f"{a}→{b} {interval([ok[i, b] - ok[i, a] for i in ids])}" for a, b in pairs
                          if a in have and b in have], sep="  ")
        if "five" in have:
            print(" " * 28, "right passage at place 1..5 of five:",
                  *[f"{sum(ok[i, 'five'] for i in ids if items[i]['where'] == w)}/{sum(items[i]['where'] == w for i in ids)}" for w in range(5)])
