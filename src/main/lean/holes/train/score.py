#!/usr/bin/env python3
"""Compare judged answers to the held-out problems: solved by any try, by the first try, and
whether a difference from the model of the first file is more than chance: exact McNemar for solved,
and for the average try a test that flips the sign of the difference, one theorem at a time.

  score.py --problems problems.jsonl.gz verdicts.jsonl.gz ...
"""
import argparse, collections, math, random
from plan import read, scored, the_180


def chance(b, c):
    n = b + c
    return min(1.0, 2 * sum(math.comb(n, k) for k in range(min(b, c) + 1)) / 2**n) if n else 1.0


def flips(differences, times=20000):
    """How often signs drawn at random give a sum at least this far from 0."""
    x, rng = [d for d in differences if d], random.Random(0)
    far = abs(sum(x))
    return (1 + sum(abs(sum(rng.choice((-1, 1)) * d for d in x)) >= far for _ in range(times))) / (times + 1)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--problems", required=True)
    a.add_argument("verdicts", nargs="+")
    a = a.parse_args()
    problems = read(a.problems)
    small, every = the_180(problems), {p["id"] for p in scored(problems)}
    theorem = {p["id"]: (p["pkg"], p["theoremName"]) for p in problems}
    tried, ok = collections.defaultdict(set), collections.defaultdict(set)
    order = []
    practised = collections.defaultdict(lambda: [0, set(), set()])
    for f in a.verdicts:
        for v in read(f):
            name, k = v["by_"].split("#")
            if "/practice/" in name:
                r = practised[name]; r[0] += v["ok"]; r[1].add(v["id"]); r[2].update([v["id"]] if v["ok"] else [])
                continue
            if name not in order:
                order.append(name)
            tried[name].add((v["id"], int(k)))
            if v["ok"]:
                ok[name].add((v["id"], int(k)))
    for name, (n, asked, solved) in sorted(practised.items()):
        print(f"{name}: {len(solved)} of {len(asked)} practice problems solved, {n} accepted answers")
    for title, ids in (("The 180", small), (f"All {len(every)} held-out", every)):
        print(f"\n| {title} | asked | solved | first try | a try, on average | gained | lost | p | p, average |\n|---|---|---|---|---|---|---|---|---|")
        first = {}
        for name in sorted(tried, key=lambda n: (n.split("/")[-1], order.index(n))):
            view = name.split("/")[-1]
            asked = {i for i, _ in tried[name]} & ids
            won = {i for i, _ in ok[name]} & ids
            one = {i for i, k in ok[name] if k == 0} & ids
            tries = len({k for _, k in tried[name]})
            mean = sum(i in ids for i, _ in ok[name]) / tries
            line = f"| {name} | {len(asked)} | {len(won)} in {tries} tries | {len(one)} | {mean:.1f} |"
            rate = collections.defaultdict(float)
            for i, _ in ok[name]:
                if i in ids:
                    rate[theorem[i]] += 1 / tries
            if view in first and first[view][0] == asked:
                b, c = len(won - first[view][1]), len(first[view][1] - won)
                line += f" {b} | {c} | {chance(b, c):.3f} | {flips([rate[t] - first[view][2][t] for t in {*rate, *first[view][2]}]):.4f} |"
            else:
                first.setdefault(view, (asked, won, rate))
                line += " | | | |"
            print(line)


if __name__ == "__main__":
    main()
