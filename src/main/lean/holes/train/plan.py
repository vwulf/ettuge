#!/usr/bin/env python3
"""Which problems a run asks, and how it shows them. Used by the scripts beside it.

A *view* is what the model sees besides the goal: `file` is the last 24,000 characters of
the file, `both` adds what `holes find` found elsewhere in the code. A *batch* is a list
of problems, views and tries, given to the model together.
"""
import gzip, json, pathlib, random, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "scripts"))
from complete import prompt, sample, trim  # noqa: E402

HARDER = (2, 3, 4)


def read(path):
    with (gzip.open(path, "rt") if str(path).endswith(".gz") else open(path)) as f:
        return [json.loads(l) for l in f]


def write(path, rows):
    """All of the file or none of it: a reader never finds half a batch."""
    path = pathlib.Path(path)
    part = path.with_name(path.name + ".part")
    with (gzip.open(part, "wt") if path.name.endswith(".gz") else open(part, "w")) as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    part.replace(path)


def scored(problems):
    """The held-out problems a run is scored on. The first 60 a level are the 180 of the README."""
    return [p for p in sample(problems, "test", 10**6, 0) if p["level"] in HARDER]


def the_180(problems):
    return {p["id"] for p in sample(problems, "test", 60, 0) if p["level"] in HARDER}


def asks(p):
    """What a problem asks, to tell whether two are the same: its goal, or for a proof that was
    written without tactics, which has no goal on record, its statement."""
    return " ".join((p["goal"] or p["statement"]).split())


def practice(problems, per_theorem, seed, pool=None, most=10**9):
    """Training problems, at most `per_theorem` from one theorem, so that a few long proofs do not
    fill the set, and at most `most` in all. Never a held-out module, nor a goal that is word for
    word a held-out one. `pool` is where they come from, if not from `problems` themselves."""
    held_out = {asks(p) for p in problems if p["split"] == "test"}
    ps = [p for p in (problems if pool is None else pool)
          if p["split"] == "train" and p["level"] in HARDER and asks(p) not in held_out]
    random.Random(seed).shuffle(ps)
    taken, out = {}, []
    for p in ps:
        key = (p["pkg"], p["theoremName"])
        if taken.get(key, 0) < per_theorem:
            taken[key] = taken.get(key, 0) + 1
            out.append(p)
    return out[:most]


def add_practice_options(a):
    a.add_argument("--practice", metavar="PROBLEMS", help="practise on these problems, not on the training part of --problems")
    a.add_argument("--most", type=int, default=10**9, help="at most so many practice problems")


class Shower:
    """Makes the text a model is shown. `chars` and `room` as in `complete.py`."""

    def __init__(self, root, found, chars=24000, room=8000):
        self.root, self.chars, self.room = pathlib.Path(root), chars, room
        self.found = {f["id"]: f for f in found}
        self.files = {}

    def show(self, p, view):
        path = self.root / p["pkg"] / p["file"]
        if path not in self.files:
            self.files[path] = path.read_text()
        found = self.found[p["id"]] if view == "both" else None
        return prompt(p, self.files[path], "goal", self.chars, found, "search", "top", self.room)


def written(p, shown, answer):
    """An answer, at column 0, as the model would write it after `shown`: the reverse of `trim`.
    None if it does not come back the same."""
    line = shown[shown.rfind("\n") + 1 :]
    lines = answer.split("\n")
    lead = " " if not line.strip() or not line.endswith(" ") else ""
    col = len(line) + len(lead)
    text = lead + "\n".join([lines[0]] + [" " * col + l if l.strip() else "" for l in lines[1:]])
    # What follows ends the hole, which is how the model shows that it is done.
    text += "\n\n" if p["cut"] == "whole" else "\n"
    return text if trim(p, shown, text + "end")[0] == answer else None
