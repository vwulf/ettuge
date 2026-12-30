"""The questions of items.json and extra.json among up to a million passages, instead of thousands.

    python3 bigger.py collect SQUAD.parquet MINILM_DIR WIKI.parquet...   # texts, vectors and questions
    python3 bigger.py read RERANK_DIR SPAN_DIR                           # both readers, on what was found
    python3 bigger.py report                                             # the tables
    python3 bigger.py replies                                            # replies-in.jsonl, for `lmproof-search replies`
    python3 bigger.py answers NAME=OUT.jsonl...                          # its output, scored
    python3 bigger.py memory NAME=OUT.jsonl,TRIVIA.jsonl...              # the trivia questions, looked up and from
                                                                         # memory: TRIVIA is in_use.py's trivia run

Between `collect` and `read`, for each NAME of STORES, `lmproof-search import store-NAME NAME.jsonl NAME.raw`
and `lmproof-search find store-NAME questions.json NAME.find 100`.

WIKI: files of maloyan/wikipedia-22-12-en-embeddings-all-MiniLM-L6-v2, passages of the English Wikipedia
of December 2022 with vectors, the most read articles first. The vectors are those that lmproof-search's
own encoder gives (cosine 1.0 on 60 of them).

A passage "holds" an answer if an accepted one is in it as whole words. In a large collection the
question's own passage is not the only one that does, so both are counted.
"""
import collections
import glob
import json
import os
import random
import sys

from paras import paras
from score import contains

HERE = os.path.dirname(os.path.abspath(__file__))
STORES = dict(own=0, k30=30000, k300=300000, all=None, wiki=None)  # Wikipedia passages beside the original ones
SETS = ("squad", "ettuge", "ettuge-reworded", "tune", "tune-reworded", "trivia", "trivia-tune")
WEIGHT, LEAST = 0.25, 5  # as in lmproof-search


def lines(path):
    return [json.loads(line) for line in open(path)]


def questions():
    items = {i["id"]: dict(id=i["id"], set=i["set"], question=i["question"], answers=i["answers"], right=i["right"])
             for f in ("items.json", "extra.json") for i in json.load(open(f))}
    for line in open(f"{HERE}/reworded.txt"):
        if line[0] != "#":
            n, q = line.rstrip("\n").split("|")
            items[f"tune-{n}-r"] = dict(items[f"tune-{n}"], id=f"tune-{n}-r", set="tune-reworded", question=q)
    return items


def collect(squad, model, wiki):
    import numpy as np
    import pyarrow.parquet as pq
    import torch
    from transformers import AutoModel, AutoTokenizer
    own = {}
    for r in pq.read_table(squad).to_pylist():
        own.setdefault(r["context"], "squad/" + r["title"])
    pages = os.path.join(HERE, "../../md/")
    for d in ("pl", "kannada/eke", "deep-dives/textbooks"):
        for f in sorted(glob.glob(f"{pages}{d}/*.md")):
            for p in paras(f):
                own.setdefault(p, "ettuge/" + f[len(pages):])
    assert all(q["right"] in own for q in questions().values() if q["right"])
    tok, net = AutoTokenizer.from_pretrained(model), AutoModel.from_pretrained(model).eval()
    texts, vectors = list(own), np.zeros((len(own), 384), np.float32)
    order = sorted(range(len(texts)), key=lambda i: len(texts[i]))
    for a in range(0, len(order), 64):
        x = tok([texts[i] for i in order[a:a + 64]], padding=True, truncation=True, max_length=256, return_tensors="pt")
        with torch.inference_mode():
            h = net(**x).last_hidden_state
        vectors[order[a:a + 64]] = (h * x.attention_mask[..., None]).sum(1).numpy()
    cols = [pq.read_table(f, columns=["title", "text", "emb"]) for f in wiki]
    title, text = ([t for c in cols for t in c.column(k).to_pylist()] for k in ("title", "text"))
    emb = np.concatenate([k.flatten().to_numpy(zero_copy_only=False) for c in cols for k in c.column("emb").chunks])
    emb = emb.reshape(-1, 384).astype(np.float32)
    assert len(emb) == len(text)
    seen, keep = set(own), []
    for i, t in enumerate(text):
        if t not in seen:
            seen.add(t)
            keep.append(i)
    random.Random(1).shuffle(keep)  # so that each smaller collection is a sample, and part of the larger
    rows = [json.dumps(dict(page=p, text=t), ensure_ascii=False) + "\n" for t, p in own.items()]
    rows += [json.dumps(dict(page="wikipedia/" + title[i], text=text[i]), ensure_ascii=False) + "\n" for i in keep]
    v = np.concatenate([vectors, emb[keep]])
    v = np.rint(v / np.linalg.norm(v, axis=1, keepdims=True) * 32767).astype("<i2")
    for name, n in STORES.items():
        part = slice(len(own), None) if name == "wiki" else slice(0, None if n is None else len(own) + n)
        open(name + ".jsonl", "w").writelines(rows[part])
        v[part].tofile(name + ".raw")
    json.dump(dict(own=len(own)), open("counts.json", "w"))
    json.dump(list(questions().values()), open("questions.json", "w"), ensure_ascii=False)
    print(f"{len(own)} original passages, {len(keep)} of Wikipedia's from {len({title[i] for i in keep})} articles")


