#!/usr/bin/env python3
"""The ledger of the Lean stack: what is proved, tested, argued, trusted and open.

    ledger.py check         every proof and test that the ledger names exists
    ledger.py lean PACKAGE  a Lean file that checks the package's proofs: each is
                            there, and rests on Lean's three standard axioms only
                            (those in NATIVE may use `native_decide`)
    ledger.py page          write the page, src/main/md/pl/lean-ledger.md

`claims.tsv` is written by hand, `papers.tsv` by `papers.py`. CI runs `check`, and
that the page is current; each package's own workflow runs its Lean file.
"""
import re, sys
from collections import Counter
from pathlib import Path
from source import LEAN, ROOT, declarations
from papers import PAPERS

HERE = Path(__file__).parent
PAGE = ROOT / "src/main/md/pl/lean-ledger.md"
FLOWS = ROOT / ".github/workflows"
GITHUB = "https://github.com/vwulf/ettuge/blob/master"
# Proofs that also trust compiled code (`native_decide`), and why.
NATIVE = {
    "tileproof:TileProof.SoftmaxModel.F4.model": "for two facts about `Float` that Lean's logic cannot compute",
}
MARKS = ["proved", "tested", "argued", "trusted", "open"]


def rows(name):
    for line in (HERE / name).read_text().splitlines():
        if line and not line.startswith("#"):
            yield line.split("\t")


def tokens(evidence):
    """The evidence of a claim: a step's name may have spaces."""
    return re.findall(r"step:[\w-]+\.yml(?::.*?(?=\s(?:step|exe|guard):|$))?|\S+", evidence)


def argued():
    """The claims of the papers that no theorem proves."""
    return [r for r in rows("papers.tsv") if not r[3]]


def executables():
    found = set()
    for p in LEAN.glob("*/lakefile.*"):
        text = p.read_text()
        names = re.findall(r"lean_exe\s+«?([\w-]+)", text) + re.findall(r'\[\[lean_exe\]\]\s*name = "([^"]+)"', text)
        found |= {(p.parent.name, n) for n in names}
    return found


def in_ci(name):
    """The workflows that run an executable."""
    return [p.name for p in sorted(FLOWS.glob("*.yml"))
            if re.search(r"(?:bin/|exe )%s(?![\w-])" % re.escape(name), p.read_text())]


def problems():
    today, exes = declarations(), executables()
    def proof(where, t):
        package, name = t.split(":")
        if (package, name) not in today and not name.split(".")[-1].startswith("inst"):
            yield f"{where}: no {name} in {package}"
    for area, claim, mark, evidence in rows("claims.tsv"):
        where = f"{area}: {claim}"
        if mark not in MARKS:
            yield f"{where}: unknown mark {mark}"
        if mark == "proved":
            for t in tokens(evidence):
                yield from proof(where, t)
        if mark == "tested":
            for t in tokens(evidence):
                kind, _, rest = t.partition(":")
                if kind == "exe":
                    package, name = rest.split("/")
                    if (package, name) not in exes:
                        yield f"{where}: no executable {name} in {package}"
                    elif not in_ci(name):
                        yield f"{where}: no workflow runs {name}"
                elif kind == "step":
                    flow, _, step = rest.partition(":")
                    if not (FLOWS / flow).exists() or (step and f"- name: {step}\n" not in (FLOWS / flow).read_text()):
                        yield f"{where}: no step {step!r} in {flow}"
                elif kind == "guard":
                    if not (LEAN / rest).exists() or "#guard" not in (LEAN / rest).read_text():
                        yield f"{where}: no #guard in {rest}"
                else:
                    yield f"{where}: cannot read {t!r}"
    # Every claim of the papers is in papers.tsv.
    listed = Counter(r[0] for r in rows("papers.tsv"))
    for paper, _ in PAPERS:
        text = re.sub(r"(?<!\\)%.*", "", (ROOT / f"src/main/tex/{paper}/{paper}.tex").read_text())
        n = len(re.findall(r"\\begin\{(?:theorem|proposition|lemma|corollary)\}", text))
        if n != listed[paper]:
            yield f"{paper} has {n} claims, papers.tsv has {listed[paper]}: run papers.py"
    for paper, number, title, evidence in rows("papers.tsv"):
        for t in evidence.split():
            yield from proof(f"{paper} {number}", t)


def lean(package):
    today, names = declarations(), []
    for r in [*rows("claims.tsv"), *rows("papers.tsv")]:
        for t in r[3].split():
            p, _, name = t.partition(":")
            if p == package and name not in names:
                names.append(name)
    if not names:
        sys.exit(f"the ledger has no proofs in {package}")
    # Instances without a name in the source are found by their given names, through the
    # modules of the package's other proofs.
    modules = {today[package, n].path for n in names if (package, n) in today}
    print("import Lean")
    for path in sorted(modules):
        print("import " + ".".join(Path(path).with_suffix("").parts[1:]))
    print("""
open Lean Elab Command

run_cmd
  let env ← getEnv
  let mut bad := 0
  let native : List Name := [""" + ", ".join("`" + n for n in names if f"{package}:{n}" in NATIVE) + """]
  let mut all : NameMap Name := {}
  for (n, _) in env.constants.map₁.toList do
    if let some u := privateToUserName? n then all := all.insert u n
  for n in [""" + ",\n    ".join("`" + n for n in names) + """] do
    let some c := if env.contains n then some n else all.find? n
      | logError m!"{n} is not there"; bad := bad + 1
    let native := native.contains n
    let extra := (← liftCoreM (collectAxioms c)).filter fun a =>
      !(native && (a.toString.splitOn "._native.native_decide.").length > 1) && !#[``propext, ``Classical.choice, ``Quot.sound].contains a
    unless extra.isEmpty do
      logError m!"{n} depends on {extra}"; bad := bad + 1
  if bad == 0 then logInfo "every proof is there, on the axioms that the ledger allows\"""")


