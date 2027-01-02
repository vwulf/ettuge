#!/usr/bin/env python3
"""The two test sets, the two ways of asking, and how an answer becomes something Lean can check.

`continue`: the model carries on the text of the file, as our models were trained to.
`chat`: the question Pythagoras-Prover was trained on: a whole piece of Lean with a `sorry`, a plan asked for, and
whole Lean expected back.
"""
import pathlib, re, sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "train"), str(HERE.parent / "scripts")]
from plan import Shower, read, scored, trim  # noqa: E402

# Word for word from the model's card.
CHAT = """Complete the following Lean 4 code:

```lean4
{}```

Before producing the Lean 4 code to formally prove the given theorem, provide a detailed proof plan outlining the main proof steps and strategies.
The plan should highlight key ideas, intermediate lemmas, and proof structures that will guide the construction of the final formal proof."""

HEADER = "import Mathlib\nimport Aesop\n\nset_option maxHeartbeats 0\n\nopen BigOperators Real Nat Topology Rat\n\n"
# What could change the meaning of a statement, run a program, or assume what is to be proved.
BANNED = re.compile(r"\b(axiom|notation|macro|macro_rules|syntax|elab|elab_rules|unsafe|run_cmd|run_tac|run_elab|by_elab|initialize|"
                    r"implemented_by|extern|instance|attribute|opaque|include_str)\b|#eval|\blocal\s+(infix|prefix|postfix)|\bdebug\.")
STOPS = ["\ntheorem ", "\nlemma ", "\n/--", "\nend ", "\nprivate ", "\n@["]


def squash(s):
    return " ".join(s.split())


def code(text):
    """The Lean in a chat answer: its last finished block, or all of it if it came without any."""
    blocks = re.findall(r"```(?:lean4?|tactics)?[ \t]*\n(.*?)```", text, re.S)
    if blocks:
        return blocks[-1]
    return text if "```" not in text and re.search(r"^\s*(import|theorem|lemma)\b", text, re.M) else None


def uncommented(statement):
    return re.sub(r"^\s*/--.*?-/\s*", "", statement, flags=re.S)


def tokens(text):
    """A pattern for the text, however its lines are broken."""
    return r"\s+".join(map(re.escape, text.split()))


def lifted(src, start, stop):
    """The proof in src[start:stop] moved to column 0. It ends where a line at column 0 begins."""
    text = src[start:stop]
    first = start + len(text) - len(text.lstrip())
    lines = src[first:stop].split("\n")
    kept = [lines[0]]
    for l in lines[1:]:
        if l.strip() and not l.startswith(" "):
            break
        kept.append(l)
    depth = lambda l: len(l) - len(l.lstrip(" "))
    line = src[src.rfind("\n", 0, first) + 1 : first]
    # After `by` on the same line, the next lines say where the proof's column is.
    col = len(line) if not line.strip() else min((depth(l) for l in kept[1:] if l.strip()), default=0)
    return "\n".join([kept[0]] + [l[min(col, depth(l)):] for l in kept[1:]]).rstrip()


class MiniF2F:
    """244 competition problems. `problems` has the name, statement (to `:= by`), comment and goal of each."""

    def __init__(self, path):
        self.problems = read(path)
        self.by = {p["name"]: p for p in self.problems}

    def ask(self, p, how):
        if how == "chat":
            return CHAT.format(HEADER + p["comment"] + p["statement"] + "\n  sorry")
        return f"{HEADER}/- Where the next proof stops, the goal is\n{p['goal'][-1200:]} -/\n{p['comment']}{p['statement']}\n "

    def key(self, p):
        return p["name"]

    def limit(self, p, how):
        return 30000 if how == "chat" else 1024

    def file(self, p, how, text):
        """(a file to check, without imports) or (None, why not)."""
        if how == "continue":
            lines = text.split("\n")
            body = [lines[0]]
            for l in lines[1:]:
                if l.strip() and not l.startswith(" "):
                    break
                body.append(l)
            # The prompt ends one space into the first line, and the model writes the other.
            body = (" " + "\n".join(body)).rstrip()
            src = p["statement"] + "\n" + body + "\n"
            return (None, "banned") if BANNED.search(body) else (HEADER.split("\n\n", 1)[1] + src, "")
        src = code(text)
        if src is None:
            return None, "no code"
        if squash(p["statement"]) not in squash(src):
            return None, "statement changed"
        if BANNED.search(src):
            return None, "banned"
        # Slips that say nothing about the proof are forgiven: the comment before the theorem ends in `-/]`, or the
        # lines that open the namespaces were left out.
        src = re.sub(r"/--(?:(?!-/).)*-/[^\n]*\n(?=\s*theorem )", "", src, flags=re.S)
        src = "\n".join(l for l in src.split("\n") if not l.startswith("import ")) + "\n"
        return ("" if re.search(r"^open ", src, re.M) else HEADER.split("\n\n", 1)[1]) + src, ""


class Holes:
    """The 521 held-out problems of our own packages. Every one of them asks for part of a theorem that
    is also a problem as a whole, so a chat answer, which gives the whole theorem back, is judged as that."""

    def __init__(self, problems, root, chars=24000):
        every = read(problems)
        self.problems = scored(every)
        self.whole = {(p["pkg"], p["theoremName"]): p for p in every if p["cut"] == "whole"}
        self.root, self.chars = root, chars
        self.shower = Shower(root, [], chars)
        for p in self.problems:
            self.shower.show(p, "file")     # reads the file too

    def key(self, p):
        return p["id"]

    def limit(self, p, how):
        return 8192 if how == "chat" else 64 if p["cut"] == "step" else 192

    def ask(self, p, how):
        shown = self.shower.show(p, "file")
        if how == "continue":
            return shown
        raw = self.shower.files[pathlib.Path(self.root) / p["pkg"] / p["file"]].encode()
        before = raw[: p["cmdStart"]].decode()[-self.chars:]
        head = raw[p["cmdStart"] : p["start"]].decode() + p["before"]
        names = f"-- The proof uses {', '.join(p['lemmas'])}.\n" if p["cut"] == "whole" and p["lemmas"] else ""
        rest = raw[p["stop"] : p["cmdStop"]].decode().rstrip()
        return CHAT.format(before + names + head + "sorry" + rest + "\n")

    def answer(self, p, how, text):
        """(id of the problem it answers, the answer at column 0), or (None, why not)."""
        if how == "continue":
            return p["id"], trim(p, self.ask(p, how), text)[0]
        src = code(text)
        if src is None:
            return None, "no code"
        # The hole's own answer, if all around it came back as it was.
        raw = self.shower.files[pathlib.Path(self.root) / p["pkg"] / p["file"]].encode()
        head = tokens(uncommented(raw[p["cmdStart"] : p["start"]].decode() + p["before"]))
        rest = tokens(raw[p["stop"] : p["cmdStop"]].decode())
        m = re.search(head, src)
        if m and (not rest or (ends := list(re.finditer(rest, src[m.end():])))):
            got = lifted(src, m.end(), m.end() + ends[-1].start() if rest else len(src))
            return (p["id"], got) if got else (None, "no proof")
        # Otherwise a whole proof of the theorem, from `:= by`.
        w = self.whole[(p["pkg"], p["theoremName"])]
        m = re.search(tokens(uncommented(w["statement"])) + r"\s*:=\s*by\b", src)
        if not m:
            return None, "statement changed"
        got = lifted(src, m.end(), len(src))
        return (w["id"], got) if got else (None, "no proof")
