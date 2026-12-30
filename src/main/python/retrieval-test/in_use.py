"""Phase 4: files of questions for `lmproof-search replies` and `whole`, and their scores.

    python3 in_use.py questions FOUND.jsonl...         # writes replies-, trivia- and whole-in.jsonl
    python3 in_use.py score [N,N...] NAME=OUT.jsonl... # of `replies --least -1000000000 replies-in.jsonl`,
                                                       # as it would be with each least score N
    python3 in_use.py trivia NAME=OUT.jsonl...         # of `replies --memory trivia-in.jsonl`
    python3 in_use.py whole NAME=OUT.jsonl...          # the output of `whole`

FOUND is the output of `lmproof-search answer`. Each question with a passage is asked twice, the
second time with that passage taken out of what was found ("without"); of the Wikipedia questions
only every other one. One run without a least score gives the replies for every least score. Reads items.json and
extra.json. An answer is right when it holds an accepted answer as whole words, and supported
when the passage that it cites does too. Intervals are 95%, by resampling questions.
"""
import collections
import json
import os
import random
import sys

from paras import paras
from score import contains

HERE = os.path.dirname(os.path.abspath(__file__))
items = {i["id"]: i for f in ("items.json", "extra.json") for i in json.load(open(f))}
R = random.Random(1)


def read(path):
    return [json.loads(line) for line in open(path)]


def write(path, rows):
    with open(path, "w") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(path, len(rows))


def questions(files):
    rows, trivia, whole = [], [], []
    for r in (r for f in files for r in read(f)):
        i = items[r["id"]]
        if i["set"] == "squad" and int(r["id"].split("-")[1]) % 2:
            continue
        row = dict(id=r["id"], question=i["question"], reread=r["reread"][:5], scores=r["scores"][:5])
        if i.get("right"):
            rows += [row, dict(row, without=i["right"])]
        else:
            trivia.append(row)
    write("replies-in.jsonl", rows)
    write("trivia-in.jsonl", trivia)
    # the passages of each question's own page, for λ-RLM to read in full
    pages = [paras(f"{HERE}/../../md/{line[2:].strip()}") for line in open(f"{HERE}/questions.txt") if line[0] == "@"]
    for i in items.values():
        if i["set"] == "ettuge-reworded":
            page = next(p for p in pages if i["right"] in p)
            for name, ps in (("", page), ("/without", [p for p in page if p != i["right"]])):
                whole.append(dict(id=i["id"] + name, question=i["question"], document="\n\n".join(ps)))
    write("whole-in.jsonl", whole)


def judge(answer, passage, answers):
    if not contains(answer, answers):
        return "wrong"
    return "right" if contains(passage, answers) else "unsupported"


def outcome(r, least):
    """What the reply would be with this least score (in the re-reader's units); None is no rule
    at all: the model's answer to the best passage, whatever it is."""
    answers = items[r["id"]]["answers"]
    if least is None:
        return judge(r["read"], r["best"], answers)
    if r["score"] < least * 1e6 or r["kind"] == "nothing":
        return "nothing"
    return judge(r["answer"], r["passage"], answers)


def interval(xs):
    m = sorted(sum(R.choices(xs, k=len(xs))) / len(xs) for _ in range(2000))
    return f"{m[50]:.0%} to {m[1949]:.0%}"


def shares(name, rows):
    c = collections.Counter(o for o, _ in rows)
    n = len(rows)
    print(f"  {name:22}{n:4}", *[f"{k} {c[k] / n:4.0%}" for k in ("right", "unsupported", "wrong", "nothing") if c[k]],
          f"| calls {sum(r['calls'] for _, r in rows) / n:.1f}  tokens read {sum(r['tokensIn'] for _, r in rows) / n:.0f}"
          f"  seconds {sum(r['ms'] for _, r in rows) / n / 1000:.1f}", sep="  ")


LEASTS = (None, -99, 0, 2, 4, 6)


def score(name, rows):
    for s in ("squad", "ettuge", "ettuge-reworded"):
        rs = [r for r in rows if items[r["id"]]["set"] == s]
        for least in LEASTS:
            print(f"{name:5} {s:16}", "always answers" if least is None else f"least {least:<4}    ", end="")
            for out in (False, True):
                c = collections.Counter(outcome(r, least) for r in rs if r["without"] == out)
                n = sum(c.values())
                print(f"  | {'taken out' if out else 'in store'} {n}:",
                      *[f"{k} {c[k] / n:.0%}" for k in ("right", "unsupported", "wrong", "nothing")], end="")
            said = [o == "right" for o in (outcome(r, least) for r in rs) if o != "nothing"]
            print(f"  | of {len(said)} answers right {sum(said) / max(1, len(said)):.0%} ({interval(said or [0])})")
    print(f"{name:5} tokens read {sum(r['tokensIn'] for r in rows) / len(rows):.0f}, "
          f"seconds {sum(r['ms'] for r in rows) / len(rows) / 1000:.1f}")


def score_trivia(name, rows):
    ok = [contains(r["answer"], items[r["id"]]["answers"]) for r in rows]
    cited = sum(r["kind"] == "cited" for r in rows)
    print(f"{name:5} {len(rows)} trivia questions: {cited} cited, right from memory {sum(ok) / len(ok):.0%}")


def score_whole(name, rows):
    print(name)
    for out in (False, True):
        rs = []
        for r in rows:
            if r["id"].endswith("/without") == out:
                i = items[r["id"].split("/")[0]]
                rs.append(("nothing" if not r["answer"] else "right" if contains(r["answer"], i["answers"]) else "wrong", r))
        if rs:
            shares("page" + (", taken out" if out else ""), rs)


if sys.argv[1] == "questions":
    questions(sys.argv[2:])
else:
    args = sys.argv[2:]
    if "=" not in args[0]:
        LEASTS = [float(x) for x in args.pop(0).split(",")]
    for arg in args:
        name, path = arg.split("=")
        dict(score=score, trivia=score_trivia, whole=score_whole)[sys.argv[1]](name, read(path))