class Run:
    """What was found, by passage numbers of the collection `all`, and the readers' scores."""

    def __init__(self, scored=True):
        self.texts = [r["text"] for r in lines("all.jsonl")]
        n = json.load(open("counts.json"))["own"]
        self.q = questions()
        where = {t: i for i, t in enumerate(self.texts[:n])}
        self.right = {i: where.get(q["right"]) for i, q in self.q.items()}
        self.found = {s: {r["id"]: {k: [x + (n if s == "wiki" else 0) for x in r[k]] for k in ("words", "meaning", "joined")}
                          for r in lines(s + ".find")} for s in STORES}
        self.scores = {i: {int(k): v for k, v in d.items()} for i, d in json.load(open("scores.json")).items()} if scored else {}
        self.of = {s: [i for i, q in self.q.items() if q["set"] == s] for s in SETS}

    def pool(self, i, store, search="joined", size=20, out=False):
        """What is read; with `out`, as if the question's own passage were not in the collection."""
        return [k for k in self.found[store][i][search] if not (out and k == self.right[i])][:size]

    def first(self, i, ks):
        return sorted(ks, key=lambda k: -self.scores[i][k][0])[:5]

    def best(self, i, *a, **kw):
        ks = self.first(i, self.pool(i, *a, **kw))
        return max((self.scores[i][k][0] + WEIGHT * self.scores[i][k][1], k) for k in ks)

    def holds(self, i, k):
        return contains(self.texts[k], self.q[i]["answers"])


POOLS = [dict(store=s, out=o) for s in STORES for o in (False, True)] + \
    [dict(store=s, search=x) for s in ("own", "all") for x in ("words", "meaning")] + [dict(store="all", size=n) for n in (40, 100)]


def read(rerank, span):
    import torch
    from transformers import AutoModelForQuestionAnswering, AutoModelForSequenceClassification, AutoTokenizer
    run = Run(scored=False)

    def score(path, cls, pairs):
        tok, net, out = AutoTokenizer.from_pretrained(path), cls.from_pretrained(path).eval(), {}
        pairs = sorted(pairs, key=lambda p: (len(run.texts[p[1]]), p))
        with torch.inference_mode(), torch.autocast("cpu", dtype=torch.bfloat16):
            for a in range(0, len(pairs), 32):
                b = pairs[a:a + 32]
                x = tok([run.q[i]["question"] for i, _ in b], [run.texts[k] for _, k in b], padding=True,
                        truncation="only_second", max_length=512, return_tensors="pt")
                o = net(**x)
                if cls is AutoModelForSequenceClassification:
                    out.update(zip(b, o.logits.float().reshape(-1).tolist()))
                    continue
                for j, p in enumerate(b):
                    s, e = o.start_logits[j].float(), o.end_logits[j].float()
                    outside = torch.tensor([t != 1 for t in x.encodings[j].sequence_ids])
                    none, s, e = s[0] + e[0], s.masked_fill(outside, -1e9), e.masked_fill(outside, -1e9)
                    # an answer has at most 21 tokens
                    spans = (s[:, None] + e[None]).masked_fill(~torch.ones(len(s), len(s), dtype=bool).triu().tril(20), -1e9)
                    out[p] = float(spans.max() - none)
        return out
    once = score(rerank, AutoModelForSequenceClassification, {(i, k) for i in run.q for p in POOLS for k in run.pool(i, **p)})
    run.scores = collections.defaultdict(dict)
    for (i, k), v in once.items():
        run.scores[i][k] = [v, None]
    twice = score(span, AutoModelForQuestionAnswering, {(i, k) for i in run.q for p in POOLS for k in run.first(i, run.pool(i, **p))})
    for (i, k), v in twice.items():
        run.scores[i][k][1] = v
    json.dump(run.scores, open("scores.json", "w"))
    print(f"{len(once)} pairs read, {len(twice)} of them twice")


def share(xs):
    xs = list(xs)
    return f"{100 * sum(xs) / len(xs):4.0f}%"


def gain(a, b):
    d, r = [y - x for x, y in zip(a, b)], random.Random(1)
    m = sorted(sum(r.choices(d, k=len(d))) / len(d) for _ in range(2000))
    return f"{100 * sum(d) / len(d):+.0f} ({100 * m[50]:+.0f} to {100 * m[1949]:+.0f})"


