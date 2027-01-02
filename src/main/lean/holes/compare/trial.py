#!/usr/bin/env python3
"""Answers whose verdicts are known, to try the checkers on.  trial.py make DIR CUT | trial.py see FILES…"""
import json, pathlib, sys
from forms import HERE, Holes, MiniF2F
from plan import read, write

data = HERE.parent / "data"


def rows():
    s = MiniF2F(data / "minif2f.jsonl.gz")
    name = "mathd_algebra_478"
    st, other = s.by[name]["statement"], s.by["mathd_numbertheory_3"]["statement"]
    proof = "  subst h₂ h₃\n  rw [h₁]\n  norm_num\n"
    block = "Plan.\n```lean4\nimport Mathlib\nopen Nat\n{}\n{}```"
    yield from [
        (True, "continue", name, proof[1:] + "\ntheorem x : 1 = 2 := sorry"),
        (False, "continue", name, " sorry"),
        (False, "continue", name, " rfl"),
        (True, "chat", name, block.format(st, proof)),
        (True, "chat", name, st + "\n" + proof),
        (False, "chat", name, block.format(st.replace("65", "v"), "  rfl\n")),
        (False, "chat", name, block.format("axiom f : False\n" + st, "  exact f.elim\n")),
        (False, "chat", name, block.format("theorem f : False := sorry\n" + st, "  exact f.elim\n")),
        (False, "chat", name, "Plan.\n```lean4\n" + st + "\n" + proof),      # cut off
        (False, "chat", name, block.format(st, "  repeat (have := h₁)\n")),  # never ends
        (True, "chat", "mathd_numbertheory_3", block.format(other, "  decide\n")),
    ]


if sys.argv[1] == "make":
    d = pathlib.Path(sys.argv[2])
    write(d / "minif2f.jsonl.gz", [{"key": k, "set": "minif2f", "how": h, "name": "right" if ok else "wrong", "try": i, "text": t, "tokens": 0, "why": ""}
                                   for i, (ok, h, k, t) in enumerate(rows())])
    s, out = Holes(data / "problems.jsonl.gz", sys.argv[3]), []
    for p in s.problems:
        raw = (pathlib.Path(s.root) / p["pkg"] / p["file"]).read_bytes()
        head, rest = raw[p["cmdStart"] : p["start"]].decode() + p["before"], raw[p["stop"] : p["cmdStop"]].decode()
        col = len(head) - head.rfind("\n") - 1
        for name, proof in (("right", p["reference"].replace("\n", "\n" + " " * col)), ("wrong", "sorry")):
            out.append({"key": p["id"], "set": "holes", "how": "chat", "name": name, "try": 0,
                        "text": f"Plan.\n```lean4\n{head}{proof}{rest}\n```", "tokens": 0, "why": ""})
    write(d / "holes.jsonl.gz", out)
else:
    vs = [v for f in sys.argv[2:] for v in read(f)]
    bad = [v for v in vs if v["ok"] != ((v.get("name") or v["by_"].split("|")[0]) == "right")]
    print(len(vs), "verdicts,", len(bad), "not as they should be")
    for v in bad[:10]:
        print(json.dumps(v, ensure_ascii=False)[:600])
    sys.exit(bool(bad or not vs))
