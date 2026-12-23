"""Compare tactic choosers on the sweep's data.

    python3 -I scripts/choosers.py sweep-*.jsonl [--tamev DIR] > results.md

Each goal has, for each tactic of the portfolio, whether it closed the goal
alone and how long it took. A chooser orders the tactics for a goal; they are
tried in that order until one works, and the goal costs the time of every
tactic tried. The choosers:

- fixed order: one order for every goal, built greedily on the training goals
  (next, the tactic that closes the most still-open goals per second spent);
- decision tree: per-tactic success predicted from the goal's symbols
  (ℕ, ℝ, ≤, ∑, Finset, ...) by one scikit-learn tree, tactics tried by
  predicted success per expected second;
- TAMEV-Micro, zero-shot: the goal as context, "Which tactic proves this
  goal?", the tactics (with a one-line gloss) as options, tried by probability;
- TAMEV-Micro's encoder, trained head: its pooled goal vector as features, a
  logistic regression per tactic, ordered like the tree;
- perfect: the fastest tactic that works, first (the bound).

Mathlib goals are split by module (a fifth of the modules held out); ettuge's
own proofs are a second held-out set. The TAMEV rows need the checkpoint
(lmproof's scripts/fetch-tamev.sh) and torch + transformers, and run the same
float64 rebuild as lmproof's scripts/make-tamev-fixtures.py, which Lean
matches to 1e-15.
"""
import argparse
import hashlib
import json
import re
import sys

import numpy as np

GLOSS = {
    "rfl": "rfl: both sides are equal by definition",
    "trivial": "trivial: the goal is True or an assumption",
    "simp": "simp: rewrite with the simp lemmas",
    "simp_all": "simp_all: simplify the goal and all hypotheses",
    "norm_num": "norm_num: evaluate numerals and arithmetic",
    "omega": "omega: linear arithmetic over natural numbers and integers",
    "linarith": "linarith: linear inequalities over ordered fields",
    "nlinarith": "nlinarith: nonlinear inequalities, products of hypotheses",
    "positivity": "positivity: show an expression is positive or nonnegative",
    "ring": "ring: an identity of commutative rings",
    "tauto": "tauto: propositional logic",
    "aesop": "aesop: search with safe and unsafe rules",
    "grind": "grind: congruence closure, case splits and arithmetic",
}

SYMS = ["ℕ", "ℤ", "ℚ", "ℝ", "ℂ", "=", "≠", "≤", "<", "↔", "∀", "∃", "∧", "∨", "¬", "→", "∣", "%",
        "^", "*", "+", "-", "/", "∑", "∏", "∫", "‖", "|", "⁻¹", "∘", "∈", "⊆", "∩", "∪", "ᶜ", "⊤", "⊥",
        "↑", "!", "√", "π", "⋯", "fun", "Finset", "Set", "List", "Multiset", "Matrix", "Polynomial",
        "deriv", "Real.exp", "Real.log", "Real.sin", "Real.cos", "Filter", "Tendsto", "Continuous",
        "Measurable", "MeasureTheory", "Function", "Nat.card", "Fintype", "card", "max", "min", "abs",
        "Even", "Odd", "Prime", "gcd", "Group", "Ring", "Field", "Module", "TopologicalSpace",
        "Monoid", "Order", "Lattice", "IsUnit", "Injective", "Surjective", "Decidable", "Type", "Prop",
        "0", "1", "2"]


def feats(goal):
    v = [goal.count(s) for s in SYMS]
    v += [len(goal), goal.count("{") + goal.count("[") + goal.count("("), len(re.findall(r"\b\d+\b", goal))]
    return v


def held_out(mod):
    return int(hashlib.sha256(mod.encode()).hexdigest(), 16) % 5 == 0


def cost(order, g):
    t = 0.0
    for k, name in enumerate(order):
        t += g["ms"][name]
        if g["ok"][name]:
            return t, k + 1, True
    return t, len(order), False


def evaluate(choose, goals):
    rows = [cost(choose(g), g) for g in goals]
    closable = [r for r, g in zip(rows, goals) if any(g["ok"].values())]
    return {
        "first": np.mean([r[1] == 1 for r in closable]),
        "tries": np.mean([r[1] for r in closable]),
        "ms": np.mean([r[0] for r in closable]),
        "all_ms": np.mean([r[0] for r in rows]),
    }


def greedy_order(goals, tactics):
    order, open_ = [], list(goals)
    rest = list(tactics)
    while rest:
        def score(t):
            wins = sum(g["ok"][t] for g in open_)
            spent = sum(g["ms"][t] for g in open_) / 1000 + 1e-9
            return wins / spent
        t = max(rest, key=score)
        order.append(t)
        rest.remove(t)
        open_ = [g for g in open_ if not g["ok"][t]]
    return order


def by_value(p, mean_ms, tactics):
    # success probability per expected millisecond, ties by the fixed order
    return sorted(tactics, key=lambda t: -p[t] / (mean_ms[t] + 1e-3))


def load(paths):
    goals = []
    for p in paths:
        for line in open(p):
            r = json.loads(line)
            r["ok"] = {t["t"]: t["ok"] for t in r["tactics"]}
            r["ms"] = {t["t"]: t["ms"] for t in r["tactics"]}
            r["leaks"] = sum(t["leak"] for t in r["tactics"])
            r["ettuge"] = not r["module"].startswith("Mathlib")
            goals.append(r)
    return goals


