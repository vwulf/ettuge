"""Builds extra.json, for phase 4: 200 more SQuAD questions, none of them in items.json, and 200
of TriviaQA's. The first 100 of those and all of SQuAD's are for tuning.

    python3 more_items.py squad.parquet trivia.parquet

trivia.parquet is rc.nocontext/validation-00000-of-00001.parquet of mandarjoshi/trivia_qa, SHA-256
48a5005c…201. Also writes the questions as `lmproof-search answer` reads them: those to look up
among SQuAD's passages (questions-squad.json) and among ettuge's (questions-ettuge.json).
"""
import collections
import json
import random
import sys

import pyarrow.parquet as pq

from score import contains, norm

R = random.Random(7)
old = json.load(open("items.json"))
asked = {i["question"] for i in old}
by = collections.defaultdict(list)
for r in pq.read_table(sys.argv[1]).to_pylist():
    a = sorted(set(r["answers"]["text"]))
    if 40 <= len(r["context"].split()) <= 200 and min(len(norm(x).split()) for x in a) in (1, 2, 3) \
            and r["question"] not in asked and not contains(r["question"], a):
        by[r["title"]].append((r["question"], a, r["context"]))
titles = sorted(by)
for t in titles:
    R.shuffle(by[t])
out = []
for i in range(200):
    q, a, c = by[titles[i % len(titles)]][i // len(titles)]
    out.append(dict(id=f"tune-{i}", set="tune", question=q, answers=a, right=c))
rows = [r for r in pq.read_table(sys.argv[2]).to_pylist() if len(r["question"].split()) <= 25]
R.shuffle(rows)
seen = set()
for r in rows:
    k = len(seen)
    a = sorted(set(r["answer"]["aliases"] + [r["answer"]["value"]]))
    if k < 200 and r["question"] not in seen and not contains(r["question"], a):
        seen.add(r["question"])
        out.append(dict(id=f"trivia-{k}", set="trivia-tune" if k < 100 else "trivia",
                        question=r["question"].strip(), answers=a, right=None))
json.dump(out, open("extra.json", "w"), ensure_ascii=False, indent=1)
for name, sets in (("squad", ("squad", "tune", "trivia-tune")), ("ettuge", ("ettuge", "ettuge-reworded", "trivia"))):
    json.dump([dict(id=i["id"], question=i["question"]) for i in old + out if i["set"] in sets],
              open(f"questions-{name}.json", "w"), ensure_ascii=False)
