#!/usr/bin/env python3
"""Choose practice problems from a cut of another package, such as Mathlib.

  choose.py cut.jsonl --problems ../data/problems.jsonl.gz --out chosen.jsonl

Only modules of the training part are taken, so that the others can still serve as a test. Left
out are goals that are also held-out ones here, proofs longer than an answer may be, and repeats
of the same goal. What is chosen has still to be judged and graded.
"""
import argparse, collections, json, random
from plan import asks, read, write


def main():
    a = argparse.ArgumentParser()
    a.add_argument("cut")
    a.add_argument("--problems", required=True)
    a.add_argument("--per-theorem", type=int, default=3)
    a.add_argument("--longest-proof", type=int, default=600, help="in characters, as in pick.py")
    a.add_argument("--most", type=int, default=12000)
    a.add_argument("--out", required=True)
    a = a.parse_args()
    held_out = {asks(p) for p in read(a.problems) if p["split"] == "test"}
    ps, why = read(a.cut), collections.Counter()
    random.Random(0).shuffle(ps)
    goals, taken, out = set(), collections.Counter(), []
    for p in ps:
        goal, theorem = asks(p), (p["pkg"], p["theoremName"])
        reason = ("in a test module" if p["split"] != "train" else
                  "a held-out goal" if goal in held_out else
                  "a long proof" if len(p["reference"]) > a.longest_proof else
                  "a repeated goal" if goal in goals else
                  "enough of this theorem" if taken[theorem] >= a.per_theorem else
                  "enough" if len(out) >= a.most else "chosen")
        why[reason] += 1
        if reason == "chosen":
            goals.add(goal)
            taken[theorem] += 1
            out.append(p)
    write(a.out, sorted(out, key=lambda p: (p["file"], p["cmdStart"], p["start"])))
    print(dict(why))


if __name__ == "__main__":
    main()
