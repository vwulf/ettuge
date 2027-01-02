#!/usr/bin/env python3
"""Checks the miniF2F answers of some files with the Lean and Mathlib of this machine.

  check.py --lean 4.9|4.36 --out verdicts.jsonl.gz [--shard I/N] ANSWERS.jsonl.gz ...

Needs `lean` in PATH and Mathlib's folders in LEAN_PATH. An answer counts if its file has no error, it has the
statement word for word, and its theorem rests on no axiom but Lean's three (`ok`). `compiled` also allows the axiom of
`native_decide`, as a check that only asks whether a file compiles would. Answers come from a model: run this in
a container without a network.
"""
import argparse, json, os, pathlib, queue, re, selectors, signal, subprocess, tempfile, threading, time
from forms import HERE, MiniF2F
from plan import read, write

MEMORY_KB = 3_500_000  # for each Lean, its copy of Mathlib not counted
STANDARD = {"propext", "Classical.choice", "Quot.sound"}
# `∑ x in s` became `∑ x ∈ s`. Both are read by Lean 4.9's Mathlib, and only the second by 4.36's.
SUMS = re.compile(r"([∑∏][^,∑∏\n]*?) in ")


class Lean:
    def __init__(self):
        self.p = None

    def start(self):
        self.p = subprocess.Popen(["lean", "--run", str(HERE / "Check.lean"), "Mathlib", "Aesop"], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, start_new_session=True)
        if self.line(600) != "ready":
            raise SystemExit("Lean did not start")

    def line(self, seconds):
        # One line for one question, so nothing is left in Python's buffer between calls.
        end = time.time() + seconds
        with selectors.DefaultSelector() as s:
            s.register(self.p.stdout, selectors.EVENT_READ)
            while time.time() < end:
                if s.select(0.5):
                    return self.p.stdout.readline().strip()
                # Some answers take all the memory there is, and the machine with it.
                own = re.search(r"RssAnon:\s*(\d+) kB", pathlib.Path(f"/proc/{self.p.pid}/status").read_text())
                if own and int(own[1]) > MEMORY_KB:
                    return "memory"

    def stop(self):
        if self.p:
            os.killpg(self.p.pid, signal.SIGKILL); self.p.wait(); self.p = None

    def check(self, path, name, seconds):
        if self.p is None or self.p.poll() is not None:
            self.start()
        self.p.stdin.write(f"{path} {name}\n"); self.p.stdin.flush()
        got = self.line(seconds)
        if not got:
            dead = got == ""
            self.stop()
            return {"why": "crash" if dead else "time"}
        if got == "memory":
            self.stop()
            return {"why": "memory"}
        r = json.loads(got)
        used = set(re.findall(r"[\w.]+", r["axioms"].split("axioms:")[1])) if "axioms:" in r["axioms"] else set()
        if r["errors"] or not r["axioms"].startswith(f"'{name}' "):
            return {"why": "error", "error": (r["errors"] or [r["axioms"]])[0][:300]}
        extra = used - STANDARD
        return {"ok": not extra, "compiled": "sorryAx" not in used, "why": ", ".join(sorted(extra))}


def main():
    a = argparse.ArgumentParser()
    a.add_argument("answers", nargs="+")
    a.add_argument("--lean", required=True)
    a.add_argument("--out", required=True)
    a.add_argument("--shard", default="0/1")
    a.add_argument("--seconds", type=int, default=120)
    a.add_argument("--procs", type=int, default=3)
    a = a.parse_args()
    s = MiniF2F(HERE.parent / "data" / "minif2f.jsonl.gz")
    i, n = map(int, a.shard.split("/"))
    mine = {p["name"] for p in s.problems[i::n]}
    rows = [r for f in a.answers for r in read(f) if r["set"] == "minif2f" and r["key"] in mine]
    todo, whose, out = queue.Queue(), {}, []
    for r in rows:
        src, why = s.file(s.by[r["key"]], r["how"], r["text"])
        v = {k: r[k] for k in ("key", "name", "try", "tokens")} | {"lean": a.lean, "ok": False, "compiled": False, "why": why}
        out.append(v)
        if src is not None:
            # The same answer is checked once.
            whose.setdefault((r["key"], SUMS.sub(r"\1 ∈ ", src)), []).append(v)
    for k in whose:
        todo.put(k)
    started, tmp = time.time(), tempfile.mkdtemp()

    def work(w):
        lean = Lean()
        while True:
            try:
                key = todo.get_nowait()
            except queue.Empty:
                return lean.stop()
            path = pathlib.Path(tmp) / f"{w}.lean"
            path.write_text(key[1])
            got = lean.check(path, key[0], a.seconds)
            if got["why"] == "crash":  # Perhaps for what another one did.
                got = lean.check(path, key[0], a.seconds)
            for v in whose[key]:
                v.update(got)
    ts = [threading.Thread(target=work, args=(w,)) for w in range(a.procs)]
    [t.start() for t in ts]; [t.join() for t in ts]
    left = todo.qsize()
    if left:
        raise SystemExit(f"{left} answers were not checked")
    write(a.out, out)
    print(f"{len(out)} answers, {len(whose)} different, {sum(v['ok'] for v in out)} right, {time.time() - started:.0f} s")


if __name__ == "__main__":
    main()
