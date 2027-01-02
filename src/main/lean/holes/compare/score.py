#!/usr/bin/env python3
"""The tables: for each model, problems solved by any of the first 1, 8 and 32 tries, and by a try on average.

  score.py VERDICTS ...      of check.py (miniF2F) or `holes judge` on unpack.py's answers, and its .none file
"""
import collections, sys
from forms import HERE  # noqa: F401, it makes `plan` known
from plan import read

got = collections.defaultdict(lambda: collections.defaultdict(dict))
for f in sys.argv[1:]:
    for v in read(f):
        if "by_" in v:
            name, how, key, k = v["by_"].split("|")
            got["our held-out holes", f"{name}, {how}"][key][int(k)] = v["ok"]
        else:
            got[f"miniF2F, Lean {v['lean']}", v["name"]][v["key"]][v["try"]] = v["ok"]
            got[f"miniF2F, Lean {v['lean']}, native_decide allowed", v["name"]][v["key"]][v["try"]] = v["compiled"]
last = None
for (where, name), ps in sorted(got.items()):
    if where != last:
        print(f"\n| {where} | problems | 1 try | 8 tries | 32 tries | a try, on average |\n|---|---|---|---|---|---|"); last = where
    tries = min(len(p) for p in ps.values())
    cell = lambda n: f"{sum(any(ok for k, ok in p.items() if k < n) for p in ps.values())}" if tries >= n else ""
    print(f"| {name} | {len(ps)} | {cell(1)} | {cell(8)} | {cell(32)} | {sum(sum(p.values()) / len(p) for p in ps.values()):.1f} |")
