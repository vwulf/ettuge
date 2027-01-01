#!/usr/bin/env python3
"""Turn judged practice into training examples: the proofs that Lean accepted, each after the
text its model saw when it wrote it.

  pick.py --answers a.jsonl.gz --verdicts v.jsonl.gz ... --out examples.jsonl.gz [--removed]

`--removed` adds the proof that was cut out, for practice problems the model did not solve.
`--earlier` adds the examples of an earlier round, for problems that have none in this one.
"""
import argparse, collections, json, random
from plan import Shower, add_practice_options, practice, read, write, written


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--problems", required=True)
    a.add_argument("--found", required=True)
    a.add_argument("--root", required=True)
    a.add_argument("--answers", required=True)
    a.add_argument("--verdicts", required=True)
    a.add_argument("--chars", type=int, default=24000)
    a.add_argument("--per-theorem", type=int, default=3)
    a.add_argument("--round", type=int, default=0)
    a.add_argument("--per-problem", type=int, default=2, help="the most different proofs of one problem")
    a.add_argument("--longest-proof", type=int, default=600, help="in characters, for a removed proof")
    a.add_argument("--removed", action="store_true")
    a.add_argument("--earlier", action="append", default=[], metavar="EXAMPLES")
    a.add_argument("--only", type=int, default=10**9)
    add_practice_options(a)
    a.add_argument("--out", required=True)
    a = a.parse_args()
    problems = read(a.problems)
    allowed = {p["id"]: p for p in practice(problems, a.per_theorem, a.round, a.practice and read(a.practice), a.most)[: a.only]}
    shower, rng = Shower(a.root, read(a.found), a.chars), random.Random(a.round)
    ok = {(v["id"], v["by_"]) for v in read(a.verdicts) if v["ok"]}
    asked, proofs = set(), collections.defaultdict(dict)
    for x in read(a.answers):
        # Only practice problems: an answer to a scored problem must never be learnt from.
        if x["id"] not in allowed or "/practice/" not in x["by_"]:
            continue
        asked.add(x["id"])
        if (x["id"], x["by_"]) in ok:
            proofs[x["id"]].setdefault(x["answer"], x["by_"].split("/")[2].split("#")[0])
    rows, own, lost = [], 0, 0
    for i in sorted(asked):
        p = allowed[i]
        got = sorted(proofs[i].items())
        rng.shuffle(got)
        got = got[: a.per_problem]
        source = "own"
        if not got and a.removed and len(p["reference"]) <= a.longest_proof:
            got, source = [(p["reference"], rng.choice(["file", "both"] if i in shower.found else ["file"]))], "removed"
        for answer, view in got:
            shown = shower.show(p, view)
            text = written(p, shown, answer)
            if text is None:
                lost += 1
                continue
            own += source == "own"
            rows.append({"id": i, "view": view, "source": source, "prompt": shown, "completion": text})
    kept = 0
    for f in a.earlier:
        have = {r["id"] for r in rows}
        old = [r for r in read(f) if r["id"] not in have]
        rows += old
        kept += len(old)
    rng.shuffle(rows)
    if not rows:
        raise SystemExit("nothing to learn from: no practice answer was accepted")
    assert {r["id"] for r in rows}.isdisjoint(p["id"] for p in problems if p["split"] == "test")
    write(a.out, rows)
    print(json.dumps({"step": "pick", "asked": len(asked), "solved": sum(1 for i in asked if proofs[i]), "examples": len(rows),
                      "own": own, "removed": len(rows) - own - kept, "earlier": kept, "lost_in_layout": lost}))


if __name__ == "__main__":
    main()
