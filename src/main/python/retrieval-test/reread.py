"""Which small model, or which two together, should decide whether a passage answers a question.

    python3 reread.py score MODEL_DIR SCORES.jsonl FOUND.jsonl...   # a model's score for each passage found
    python3 reread.py compare FOUND.jsonl... -- SCORES.jsonl...     # each model alone, on the tuning questions
    python3 reread.py pick FOUND.jsonl... -- SCORES.jsonl           # weight and least score for the pair
    python3 reread.py held FOUND.jsonl... -- SCORES.jsonl           # the pair on the held-back questions
    python3 reread.py pair FOUND.jsonl... -- SCORES.jsonl           # pair-in.jsonl, for `lmproof-search replies`
    python3 reread.py questions                                     # questions-reworded.json, for `lmproof-search answer`

FOUND is the output of `lmproof-search answer`: 20 passages with the scores of the first re-reader,
ms-marco-MiniLM-L6-v2 ("judged", or "reread" in files made before there was a second). A
question-answering model's score is its best span in the passage less its "no answer". Reads
items.json, extra.json and reworded.txt (tuning question N asked in other words is tune-N-r).

"In": a passage with the answer, or a wrong one, is cited. "Out": the question's own passage is
taken out, and a passage without the answer is cited all the same.
"""
import json
import os
import sys
import time

from score import contains

HERE = os.path.dirname(os.path.abspath(__file__))
FEW = 5  # passages that the second model reads
WEIGHT, LEAST = 0.25, 5.0  # on the tuning questions, as few cited with the passage out as by the first alone


def read(path):
    return [json.loads(line) for line in open(path)]


def write(path, rows):
    with open(path, "w") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(path, len(rows))


items = {i["id"]: i for f in ("items.json", "extra.json") for i in json.load(open(f))}
for line in open(f"{HERE}/reworded.txt"):
    if line[0] != "#":
        n, q = line.rstrip("\n").split("|")
        items[f"tune-{n}-r"] = dict(items[f"tune-{n}"], id=f"tune-{n}-r", set="tune-reworded", question=q)


def found(files):
    rows = []
    for r in (r for f in files for r in read(f)):
        texts, scores = (r["judged"], r["judgedScores"]) if "judged" in r else (r["reread"], r["scores"])
        i = items[r["id"]]
        rows.append(dict(id=r["id"], item=i, texts=texts, first=[s / 1e6 for s in scores],
                         has=[contains(t, i["answers"]) for t in texts]))
    return rows


def score(model, out, files):
    import torch
    from transformers import (AutoConfig, AutoModelForQuestionAnswering, AutoModelForSequenceClassification,
                              AutoTokenizer)

    tok = AutoTokenizer.from_pretrained(model)
    span = "QuestionAnswering" in AutoConfig.from_pretrained(model).architectures[0]
    cls = AutoModelForQuestionAnswering if span else AutoModelForSequenceClassification
    net = cls.from_pretrained(model, dtype=torch.float32).eval()
    rows = found(files)
    pairs = sorted(((r["id"], r["item"]["question"], k, t) for r in rows for k, t in enumerate(r["texts"])),
                   key=lambda p: len(p[3]))
    got = {r["id"]: [None] * len(r["texts"]) for r in rows}
    start = time.time()
    with torch.inference_mode(), torch.autocast("cpu", dtype=torch.bfloat16):
        for a in range(0, len(pairs), 32):
            b = pairs[a:a + 32]
            x = tok([p[1] for p in b], [p[3] for p in b], padding=True, truncation="only_second", max_length=512,
                    return_tensors="pt")
            o = net(**x)
            for j, (id, _, k, _) in enumerate(b):
                if span:
                    s, e = o.start_logits[j].float(), o.end_logits[j].float()
                    none = s[0] + e[0]
                    out_of = torch.tensor([q != 1 for q in x.encodings[j].sequence_ids])
                    s, e = s.masked_fill(out_of, -1e9), e.masked_fill(out_of, -1e9)
                    # an answer has at most 21 tokens
                    spans = (s[:, None] + e[None]).masked_fill(~torch.ones(len(s), len(s), dtype=bool).triu().tril(20), -1e9)
                    got[id][k] = float(spans.max() - none)
                else:
                    got[id][k] = float(o.logits[j].float().reshape(-1)[-1])
    print(f"{os.path.basename(model)}: {(time.time() - start) / len(rows):.2f} s a question")
    write(out, [dict(id=i, s=s) for i, s in got.items()])


def ranked(r, second, weight, few=FEW, without=None):
    """The passages, best first, as (score, has the answer, text): by the first model alone if there is no
    second, else the first's best `few` by both. `without` is left out before anything is chosen."""
    ks = [k for k, t in enumerate(r["texts"]) if t != without]
    if second is not None:
        ks = sorted(ks, key=lambda k: -r["first"][k])[:few]
    return sorted(((r["first"][k] + (weight * second[r["id"]][k] if second is not None else 0), r["has"][k], r["texts"][k])
                   for k in ks), reverse=True)


