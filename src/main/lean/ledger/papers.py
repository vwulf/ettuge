#!/usr/bin/env python3
"""Reads the claims of the Lean stack's papers and finds the proof of each.

Every theorem, proposition, lemma and corollary of a paper links to lines of the
Lean source, pinned to a commit. This script finds what was declared on those
lines, looks the name up in today's source, and writes `papers.tsv`. It needs the
pinned commits, so fetch them first if git does not have them. `ledger.py` does the
rest, and needs only `papers.tsv`.
"""
import re, subprocess, sys
from pathlib import Path
from source import LEAN, ROOT, declarations, enclosing

VEC_LAWFUL = "proofformer:ProofFormer.Vec.instLawfulApplicative"
PAPERS = [
    ("ele-paper", "Ele"), ("eletts-paper", "EleTts"), ("rlm-paper", "λ-RLM"),
    ("lmproof-core", "The Shared Core of lmproof"), ("lmproof-paper", "The Models of lmproof"),
    ("proofformer-paper", "ProofFormer"), ("torchproof-paper", "torchproof"),
    ("torchproof-proofs", "torchproof, the proofs"), ("tileproof-paper", "tileproof"),
    ("tileproof-proofs", "tileproof, the proofs"), ("jaxproof-paper", "jaxproof"),
]
# Claims whose links do not lead to a theorem: what does prove them.
OTHERWISE = {
    ("ele-paper", "Removal is derivable"): "ele:Ele.Remove.head ele:Ele.Remove.tail",
    ("rlm-paper", "Termination"): "ele:EleRlm.build",
    ("rlm-paper", r"Termination of $\phi$"): "ele:EleRlm.phi",
    ("proofformer-paper", r"$\Vect n$ is a lawful applicative"): VEC_LAWFUL,
    ("proofformer-paper", r"$\Tree$ is a lawful applicative"): "proofformer:ProofFormer.Tree.instLawfulApplicative",
    ("proofformer-paper", r"$\Dist P$ is lawful when $P$ is a monoid"): "proofformer:ProofFormer.Dist.instLawfulApplicativeOfMonoid",
    ("torchproof-proofs", "Vectors are a lawful applicative"): VEC_LAWFUL,
    ("tileproof-paper", "A write changes its own entry only"): "tileproof:TileProof.MatOf.write_read_self tileproof:TileProof.MatOf.write_read_other",
    ("tileproof-proofs", "A model"): "tileproof:TileProof.SoftmaxModel.F4.model",
    ("tileproof-paper", "The invariant"): "tileproof-proofs:TileProofProofs.step_inv tileproof-proofs:TileProofProofs.run_inv",
}
# Titles for claims that have none in their paper, by label or number.
TITLES = {
    ("ele-paper", "thm:memory"): "Handler order is the memory model",
    ("ele-paper", "prop:linearize"): "What the search finds replays",
    ("rlm-paper", "lem:chunks"): "Cutting into chunks",
    ("rlm-paper", "lem:depth"): "The planned depth is enough",
    ("lmproof-core", "lem:chunks"): "Cutting into words loses nothing",
    ("proofformer-paper", "Corollary 7.7"): "The kernel application is exact on polynomials",
    ("torchproof-paper", "Theorem 5.1"): "The tensor block is the applicative block",
    ("torchproof-proofs", "thm:lawful"): "Vectors are a lawful applicative",
    ("torchproof-proofs", "lem:foldl"): "The counit is the sum",
    ("torchproof-proofs", "lem:getsum"): "Sums of vectors, entry by entry",
    ("torchproof-proofs", "lem:permbasic"): "Permutations commute with the vector operations",
    ("torchproof-proofs", "lem:softmaxperm"): "Softmax commutes with permutations",
    ("torchproof-proofs", "lem:dense"): "The dense backend, operation by operation",
    ("torchproof-proofs", "Corollary 5.3"): "The tensor block is equivariant",
    ("torchproof-proofs", "thm:pointwise"): "Pointwise operations",
    ("torchproof-proofs", "lem:offsets"): "Offsets from strides",
    ("torchproof-proofs", "Theorem 11.3"): "The decomposition of `t`",
    ("torchproof-proofs", "Lemma 12.1"): "Basis tensors",
    ("torchproof-proofs", "thm:rat"): "The laws hold for the model's own rational code",
    ("tileproof-paper", "Lemma 4.1"): "What a masked load reads",
    ("tileproof-paper", "Lemma 4.2"): "A write changes its own entry only",
    ("tileproof-paper", "Theorem 12.2"): "The invariant",
    ("tileproof-paper", "Theorem 13.2"): "The fused attention kernel",
    ("tileproof-paper", "Theorem 13.3"): "Fused attention is jaxproof's program",
    ("tileproof-paper", "Theorem 13.4"): "The six launches are ProofFormer's block",
    ("jaxproof-paper", "Theorem 4.2"): "The traced program computes the block of the dense backend",
    ("jaxproof-paper", "Theorem 4.3"): "The traced program computes ProofFormer's block",
    ("jaxproof-paper", "Theorem 8.1"): "The training program's first result is the block",
}
SYMBOLS = [(r"\\(?:texttt|kw)\{((?:[^{}]|\\_)*)\}", r"`\1`"), (r"\\(?:textit|mathsf)\{([^}]*)\}", r"\1"),
           (r"\\beta\b", "β"), (r"\\phi\b", "φ"), (r"\\lambda\b", "λ"), (r"\\Vect n", "Vec n"), (r"\\Uc\b", "U"),
           (r"\\Tc\b", "T"), (r"\\(Abort|Env|Var|Emit|Tree|Dist)\b", r"\1"), (r"\\_", "_"), (r"\$", "")]