def link(t, today):
    package, _, name = t.partition(":")
    short = ".".join(name.split(".")[-2:]) if name.split(".")[-1] in {"run", "head", "tail"} else name.split(".")[-1]
    d = today.get((package, name))
    shown = f"[`{short}`]({GITHUB}/src/main/lean/{d.path})" if d else f"`{short}`"
    return shown + (f" (also trusts compiled code, {NATIVE[t]})" if t in NATIVE else "")


def shown(mark, evidence, today):
    if mark in ("trusted", "open"):
        return evidence
    out = []
    for t in tokens(evidence):
        kind, _, rest = t.partition(":")
        if mark == "proved":
            out.append(link(t, today))
        elif kind == "exe":
            out.append(f"[`{rest.split('/')[1]}`]({GITHUB}/src/main/lean/{rest.split('/')[0]})")
        elif kind == "step":
            flow, _, step = rest.partition(":")
            out.append(f"[{step or flow}]({GITHUB}/.github/workflows/{flow})")
        else:
            out.append(f"[examples]({GITHUB}/src/main/lean/{rest})")
    return ", ".join(out)


def page():
    today = declarations()
    claims, papers = list(rows("claims.tsv")), list(rows("papers.tsv"))
    count = Counter(r[2] for r in claims)
    proved = sum(1 for r in papers if r[3])
    out = [f"""# The Ledger: What the Lean Stack Proves, Tests and Trusts

*Dec 23, 2026 · Vishwas*

> This page is written by a script from [`src/main/lean/ledger`]({GITHUB}/src/main/lean/ledger). For every change, CI checks that each proof named here is in the code and rests on Lean's three standard axioms only (the page says where one also trusts compiled code), and that each test named here is run by a workflow.

The [Lean stack](../Essays/lean-stack) has proofs about models and tests of the code around them. It is easy to read a proof as saying more than it does. This page says for each claim which it is.

| Mark | It means | Claims |
|---|---|---|
| **proved** | a theorem that Lean checks, about the definitions in the code | {count['proved']} |
| **tested** | a program in CI checks it, on examples or random inputs; it can still be false | {count['tested']} |
| **trusted** | assumed: Lean cannot see it, and no test is about it alone | {count['trusted']} |
| **open** | not known to hold, or not stated yet | {count['open']} |

A proof is about exact arithmetic wherever numbers appear. That `Float` comes close is tested, never proved.
"""]
    area = None
    for a, claim, mark, evidence in claims:
        if a != area:
            area = a
            out.append(f"\n## {a}\n\n| Claim | Mark | By |\n|---|---|---|")
        out.append(f"| {claim} | {mark} | {shown(mark, evidence, today)} |")
    out.append(f"""

## The papers

Every theorem, proposition, lemma and corollary of the stack's papers: {len(papers)}, of which {proved} are proved in Lean. The others are argued on paper only:
""")
    names = dict(PAPERS)
    for paper, number, title, _ in argued():
        out.append(f"- [{names[paper]}]({paper}.pdf), {number}: {title}. {ARGUED[paper, title]}")
    for paper, name in PAPERS:
        mine = [r for r in papers if r[0] == paper]
        out.append(f"\n### {name}\n\n[PDF]({paper}.pdf) · {sum(1 for r in mine if r[3])} of {len(mine)} proved in Lean\n\n| | Claim | Proved by |\n|---|---|---|")
        for _, number, title, evidence in mine:
            out.append(f"| {number} | {title} | {', '.join(link(t, today) for t in evidence.split()) or 'on paper only'} |")
    return "\n".join(out) + "\n"


# What stands behind the claims that are argued on paper only.
ARGUED = {
    ("lmproof-core", "Row locality"): "The next two rest on it.",
    ("lmproof-paper", "Resume is exact"): "`lmproof-train --check` tests it bit for bit.",
    ("lmproof-paper", "The cache is the recomputation"): "`lmproof-decode` and `lmproof-smol` test it bit for bit.",
    ("proofformer-paper", "The kernel application is exact on polynomials"): "It follows from Theorem 7.5 by linearity.",
}


def main():
    what = sys.argv[1:]
    if what == ["check"]:
        bad = list(problems())
        if PAGE.read_text() != page():
            bad.append("the page is not current: run ledger.py page")
        print("\n".join(bad) or "every proof and test in the ledger exists, and the page is current")
        sys.exit(bool(bad))
    elif what == ["page"]:
        PAGE.write_text(page())
    elif len(what) == 2 and what[0] == "lean":
        lean(what[1])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
