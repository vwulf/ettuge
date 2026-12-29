"""Draws figures/chunked-prefill.png from files that `lmproof-kv-serve times=FILE` wrote.

    python3 scripts/plot_serve.py figures/chunked-prefill.png TIMES.csv ...
"""
import csv
import sys
from collections import defaultdict

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

INK, SOFT, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
BLUE, ORANGE = "#257de0", "#f47230"
plt.rcParams.update({"font.family": "sans-serif", "font.size": 10, "text.color": INK, "axes.edgecolor": AXIS,
                     "xtick.color": SOFT, "ytick.color": SOFT, "axes.labelcolor": SOFT})


def read(path):
    runs = defaultdict(lambda: defaultdict(list))
    for r in csv.DictReader(open(path)):
        runs[r["plan"]][r["event"]].append(float(r["ms"]) / 1000)
    out = {}
    for plan, e in runs.items():
        arrived, first = e["arrived"][0], e["first"][0]
        # Up to the first pass that ended after the prompt's first token (or with it).
        waits, last = [], None
        for t in e["wrote"]:
            if last is not None and t > arrived and last < first:
                waits.append((t - arrived, t - last))
            last = t
        out[plan] = (first - arrived, waits)
    return out


def main(target, files):
    runs = [read(f) for f in files]
    fig, (a, b) = plt.subplots(1, 2, figsize=(11, 4.6), dpi=160)
    for ax in (a, b):
        ax.grid(True, color=GRID, linewidth=0.8)
        ax.set_axisbelow(True)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        ax.tick_params(length=0)
    for prefix, color, marker, name in (("between", BLUE, "o", "a pass for the chunk, then one for the streams"),
                                        ("together", ORANGE, "s", "chunk and streams in the same pass")):
        pts = [(max(w for _, w in r[p][1]), r[p][0]) for r in runs for p in r if p.startswith(prefix)]
        a.scatter(*zip(*pts), s=52, color=color, marker=marker, edgecolor="white", linewidth=1, label=name, zorder=3)
    whole = [(max(w for _, w in r["whole"][1]), r["whole"][0]) for r in runs]
    a.scatter(*zip(*whole), s=58, color=INK, marker="D", edgecolor="white", linewidth=1, label="whole prompt in one pass", zorder=3)
    for size in ("512", "128", "32"):
        x = max(w for r in runs for p in r if p.endswith(":" + size) for _, w in r[p][1])
        y = max(r[p][0] for r in runs for p in r if p.endswith(":" + size))
        a.annotate(f"chunks of {size}", (x, y), xytext=(0, 10), textcoords="offset points", ha="center", color=INK)
    a.set_xscale("log")
    a.set_xlim(1, 150)
    a.set_ylim(0, 150)
    a.set_xticks([1, 3, 10, 30, 100], ["1", "3", "10", "30", "100"])
    a.minorticks_off()
    a.set_xlabel("Longest wait of a stream between two tokens (s, log scale)")
    a.set_ylabel("Time to the prompt's first token (s)")
    a.set_title("Smaller chunks: shorter waits, later first token", loc="left", fontsize=11, color=INK)
    a.legend(frameon=False, loc="lower left", labelcolor=SOFT, fontsize=9)
    for plan, color in (("between:512", "#84b9f3"), ("between:128", BLUE), ("between:32", "#0f4a96")):
        waits = runs[0][plan][1]
        # The last wait has only what was left of the prompt in it.
        t, w = zip(*waits[:-1])
        b.plot(t, w, color=color, linewidth=2, marker="o" if len(t) < 40 else None, markersize=4)
        b.annotate(f"chunks of {plan.split(':')[1]}", (t[-1], w[-1]), xytext=(6, 0), textcoords="offset points",
                   va="center", color=INK)
    b.set_xlim(0, 160)
    b.set_ylim(0, 18)
    b.set_xlabel("Time since the prompt arrived (s)")
    b.set_ylabel("Wait of a stream for its next token (s)")
    b.set_title("With a fixed chunk size the waits keep growing", loc="left", fontsize=11, color=INK)
    fig.tight_layout(w_pad=3)
    fig.savefig(target)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