CLAIMS = "theorem|proposition|lemma|corollary"
NUMBERED = CLAIMS + "|definition"


def argument(s, i):
    """The argument in braces that starts at `s[i]`, and where it ends."""
    depth, j = 0, i
    while True:
        if s[j] == "\\":
            j += 2
            continue
        depth += {"{": 1, "}": -1}.get(s[j], 0)
        j += 1
        if depth == 0:
            return s[i + 1:j - 1], j


def macros(s):
    """The macros of a paper that lead to links into the source."""
    found = {}
    for m in re.finditer(r"\\newcommand\{?\\(\w+)\}?(?:\[(\d)\])?(?=\{)", s):
        found[m[1]] = (int(m[2] or 0), argument(s, m.end())[0])
    useful = {n for n, (_, b) in found.items() if "blob/" in b or n == "lm"}
    while True:
        more = {n for n, (_, b) in found.items() if any(re.search(r"\\%s(?![a-zA-Z])" % u, b) for u in useful)} - useful
        if not more:
            return {n: found[n] for n in useful}
        useful |= more


def expand(s, table):
    for _ in range(8):
        for name, (count, body) in table.items():
            out, i = [], 0
            for m in re.finditer(r"\\%s(?![a-zA-Z])\s*" % name, s):
                if m.start() < i:
                    continue
                out.append(s[i:m.start()])
                j, text = m.end(), body
                for k in range(count):
                    if j >= len(s) or s[j] != "{":
                        break
                    value, j = argument(s, j)
                    text = text.replace("#%d" % (k + 1), value)
                out.append(text)
                i = j
            s = "".join(out) + s[i:]
    return s


def plain(t):
    """A title without its links and most of its LaTeX."""
    t = re.sub(r"\\nm\{([^{}]*)\}", lambda m: "`" + m[1].replace("\\_", "_") + "`", t)
    t = re.sub(r"\\label\{[^}]*\}", "", t)
    t = re.sub(r"\\href\{[^{}]*\}\{(?:[^{}]|\{[^{}]*\})*\}", "", t)
    return re.sub(r"[\s,–-]+$", "", " ".join(t.split()))


