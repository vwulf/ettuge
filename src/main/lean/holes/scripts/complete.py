#!/usr/bin/env python3
"""Ask a model for answers to `holes` problems, by letting it carry on the file.

Reads problems.jsonl and talks to a llama.cpp server (`llama-server -m model.gguf`).
The model sees the last CHARS characters of the file before the theorem, then the
theorem up to the hole. With `--found`, it also sees definitions and theorems from the
rest of the code, as `holes find` chose them. It writes from there, and the answer ends where the layout
says the hole ends. Nothing here runs a proof: that is `holes judge`'s work.

  complete.py problems.jsonl --name smol135 --out answers.jsonl [--style goal]
"""
import argparse, json, pathlib, random, time, urllib.request

OPEN, CLOSE = "([{⟨", ")]}⟩"


def sample(problems, split, per_level, seed):
    """`per_level` problems of each level, at most one from any theorem in a level."""
    rng, out = random.Random(seed), []
    for level in (1, 2, 3, 4):
        ps = [p for p in problems if p["split"] == split and p["level"] == level]
        rng.shuffle(ps)
        seen, got = set(), []
        for p in ps:
            key = (p["pkg"], p["theoremName"])
            if key not in seen:
                seen.add(key)
                got.append(p)
        out += got[:per_level]
    return out


def elsewhere(p, found, mode, shown_from, room):
    """Definitions and theorems from the rest of the code, as a comment of at most
    `room` characters. What the file's own text already shows is left out."""
    theorems = {"search": found["theorems"], "given": found["used"]}[mode]
    parts, left = [], room
    # Definitions may take half the room, so that they never crowd out the theorems.
    for items, most in ((found["definitions"], room // 2), (theorems, room)):
        for x in items:
            if x["start"] is not None and x["start"] >= shown_from:
                continue
            if len(x["text"]) + 2 > min(left, most):
                continue
            parts.append(x["text"])
            left, most = left - len(x["text"]) - 2, most - len(x["text"]) - 2
    return "/- From elsewhere in this project:\n\n" + "\n\n".join(parts).replace("-/", "- /").replace("/-", "/ -") + " -/\n\n" if parts else ""


def prompt(p, src, style, chars, found=None, mode="search", place="near", room=8000):
    raw = src.encode()
    before = raw[: p["cmdStart"]].decode()[-chars:]
    more = elsewhere(p, found, mode, p["cmdStart"] - len(before.encode()), room) if found else ""
    head = raw[p["cmdStart"] : p["start"]].decode() + p["before"]
    note = ""
    if p["cut"] == "whole" and p["lemmas"]:
        note += f"-- The next proof uses {', '.join(p['lemmas'])}.\n"
    if style == "goal" and p["goal"]:
        note += f"/- Where the next proof stops, the goal is\n{p['goal'][-1200:]} -/\n"
    # Models split words better when they write the space before a word themselves,
    # so one space is left to them. The rest of the indentation keeps a model in the
    # proof: without it, small ones start the next theorem instead.
    before = before + more if place == "near" else more + before
    text = (before + note + head).rstrip(" ")
    return text + " " * (p["indent"] - 1) if text.endswith("\n") else text


def trim(p, prompt, text):
    """The part of a completion that belongs in the hole, moved to column 0, and
    whether more text could still add to it."""
    line = prompt[prompt.rfind("\n") + 1 :]
    lines = text.split("\n")
    if not line.strip():  # The hole starts a line, so the model may leave blank ones first.
        while len(lines) > 1 and not lines[0].strip():
            lines.pop(0)
    first = lines[0].lstrip(" ")
    col = len(line) + len(lines[0]) - len(first)
    if not line.strip():  # A model that left out its one space still meant the hole's column.
        col = max(col, p["indent"])
    kept, open_ = [first], True
    for l in lines[1:]:
        ind = len(l) - len(l.lstrip(" "))
        if not l.strip() and l is lines[-1]:
            break
        if not l.strip() or ind < col or (p["cut"] == "step" and ind == col):
            # A line that is still being written may yet be indented further.
            open_ = l is lines[-1] and not l.strip()
            break
        kept.append(l[col:])
    text, depth = "\n".join(kept), 0
    for i, c in enumerate(text):
        depth += (c in OPEN) - (c in CLOSE)
        if depth < 0:
            return text[:i].rstrip(), False
    return text.rstrip(), open_


def looping(text):
    """Whether the end of the text is one piece written four times over."""
    return any(len(text) >= 4 * n and text.endswith(text[-n:] * 4) for n in range(6, 60))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("problems")
    a.add_argument("--root", default="..")
    a.add_argument("--name", required=True)
    a.add_argument("--out", required=True)
    a.add_argument("--url", default="http://127.0.0.1:8080")
    a.add_argument("--style", choices=["plain", "goal"], default="goal")
    a.add_argument("--chars", type=int, default=1500)
    a.add_argument("--found", help="the output of `holes find`: show what it found")
    a.add_argument("--mode", choices=["search", "given"], default="search", help="given: the theorems the removed proof names")
    a.add_argument("--place", choices=["near", "top"], default="near", help="show it just before the theorem, or before the file's text")
    a.add_argument("--room", type=int, default=8000, help="characters for what was found")
    a.add_argument("--levels", default="1234")
    a.add_argument("--split", default="test")
    a.add_argument("--per-level", type=int, default=40)
    a.add_argument("--seed", type=int, default=0)
    a.add_argument("--samples", type=int, default=0, help="tries at temperature 0.7, after the greedy one")
    a.add_argument("--shard", default="0/1", help="i/n: every n-th problem, from the i-th")
    a = a.parse_args()
    ps = sample([json.loads(l) for l in open(a.problems)], a.split, a.per_level, a.seed)
    ps = [p for p in ps if str(p["level"]) in a.levels]
    found = {f["id"]: f for f in map(json.loads, open(a.found))} if a.found else {}
    i, n = map(int, a.shard.split("/"))
    ps, started = ps[i::n], time.time()

    def ask(p):
        src = (pathlib.Path(a.root) / p["pkg"] / p["file"]).read_text()
        out = []
        ask_ = prompt(p, src, a.style, a.chars, found[p["id"]] if a.found else None, a.mode, a.place, a.room)
        for k in range(a.samples + 1):
            body = {"prompt": ask_, "n_predict": 64 if p["cut"] == "step" else 192, "stream": True,
                    "temperature": 0.7 if k else 0.0, "seed": k, "cache_prompt": True}
            req = urllib.request.Request(a.url + "/completion", json.dumps(body).encode(),
                                         {"Content-Type": "application/json"})
            text = ""
            # A prompt too long for the model ends the run here: a silent zero would look like a wrong answer.
            with urllib.request.urlopen(req, timeout=1200) as r:
                for l in r:
                    if not l.startswith(b"data: {"):
                        continue
                    text += json.loads(l[6:])["content"]
                    if not trim(p, ask_, text)[1] or looping(text):
                        break
            out.append({"id": p["id"], "by_": f"{a.name}#{k}", "answer": trim(p, ask_, text)[0]})
        return out

    with open(a.out, "w") as f:
        for p in ps:
            for r in ask(p):
                f.write(json.dumps(r, ensure_ascii=False) + "\n")
            f.flush()
    print(f"{a.name}: {len(ps)} problems, {a.samples + 1} tries each, {(time.time() - started) / max(len(ps), 1):.1f} s per problem")


if __name__ == "__main__":
    main()
