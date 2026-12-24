"""The declarations in the Lean source, found by reading its text."""
import re
from collections import namedtuple
from pathlib import Path

LEAN = Path(__file__).resolve().parent.parent
ROOT = LEAN.parent.parent.parent

Declaration = namedtuple("Declaration", "kind name line")
HEAD = re.compile(
    r"\s*(?:@\[[^\]]*\]\s*)*((?:private |protected |noncomputable |scoped |partial |unsafe |nonrec )*)"
    r"(theorem|lemma|def|abbrev|structure|inductive|instance|class inductive|class|opaque)\s+(?:\(priority := \w+\)\s*)?([^\s({\[:]+)?")


def scan(text):
    """Every named declaration of a file, with its full name and line."""
    stack, comment = [], 0
    for i, line in enumerate(text.split("\n"), 1):
        opened = comment
        comment = max(0, comment + line.count("/-") - line.count("-/"))
        if opened:
            continue
        if m := re.match(r"(?:noncomputable |public )*(namespace|section)\b\s*(\S*)", line):
            stack.append((m[1], m[2]))
        elif m := re.match(r"mutual\b", line):
            stack.append(("mutual", ""))
        elif re.match(r"end\b", line) and stack:
            stack.pop()
        elif (m := HEAD.match(line)) and m[3]:
            name = m[3]
            if name.startswith("_root_."):
                name = name[7:]
            else:
                name = ".".join([n for k, n in stack if k == "namespace"] + [name])
            yield Declaration("theorem" if m[2] == "lemma" else m[2], name, i)


def enclosing(text, line):
    """The declaration at a line, or the next one if that is its comment. An instance
    without a name has none here: its neighbours do not stand for it."""
    if re.match(r"instance\s*[:\[({]", text.split("\n")[line - 1]):
        return None
    ds = list(scan(text))
    here = [d for d in ds if d.line == line] or [d for d in ds if line < d.line <= line + 6]
    return here[0] if here else next((d for d in reversed(ds) if d.line < line), None)


def files():
    for p in sorted(LEAN.rglob("*.lean")):
        if ".lake" not in p.parts:
            yield p


Now = namedtuple("Now", "kind path line")


def declarations():
    """Every declaration of today's source, by package and full name."""
    found = {}
    for p in files():
        rel = p.relative_to(LEAN)
        for d in scan(p.read_text()):
            found.setdefault((rel.parts[0], d.name), Now(d.kind, str(rel), d.line))
    return found