def report():
    run = Run()
    print("own passage among the first 1, 5, 20, 100 | after reading the joined 20: own first, first holds an answer")
    for s in SETS[:5]:
        for store in STORES:
            if store != "wiki":
                row = []
                for search in ("words", "meaning", "joined"):
                    row.append(search + "".join(share(run.right[i] in run.pool(i, store, search, n) for i in run.of[s]) for n in (1, 5, 20, 100)))
                b = [(i, run.best(i, store)[1]) for i in run.of[s]]
                print(f"{s:16}{store:5}", " | ".join(row), "|", share(k == run.right[i] for i, k in b), share(run.holds(i, k) for i, k in b))
    print("\nwhat is read, and how often the first then holds an answer")
    for s in SETS:
        for store in ("own", "all"):
            r = {x: [run.holds(i, run.best(i, store, x)[1]) for i in run.of[s]] for x in ("words", "meaning", "joined")}
            print(f"{s:16}{store:5}", *[f"{x} {share(v)}" for x, v in r.items()], "  words -> joined", gain(r["words"], r["joined"]))
        print(f"{s:16}all   joined", *[f"{n}: {share(run.holds(i, run.best(i, 'all', size=n)[1]) for i in run.of[s])}" for n in (20, 40, 100)])
    print("\ncited, holding an answer / not holding one, by least score; the own passage in | taken out")
    for s in SETS:
        for store in STORES:
            for least in (LEAST, 6, 7, 8, 9):
                row = []
                for out in (False, True):
                    b = [(i, *run.best(i, store, out=out)) for i in run.of[s]]
                    row.append(share(v >= least and run.holds(i, k) for i, v, k in b) + share(v >= least and not run.holds(i, k) for i, v, k in b))
                print(f"{s:16}{store:5}{least}", " | ".join(row))


def asked(run):
    """The questions a language model answers; of the Wikipedia ones every other, as in in_use.py."""
    return [i for s in ("squad", "ettuge", "ettuge-reworded", "trivia") for i in run.of[s] if s != "squad" or int(i.split("-")[1]) % 2 == 0]


CASES = [(s, o) for s in ("own", "all", "wiki") for o in (False, True)]


def replies():
    """Each question with each passage that comes first in some case, once: the model reads only that one."""
    run = Run()
    rows = {(i, k): v for i in asked(run) for s, o in CASES if s == "all" or run.right[i] is not None
            for v, k in [run.best(i, s, out=o)]}
    with open("replies-in.jsonl", "w") as f:
        for (i, k), v in sorted(rows.items(), key=lambda r: (len(run.texts[r[0][1]]), r)):
            f.write(json.dumps(dict(id=f"{i}/{k}", question=run.q[i]["question"], reread=[run.texts[k]], scores=[round(v * 1e6)]),
                               ensure_ascii=False) + "\n")
    print(len(rows), "replies to make")


def answers(files):
    run = Run()
    for name, path in (f.split("=") for f in files):
        got = {r["id"]: r for r in lines(path)}
        print(f"{name}: right and from a passage that holds it, other answers, nothing; the own passage in | taken out, if it was there"
              " | of its answers, right")
        for s in SETS:
            ids = [i for i in asked(run) if run.q[i]["set"] == s]
            for store in () if not ids else ("all",) if s == "trivia" else ("own", "all", "wiki"):
                for least in (LEAST, 8):
                    row, said = [], []
                    for out in (False,) if s == "trivia" or store == "wiki" else (False, True):
                        c = collections.Counter()
                        for i in ids:
                            v, k = run.best(i, store, out=out)
                            r = got[f"{i}/{k}"]
                            c["nothing" if v < least or r["kind"] == "nothing" else
                              "right" if contains(r["answer"], run.q[i]["answers"]) and run.holds(i, k) else "other"] += 1
                        row.append(" ".join(f"{100 * c[x] / len(ids):3.0f}%" for x in ("right", "other", "nothing")))
                        said += [c["right"], c["other"]]
                    print(f"  {s:16}{store:5}{least}  ", " | ".join(row), f"| {sum(said[::2])} of {sum(said)}")


def memory(files):
    run = Run()
    for name, paths in (f.split("=") for f in files):
        got, known = ({r["id"]: r for r in lines(p)} for p in paths.split(","))
        n = collections.Counter()
        for i in run.of["trivia"]:
            v, k = run.best(i, "all")
            r, a = got[f"{i}/{k}"], run.q[i]["answers"]
            cited, knows = v >= LEAST and r["kind"] != "nothing", contains(known[i]["answer"], a)
            n["looked up"] += cited and contains(r["answer"], a)
            n["from memory"] += knows
            n["looked up, else from memory"] += contains(r["answer"], a) if cited else knows
        print(name, dict(n), "of", len(run.of["trivia"]))


if __name__ == "__main__":
    command, args = sys.argv[1], sys.argv[2:]
    if command == "collect":
        collect(args[0], args[1], args[2:])
    elif command in ("answers", "memory"):
        dict(answers=answers, memory=memory)[command](args)
    else:
        dict(read=read, report=report, replies=replies)[command](*args)