class Tamev:
    def __init__(self, d):
        import torch
        from safetensors.torch import load_file
        from tokenizers import Tokenizer
        from transformers import BertConfig, BertModel
        self.torch = torch
        self.tok = Tokenizer.from_file(f"{d}/tokenizer.json")
        self.tok.no_padding()
        c = BertConfig.from_json_file(f"{d}/backbone-config.json")
        c._attn_implementation = "eager"
        self.bb = BertModel(c, add_pooling_layer=False)
        sd = load_file(f"{d}/model.safetensors")
        self.bb.load_state_dict({k[8:]: v for k, v in sd.items()
                                 if k.startswith("encoder.") and not k.startswith("encoder.pooler.")}, strict=False)
        self.bb = self.bb.double().eval()
        self.wq = sd["pointer_head.q_proj.weight"].double()
        self.wk = sd["pointer_head.k_proj.weight"].double()
        self.t = max(float(sd["pointer_head.temperature"]), 0.05)
        self.cache = {}

    def pooled(self, text, n):
        key = (text, n)
        if key not in self.cache:
            self.tok.enable_truncation(n)
            x = self.torch.tensor([self.tok.encode(text).ids])
            with self.torch.no_grad():
                self.cache[key] = self.bb(input_ids=x, attention_mask=self.torch.ones_like(x)).last_hidden_state[0].mean(0)
        return self.cache[key]

    def context(self, goal):
        return self.pooled(f"{goal}\nWhich tactic proves this goal?", 128)

    def probs(self, goal, tactics):
        c = self.wq @ self.context(goal)
        o = self.torch.stack([self.wk @ self.pooled(GLOSS[t], 48) for t in tactics])
        z = (o @ c) / 8.0 / self.t
        return dict(zip(tactics, self.torch.softmax(z, 0).tolist()))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--tamev")
    a = ap.parse_args()
    goals = load(a.files)
    tactics = [t["t"] for t in goals[0]["tactics"]]
    math = [g for g in goals if not g["ettuge"]]
    train = [g for g in math if not held_out(g["module"])]
    test = [g for g in math if held_out(g["module"])]
    ett = [g for g in goals if g["ettuge"]]
    mean_ms = {t: np.mean([g["ms"][t] for g in train]) for t in tactics}

    print(f"{len(math)} Mathlib goals ({len(train)} train, {len(test)} test, split by module) and {len(ett)} of ettuge's.\n")
    print("| Tactic | closes (train) | mean ms | leaks caught |\n| --- | --- | --- | --- |")
    for t in tactics:
        print(f"| `{t}` | {np.mean([g['ok'][t] for g in train]):.1%} | {mean_ms[t]:.0f} | "
              f"{sum(1 for g in math for x in g['tactics'] if x['t'] == t and x['leak'])} |")
    print(f"\nClosed by some tactic: train {np.mean([any(g['ok'].values()) for g in train]):.1%}, "
          f"test {np.mean([any(g['ok'].values()) for g in test]):.1%}, ettuge {np.mean([any(g['ok'].values()) for g in ett]) if ett else 0:.1%}.\n")

    choosers = {}
    order = greedy_order(train, tactics)
    choosers["fixed order"] = lambda g: order
    print("Fixed order: " + ", ".join(f"`{t}`" for t in order) + "\n")

    from sklearn.tree import DecisionTreeClassifier
    from sklearn.linear_model import LogisticRegression
    X = np.array([feats(g["goal"]) for g in train])
    Y = np.array([[g["ok"][t] for t in tactics] for g in train])
    tree = DecisionTreeClassifier(max_depth=6, min_samples_leaf=10, random_state=0).fit(X, Y)

    def tree_choose(g):
        ps = tree.predict_proba([feats(g["goal"])])
        p = {t: (ps[i][0][list(tree.classes_[i]).index(True)] if True in tree.classes_[i] else 0.0)
             for i, t in enumerate(tactics)}
        return by_value(p, mean_ms, tactics)
    choosers["decision tree (depth 6)"] = tree_choose

    if a.tamev:
        tm = Tamev(a.tamev)
        choosers["TAMEV-Micro, zero-shot"] = lambda g: sorted(tactics, key=lambda t: -tm.probs(g["goal"], tactics)[t])
        E = np.array([tm.context(g["goal"]).numpy() for g in train])
        heads = {}
        for i, t in enumerate(tactics):
            y = Y[:, i]
            heads[t] = None if y.min() == y.max() else LogisticRegression(max_iter=2000, C=1.0).fit(E, y)

        def head_choose(g):
            e = tm.context(g["goal"]).numpy()[None]
            p = {t: (float(Y[0, i]) if heads[t] is None else heads[t].predict_proba(e)[0, 1]) for i, t in enumerate(tactics)}
            return by_value(p, mean_ms, tactics)
        choosers["TAMEV-Micro encoder, trained head"] = head_choose

    choosers["perfect (bound)"] = lambda g: sorted(tactics, key=lambda t: (not g["ok"][t], g["ms"][t]))

    for name, goals_ in [("Mathlib, held-out modules", test), ("ettuge's proofs", ett)]:
        if not goals_:
            continue
        print(f"\n### {name}\n\nOver the goals some tactic closes; time is summed over the tactics tried.\n")
        print("| Chooser | first try works | tries | ms to proof | ms per goal, all goals |\n| --- | --- | --- | --- | --- |")
        for cn, ch in choosers.items():
            r = evaluate(ch, goals_)
            print(f"| {cn} | {r['first']:.1%} | {r['tries']:.2f} | {r['ms']:.0f} | {r['all_ms']:.0f} |")


if __name__ == "__main__":
    main()