def claims(paper):
    s = (ROOT / f"src/main/tex/{paper}/{paper}.tex").read_text()
    s = re.sub(r"(?<!\\)%.*", "", s)
    table = macros(s)
    body = s[s.index("\\begin{document}"):]
    section = number = 0
    marks = list(re.finditer(r"\\section\{|\\begin\{(%s)\}" % NUMBERED, body))
    for k, m in enumerate(marks):
        if not m[1]:
            section, number = section + 1, 0
            continue
        number += 1
        if m[1] == "definition":
            continue
        end = body.index("\\end{%s}" % m[1], m.end())
        until = marks[k + 1].start() if k + 1 < len(marks) else len(body)
        # The links may follow the statement; the proof's own are not the claim's.
        rest = body[end:until]
        if m2 := re.search(r"\\begin\{proof\}(.*?)\\end\{proof\}", rest, re.S):
            tail = re.match(r"(?:\s*\\lean\w?\{.*)+", rest[m2.end():])
            rest = rest[:m2.start()] + (tail[0] if tail else "")
        else:
            rest = rest[:rest.find("\n\n")]
        text, after = body[m.end():end], ""
        title = ""
        if text.startswith("["):
            depth = 0
            for i, c in enumerate(text):
                depth += {"[": 1, "]": -1, "{": 1, "}": -1}.get(c, 0)
                if depth == 0:
                    title, after = text[1:i], text[i + 1:]
                    break
        else:
            after = text
        links = re.findall(r"blob/([0-9a-f]{40})/([^}#\\]*)\\#L(\d+)", expand(title + after + rest, table))
        named = re.findall(r"\\(?:nm|lean\w?)\{([^{}]*)\}", title + after + rest)
        named = [n.strip() for group in named for n in group.replace("\\_", "_").split(",")]
        label = re.search(r"\\label\{([^}]*)\}", title + text[:200])
        yield f"{m[1].capitalize()} {section}.{number}", plain(expand(title, table)), label and label[1], links, named


def main():
    today = declarations()
    rows = []
    for paper, _ in PAPERS:
        for number, title, label, links, named in claims(paper):
            names = []
            for sha, path, line in links:
                old = subprocess.run(["git", "show", f"{sha}:{path}"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
                d = enclosing(old, int(line))
                if d is None:
                    continue
                package = Path(path).relative_to(LEAN.relative_to(ROOT)).parts[0]
                now = today.get((package, d.name))
                if now is None:
                    print(f"{paper} {number}: {d.name} ({path}:{line}) has another name today", file=sys.stderr)
                elif now.kind == "theorem" and (package, d.name) not in names:
                    names.append((package, d.name))
            # A link for a list of names leads to the first; find the others beside it.
            packages = {p for p, _ in names} or {Path(p).relative_to(LEAN.relative_to(ROOT)).parts[0] for _, p, _ in links}
            for n in named:
                same = [k for k, d in today.items() if k[0] in packages and d.kind == "theorem" and (k[1] == n or k[1].endswith("." + n))]
                near = [k for k in same if today[k].path in {today[x].path for x in names}]
                same = same if len(same) == 1 else near
                if len(same) == 1 and same[0] not in names:
                    names.append(same[0])
            title = TITLES.get((paper, label)) or TITLES.get((paper, number)) or title
            proofs = OTHERWISE.get((paper, title)) or " ".join(f"{p}:{n}" for p, n in names)
            for a, b in SYMBOLS:
                title = re.sub(a, b, title)
            if not title or "\\" in title:
                sys.exit(f"{paper} {number}: give it a title in TITLES ({title!r})")
            rows.append([paper, number, title if not title[0].isascii() else title[0].upper() + title[1:], proofs])
            if not proofs:
                print(f"{paper} {number} {title}: no theorem", file=sys.stderr)
    (Path(__file__).parent / "papers.tsv").write_text("".join("\t".join(r) + "\n" for r in rows))
    print(len(rows), "claims,", sum(1 for r in rows if r[3]), "with a theorem")


if __name__ == "__main__":
    main()
