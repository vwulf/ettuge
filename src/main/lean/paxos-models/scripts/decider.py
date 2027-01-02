#!/usr/bin/env python3
"""Laya (github.com/NandhaKishorM/laya, Apache 2.0) as twelve agents, or on single turns. It is no language model: an encoder of 421 million numbers reads a text, a question
and the options once, and gives each option a probability.

  decider.py DIR [--form bare|rules|when]                 for `paxos-models run OUT brief-event … Laya=run:…`, a line of JSON in and one out
  decider.py DIR --changed FILE                           the turns of `paxos-models changed-turns`, under the usual rule and under a changed one
  decider.py DIR --turns FILE [--last N]                  the turns of `paxos-models turns`, told in each way, with the options in both orders; and then with a last layer of our own

DIR is a checkpoint as on Hugging Face, convaiinnovations/laya for one. `bare`: the message and the note, and a plain question. `rules`: the question is the rules of the role. `when`: each option comes with when it is
right, which is how Laya's makers mean it to be told something. The model is built here from its weights, after the code that is published with them.
"""
import argparse, json, pathlib, sys
import torch, torch.nn as nn
from safetensors.torch import load_file
from transformers import AutoConfig, AutoModel, AutoTokenizer

WHEN = {"PROMISE": "the number is HIGH ENOUGH", "ACCEPTED": "the number is HIGH ENOUGH", "REFUSE": "the number is TOO LOW", "ACCEPT": "promises are a MAJORITY",
        "CHOSEN": "a value is CHOSEN", "PREPARE": "no value is chosen yet", "WAIT": "TOO FEW, or an OLD number, or ACCEPT was sent, or the value is known"}


