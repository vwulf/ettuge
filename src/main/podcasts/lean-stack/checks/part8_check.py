"""What part 8 says about itself, checked against its own script (standard library only).

The cutting rule is EleTts's `chunk` (EleTts/Script.lean): a line joins the
current request if it fits and brings no third speaker.
"""
import pathlib, re
HERE = pathlib.Path(__file__).resolve().parent.parent

def turns(n, lang=""):
    out = []
    for l in (HERE / f"lean-stack-{n}{lang}.txt").read_text().splitlines()[2:]:
        if l.strip() and not l.startswith("==="):
            who, text = l.split(": ", 1)
            out.append((who, text))
    return out

def chunk(ts, limit=1500):
    cs, cur, size = [], [], 0
    for t in ts:
        n = len(t[1])
        if not cur or (size + n <= limit and len({w for w, _ in cur + [t]}) <= 2):
            cur.append(t); size += n
        else:
            cs.append(cur); cur, size = [t], n
    return cs + [cur]

# (language, the words Ravi asks with, the words Nikhil finds the cast list with)
for lang, asks, finds in [("", "how many lines I've got", "The first line's the cast"),
                          (".kn", "ಇನ್ನು ಎಶ್ಟು ಸಾಲು ಉಳಿದಿದೆ", "ಮೊದಲ ಸಾಲಿನಲ್ಲಿ ಆಡುವವರ ಪಟ್ಟಿ")]:
    print("Ellara Kannada" if lang else "English")
    total = 0
    for n in range(1, 9):
        ts = turns(n, lang); cs = chunk(ts); total += len(cs)
        assert [t for c in cs for t in c] == ts and all(len({w for w, _ in c}) <= 2 for c in cs)
        assert [w for w, _ in ts] == [w for w, _ in turns(n)], "the two languages must have the same turns"
        words = sum(len(t[1].split()) for t in ts)
        print(f"  part {n}: {len(ts)} lines, {words} words, {len(cs)} requests")
    print("  requests in all:", total)

    ts = turns(8, lang)
    style = (HERE / f"lean-stack-8{lang}.txt").read_text().splitlines()[1]
    for s in ["Ravi is the host, a curious and friendly layman who enjoys being surprised.",
              "Zoya is brisk, practical and dry.", "Lakshmi is calm, precise and quietly amused."]:
        assert s in style and any(s in t for w, t in ts if w == "Nikhil"), s
    i = next(k for k, (w, t) in enumerate(ts) if asks in t)
    print("  Ravi's lines after he asks:", sum(w == "Ravi" for w, _ in ts[i + 1:]), "| Nikhil says:", ts[i + 1][1])
    turn = next(k for k, (w, t) in enumerate(ts) if w == "Nikhil" and t.startswith(finds))
    w = [len(t.split()) for _, t in ts]
    print(f"  the discovery starts {100 * sum(w[:turn]) / sum(w):.0f}% of the way through")
