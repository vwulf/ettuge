"""How often each search has the right passage among its first k.

    python3 found.py FOUND.jsonl        # the output of `lmproof-search answer`; reads items.json

Intervals are 95%, by resampling questions.
"""
import json
import random
import sys

items = {i["id"]: i for i in json.load(open("items.json"))}
found = [json.loads(line) for line in open(sys.argv[1])]
R = random.Random(1)
SEARCHES = ("words", "meaning", "joined", "reread")


def place(r, search):
    right = items[r["id"]]["right"]
    return r[search].index(right) if right in r[search] else 99


for s in ("squad", "ettuge", "ettuge-reworded"):
    rs = [r for r in found if items[r["id"]]["set"] == s]
    if not rs:
        continue
    places = {search: [place(r, search) for r in rs] for search in SEARCHES}
    for search in SEARCHES:
        print(f"{s:16}{len(rs):4}  {search:8}",
              *[f"in {k}: {sum(p < k for p in places[search]) / len(rs):4.0%}" for k in (1, 3, 5, 10, 20)], sep="  ")
    for k in (1, 5):
        gain = [(b < k) - (a < k) for a, b in zip(places["words"], places["reread"])]
        m = sorted(sum(R.choices(gain, k=len(gain))) / len(gain) for _ in range(2000))
        print(f"{'':22}words → reread, in {k}: {sum(gain) / len(gain):+.0%} ({m[50]:+.0%} to {m[1949]:+.0%})")