class Laya(nn.Module):
    def __init__(self, d: pathlib.Path):
        super().__init__()
        self.cfg = json.loads((d / "rl_agent_config.json").read_text())
        self.tok = AutoTokenizer.from_pretrained(d / "tokenizer")
        self.encoder = AutoModel.from_config(AutoConfig.from_pretrained(d / "encoder"), attn_implementation="sdpa")
        w = self.encoder.config.hidden_size
        layer = nn.TransformerEncoderLayer(w, max(1, w // 64), 4 * w, 0.1, batch_first=True, norm_first=True)
        self.head = nn.TransformerEncoder(layer, self.cfg["head_layers"], enable_nested_tensor=False)
        self.type_emb = nn.Embedding(3, w)
        self.scorer = nn.Sequential(nn.LayerNorm(w), nn.Linear(w, w), nn.GELU(), nn.Linear(w, 1))
        state = {k: v for k, v in load_file(d / "model.safetensors").items() if not k.startswith("act_head") and k != "temperature"}
        self.load_state_dict(state, strict=True)
        self.float().eval()

    @torch.no_grad()
    def forward(self, state, question, options):
        """A score for each option, and its vector."""
        t, ids = self.tok, lambda s: self.tok(s, add_special_tokens=False)["input_ids"]
        seq, at = [t.cls_token_id] + ids(f"choice question: {question}") + [t.sep_token_id], []
        for o in options:
            at.append(len(seq))
            seq += [t.mask_token_id] + ids(" " + o)[:48]
        seq += [t.sep_token_id] + ids(state) + [t.sep_token_id]
        if len(seq) > self.cfg["max_len"]:
            raise SystemExit("longer than the model reads")
        x = torch.tensor([seq])
        h = self.encoder(input_ids=x, attention_mask=torch.ones_like(x)).last_hidden_state + self.type_emb(torch.tensor([0]))[:, None]
        for l in self.head.layers:
            h = l(h)
        return self.scorer(h[0, at])[:, 0], h[0, at]

    def choose(self, form, line, options, rules):
        question = rules if form == "rules" else "What does the agent answer?"
        said = [f"{o}: {WHEN[o.split()[0]]}" if form == "when" else o for o in options]
        s, v = self(line, question, said)
        return int(s.argmax()), v


def turns(M, path, last):
    qs = [json.loads(l) for l in open(path)]
    kinds = list(dict.fromkeys(q["kind"] for q in qs))
    print(f"{len(qs)} turns, the first option is right in {sum(q['options'][0] == q['due'] for q in qs)}")
    for form in ["bare", "rules", "when"]:
        got, vs = [], []
        for q in qs:
            o = q["options"]
            a, v = M.choose(form, q["asked"], o, q["rules"])
            b, _ = M.choose(form, q["asked"], o[::-1], q["rules"])
            got.append((o[a] == q["due"], o[::-1][b] == q["due"]))
            vs.append(v.flatten())
        print(f"{form}: {sum(a for a, _ in got)} right, {sum(b for _, b in got)} with the options the other way round, {sum(a and b for a, b in got)} both ways", flush=True)
        for k in kinds:
            mine = [g for g, q in zip(got, qs) if q["kind"] == k]
            print(f"    {k}: {sum(a for a, _ in mine)} and {sum(b for _, b in mine)} of {len(mine)}")
        if last:
            x, y = torch.stack(vs), torch.tensor([float(q["options"][0] == q["due"]) for q in qs])
            test = torch.arange(len(qs)) % 3 == 0
            mean, sd = x[~test].mean(0), x[~test].std(0) + 1e-6
            x = (x - mean) / sd
            lin = nn.Linear(x.shape[1], 1)
            nn.init.zeros_(lin.weight)
            opt = torch.optim.AdamW(lin.parameters(), 1e-3, weight_decay=0.1)
            for _ in range(last):
                opt.zero_grad()
                nn.functional.binary_cross_entropy_with_logits(lin(x[~test])[:, 0], y[~test]).backward()
                opt.step()
            ok = (lin(x)[:, 0] > 0) == (y > 0)
            print(f"  a last layer of {x.shape[1] + 1} numbers, trained on {int((~test).sum())} of the turns: {int(ok[~test].sum())} of those right, and {int(ok[test].sum())} of {int(test.sum())} others")


def changed(M, path):
    """The same question under the usual rule and under a changed one. Right both times takes more than one answer for all."""
    qs = [json.loads(l) for l in open(path)]
    for form in ["rules", "when"]:
        for turned in [False, True]:
            rows = {}
            for q in qs:
                got = []
                for rule in ["usual", "changed"]:
                    o, when = q["options"], q[rule]["when"]
                    if turned:
                        o, when = o[::-1], when[::-1]
                    said = [f"{x}: {w}" for x, w in zip(o, when)] if form == "when" else o
                    s, _ = M(q["asked"], q[rule]["rules"] if form == "rules" else "What does the agent answer?", said)
                    got.append(o[int(s.argmax())] == q[rule]["due"])
                rows.setdefault(q["kind"], []).append(got)
            print(f"{form}{', options the other way round' if turned else ''}:", flush=True)
            for k, v in rows.items():
                print(f"    {k}: {sum(a for a, _ in v)}, {sum(b for _, b in v)}, {sum(a and b for a, b in v)} of {len(v)}", flush=True)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("dir", type=pathlib.Path)
    a.add_argument("--form", default="when", choices=["bare", "rules", "when"])
    a.add_argument("--turns")
    a.add_argument("--changed")
    a.add_argument("--last", type=int, default=0)
    a = a.parse_args()
    M = Laya(a.dir)
    print(f"{sum(p.numel() for p in M.parameters()) / 1e6:.0f} million numbers, reads {M.cfg['max_len']} tokens", file=sys.stderr)
    if a.changed:
        return changed(M, a.changed)
    if a.turns:
        return turns(M, a.turns, a.last)
    rules = {}
    for l in sys.stdin:
        q = json.loads(l)
        if "system" in q:
            rules[q["agent"]] = q["system"].split("<|im_end|>")[0]
            print("{}", flush=True)
        elif "options" in q:
            i, _ = M.choose(a.form, q["line"], q["options"], rules[q["agent"]])
            print(json.dumps({"text": q["options"][i]}), flush=True)
        else:
            # It cannot write. The question at the end is a choice as well: the value that stands in the note, or that nobody knows.
            value = q["line"].split(": ")[-1].rstrip(".")
            o = list(dict.fromkeys([value, "UNKNOWN"]))
            s, _ = M(q["line"], "Which value was chosen?", o)
            print(json.dumps({"text": o[int(s.argmax())]}), flush=True)


if __name__ == "__main__":
    main()
