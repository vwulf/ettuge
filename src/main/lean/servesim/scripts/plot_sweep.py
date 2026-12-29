"""Draws figures/split-or-chunks.png from files that `servesim sweep csv=FILE` wrote.

    python3 scripts/plot_sweep.py figures/split-or-chunks.png 3 SWEEP.csv 10 SWEEP.csv ...

Each number is the overhead of a pass (`extra=`) in the files after it. A kind of traffic in
a later file with the same overhead replaces that in an earlier one.
"""
import csv
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap

INK, SOFT = "#191919", "#666666"
# Blue where chunks serve more, orange where splitting does, gray where they are equal.
COLORS = LinearSegmentedColormap.from_list("", ["#6faaf0", "#eeeeee", "#f79a6b"])
plt.rcParams.update({"font.family": "sans-serif", "font.size": 9, "text.color": INK,
                     "xtick.color": SOFT, "ytick.color": SOFT, "axes.labelcolor": SOFT})
FIRST, EACH = [0.5, 1, 2, 5, 10], [15, 20, 30, 50, 100, 200]
TITLES = {
    "documents": "documents\n8,000 in, 230 out",
    "coding agent, nothing in store": "coding agent, nothing in store\n22,000 in, 400 out",
    "coding agent, 95% in store": "coding agent, 95% in store\n22,000 in, 400 out",
    "chat": "chat\n1,400 in, 300 out",
    "reasoning": "reasoning\n1,000 in, 4,000 out",
}


def read(path):
    out = {}
    for r in csv.DictReader(open(path)):
        best = out.setdefault(r["kind"], {}).setdefault((float(r["first"]), float(r["each"])), [0.0, 0.0])
        i = r["plan"].startswith("split")
        best[i] = max(best[i], float(r["rate"]))
    return out


def main(target, args):
    rows, overhead = {}, None
    for a in args:
        if a.isdigit():
            overhead = int(a)
        else:
            rows.setdefault(overhead, {}).update(read(a))
    fig, axes = plt.subplots(len(rows), len(TITLES), figsize=(15, 2.9 * len(rows) + 0.9), dpi=160, squeeze=False)
    for i, ((overhead, kinds), line) in enumerate(zip(rows.items(), axes)):
        for (kind, title), ax in zip(TITLES.items(), line):
            for y, f in enumerate(FIRST):
                for x, e in enumerate(EACH):
                    chunks, split = kinds[kind][f, e]
                    if max(chunks, split) == 0:
                        color, text = "white", "–"
                    elif min(chunks, split) == 0:
                        color, text = COLORS(1.0 if split else 0.0), "split\nonly" if split else "chunks\nonly"
                    else:
                        q = split / chunks
                        color, text = COLORS(min(1.0, max(0.0, (q - 0.5) if q < 1 else 0.5 + (1 - 1 / q)))), f"{q:.1f}"
                    ax.add_patch(plt.Rectangle((x - 0.47, y - 0.46), 0.94, 0.92, color=color, linewidth=0))
                    ax.text(x, y, text, ha="center", va="center", fontsize=9 if len(text) < 4 else 6.5, linespacing=0.95,
                            color=INK if text != "–" else SOFT)
            ax.set(xlim=(-0.5, 5.5), ylim=(-0.5, 4.5))
            ax.set_xticks(range(6), EACH)
            ax.set_yticks(range(5), [f"{f:g}" for f in FIRST])
            ax.tick_params(length=0)
            for s in ax.spines.values():
                s.set_visible(False)
            if i == 0:
                ax.set_title(title, fontsize=9.5, color=INK)
            if i == len(rows) - 1:
                ax.set_xlabel("a token every … ms")
        line[0].set_ylabel(f"{overhead} ms overhead a pass\n\nfirst token within … s")
    fig.suptitle("Simulated: the load that the best split of four machines carries, over that of the best chunk size",
                 x=0.01, ha="left", fontsize=12.5)
    fig.text(0.01, 0.012, "Above 1 (orange) splitting serves more, below 1 (blue) chunks do. Nine in ten requests get their first token and "
             "their tokens in time. –: neither plan can, at any load tried.", color=SOFT)
    fig.tight_layout(rect=(0, 0.035, 1, 0.99))
    fig.savefig(target)


main(sys.argv[1], sys.argv[2:])
