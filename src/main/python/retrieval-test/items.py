"""Builds items.json: 200 SQuAD questions spread over its 48 articles, and the 60 of
questions.txt in both wordings, each with the passages of every condition.

    python3 items.py squad.parquet        # see README.md for where to get it
"""
import collections
import glob
import json
import math
import os
import random
import sys

import pyarrow.parquet as pq

from paras import paras
from score import contains, norm

HERE = os.path.dirname(os.path.abspath(__file__))
PAGES = os.path.join(HERE, "../../md/")
R = random.Random(0)


class BM25:
    def __init__(self, docs):
        self.tf = [collections.Counter(norm(d).split()) for d in docs]
        self.len = [sum(c.values()) for c in self.tf]
        self.avg = sum(self.len) / len(docs)
        df = collections.Counter(w for c in self.tf for w in c)
        self.idf = {w: math.log(1 + (len(docs) - d + .5) / (d + .5)) for w, d in df.items()}

    def rank(self, q):
        words = set(norm(q).split())
        score = [sum(self.idf.get(w, 0) * c[w] * 2.2 / (c[w] + 1.2 * (.25 + .75 * n / self.avg)) for w in words)
                 for c, n in zip(self.tf, self.len)]
        return sorted(range(len(score)), key=lambda i: -score[i])


def add(items, name, rows, docs):
    index, where = BM25(docs), {d: i for i, d in enumerate(docs)}
    ranks_of = collections.defaultdict(list)
    for r in rows:
        for key in ("question", "reworded") if "reworded" in r else ("question",):
            g, ranks = where[r["passage"]], index.rank(r[key])
            ranks_of[key].append(ranks.index(g))
            # the wrong passages are the closest ones by keyword that do not hold the answer
            near = [i for i in ranks if i != g and not contains(docs[i], r["answers"])]
            order = near[:4] + [g]
            R.shuffle(order)
            top5 = [docs[i] for i in ranks[:5]]
            items.append(dict(
                id=f"{name}-{len(items)}", set=name + ("-reworded" if key == "reworded" else ""),
                question=r[key], answers=r["answers"], right=r["passage"], wrong=docs[near[0]],
                five=[docs[i] for i in order], where=order.index(g),
                top5=top5, rev5=top5[::-1], top1=top5[:1]))
    for key, found in ranks_of.items():
        print(f"{name} {key}: BM25 has the right passage first {sum(x < 1 for x in found) / len(found):.0%}, "
              f"in its first five {sum(x < 5 for x in found) / len(found):.0%}, of {len(docs)} passages")


def main():
    items = []
    squad = pq.read_table(sys.argv[1]).to_pylist()
    by = collections.defaultdict(list)
    for r in squad:
        if 40 <= len(r["context"].split()) <= 200 and \
                min(len(norm(a).split()) for a in r["answers"]["text"]) in (1, 2, 3):
            by[r["title"]].append(r)
    titles = sorted(by)
    for t in titles:
        R.shuffle(by[t])
    rows = []
    for i in range(200):
        r = by[titles[i % len(titles)]][i // len(titles)]
        rows.append(dict(passage=r["context"], question=r["question"], answers=sorted(set(r["answers"]["text"]))))
    add(items, "squad", rows, sorted({r["context"] for r in squad}))

    pages = [p for d in ("pl", "kannada/eke", "deep-dives/textbooks") for p in sorted(glob.glob(f"{PAGES}{d}/*.md"))]
    docs = sorted({p for f in pages for p in paras(f)})
    rows, here = [], []
    for line in open(os.path.join(HERE, "questions.txt"), encoding="utf-8"):
        line = line.rstrip("\n")
        if line.startswith("@"):
            here = paras(PAGES + line[2:])
        elif line and not line.startswith("#"):
            snippet, answers, q, reworded = line.split("|")
            found, answers = [p for p in here if snippet in p], answers.split(";")
            assert len(found) == 1 and contains(found[0], answers), line
            rows.append(dict(passage=found[0], answers=answers, question=q, reworded=reworded))
    add(items, "ettuge", rows, docs)
    # squad-150 has one of its answers in its question
    items = [i for i in items if not contains(i["question"], i["answers"])]
    json.dump(items, open("items.json", "w"), ensure_ascii=False, indent=1)


main()