def outcomes(rows, second=None, weight=WEIGHT, few=FEW):
    """For each question: the best passage's score, whether it has the answer, and the best score with the
    question's own passage out, if that best passage is without the answer."""
    res = []
    for r in rows:
        best = ranked(r, second, weight, few)[0]
        rest = ranked(r, second, weight, few, r["item"].get("right"))
        res.append((best[0], best[1], rest[0][0] if rest and not rest[0][1] else -1e9))
    return res


def shares(res, least):
    n = len(res)
    return (sum(s >= least and ok for s, ok, _ in res) / n, sum(s >= least and not ok for s, ok, _ in res) / n,
            sum(o >= least for *_, o in res) / n)


def show(v):
    return "  ".join(f"{100 * x:3.0f}%" for x in v)


def split(rows):
    sets = {}
    for r in rows:
        sets.setdefault(r["item"].get("set") or "tune", []).append(r)
    return sets


def tuning(rows):
    sets = split(rows)
    return [sets["tune"], sets["tune-reworded"]]


def best_least(both):
    """The least score, in quarters, with the most right passages less wrong ones, in and out, on both sets."""
    return max((round(sum(a - b - c for a, b, c in (shares(o, t / 4) for o in both)), 4), t / 4) for t in range(-40, 120))


def main():
    command, args = sys.argv[1], sys.argv[2:]
    if command == "score":
        return score(args[0], args[1], args[2:])
    if command == "questions":
        q = [dict(id=i["id"], question=i["question"]) for i in items.values() if i["set"] == "tune-reworded"]
        return json.dump(q, open("questions-reworded.json", "w"), ensure_ascii=False)
    cut = args.index("--")
    rows, files = found(args[:cut]), args[cut + 1:]
    second = lambda f: {r["id"]: r["s"] for r in read(f)}
    if command == "compare":
        both = tuning(rows)
        for name, s in [("first re-reader", None)] + [(f, second(f)) for f in files]:
            # alone: every passage by this model's score only
            alone = [[dict(r, first=s[r["id"]]) if s else r for r in x] for x in both]
            res = [outcomes(x) for x in alone]
            first = [sum(ranked(r, None, 0)[0][2] == r["item"]["right"] for r in x) / len(x) for x in alone]
            print(f"{name}\n  right passage first: {first[0]:.0%} as first asked, {first[1]:.0%} reworded")
            for most in (.10, .20):
                t = min(t / 20 for t in range(-400, 600) if shares(res[0], t / 20)[2] <= most)
                print(f"  at most {most:.0%} out, least {t:5.2f}: ", " | ".join(show(shares(x, t)) for x in res))
    elif command == "pick":
        both, s = tuning(rows), second(files[0])
        res = [outcomes(x) for x in both]
        v, t = best_least(res)
        print(f"first alone        least {t:5.2f}  value {v:.3f}  ", " | ".join(show(shares(x, t)) for x in res))
        for few in (1, 2, 3, 5, 20):
            for w in (.125, .25, .5, 1) if few == FEW else (WEIGHT,):
                res = [outcomes(x, s, w, few) for x in both]
                v, t = best_least(res)
                print(f"reads {few:2}, weight {w:5} least {t:5.2f}  value {v:.3f}  ", " | ".join(show(shares(x, t)) for x in res))
        res = [outcomes(x, s) for x in both]
        for t in (3.5, 3.75, 4, LEAST, 4.5, 4.75, 5, 5.5):
            v = sum(a - b - c for a, b, c in (shares(x, t) for x in res))
            print(f"weight {WEIGHT}, least {t:5.2f}  value {v:.3f}  ", " | ".join(show(shares(x, t)) for x in res))
    elif command == "held":
        s = second(files[0])
        for name, x in split(rows).items():
            print(f"{name}, {len(x)}: right, wrong | out")
            for label, res, t in (("first alone, 4", outcomes(x), 4), ("the pair, 4.25", outcomes(x, s), 4.25), ("the pair, 5", outcomes(x, s), LEAST)):
                print(f"  {label:15}", show(shares(res, t)), "" if x[0]["item"].get("right") else "(no passage has the answer)")
    elif command == "pair":
        s, out = second(files[0]), []
        for r in rows:
            i = r["item"]
            if i["set"] == "squad" and int(r["id"].split("-")[1]) % 2:
                continue  # every other Wikipedia question, as in in_use.py
            for w in (None, i["right"]):
                best = ranked(r, s, WEIGHT, without=w)
                out.append(dict(id=r["id"], question=i["question"], reread=[t for *_, t in best],
                                scores=[round(v * 1e6) for v, *_ in best], **({"without": w} if w else {})))
        write("pair-in.jsonl", out)


main()
