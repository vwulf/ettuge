#!/usr/bin/env python3
"""A language model of Transformers' as twelve agents, for models that the Lean side cannot run yet, as Liquid AI's LFM2.5, whose layers are mostly short convolutions.

  writer.py DIR          for `paxos-models run OUT STYLE … LFM2.5-350M=run:…`, a line of JSON in and one out

As in talker.py, and every turn is a new conversation: {"agent": 3, "system": "..."} tells agent 3 its role, and {"agent": 3, "line": "..."} is answered with {"text": "..."}. With "options" the model can only write one
of them: token by token the likeliest one with which one of them goes on, as `Brain.pick`.
"""
import copy, json, sys
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

LONGEST = 48


class Writer:
    def __init__(self, path):
        self.tok = AutoTokenizer.from_pretrained(path)
        self.model = AutoModelForCausalLM.from_pretrained(path, dtype=torch.float32).eval()
        self.end = self.ids("<|im_end|>")[0]
        self.read, self.agents = {}, {}

    def ids(self, text):
        return self.tok(text, add_special_tokens=False)["input_ids"]

    @torch.no_grad()
    def feed(self, ids, past=None):
        out = self.model(input_ids=torch.tensor([ids]), past_key_values=past, use_cache=True, logits_to_keep=1)
        return out.logits[0, -1], out.past_key_values

    def begin(self, agent, system):
        # Agents that are told the same share what was read.
        if system not in self.read:
            bos = self.tok.bos_token or ""
            self.read[system] = self.feed(self.ids(f"{bos}<|im_start|>system\n{system}<|im_end|>\n"))[1]
        self.agents[agent] = self.read[system]

    def answer(self, agent, line, options=None):
        row, past = self.feed(self.ids(f"<|im_start|>user\n{line}<|im_end|>\n<|im_start|>assistant\n"), copy.deepcopy(self.agents[agent]))
        if options:
            left = [(o, self.ids(o) + [self.end]) for o in options]
            for k in range(LONGEST):
                best = max({i[k] for _, i in left}, key=lambda t: float(row[t]))
                left = [(o, i) for o, i in left if i[k] == best]
                if len(left) == 1:
                    return left[0][0]
                row, past = self.feed([best], past)
        out = []
        while len(out) < LONGEST:
            t = int(row.argmax())
            if t == self.end or t == self.tok.eos_token_id or "\n" in self.tok.decode([t]):
                break
            out.append(t)
            row, past = self.feed([t], past)
        return self.tok.decode(out)


def main():
    W = Writer(sys.argv[1])
    for l in sys.stdin:
        q = json.loads(l)
        if "system" in q:
            W.begin(q["agent"], q["system"])
            print("{}", flush=True)
        else:
            print(json.dumps({"text": W.answer(q["agent"], q["line"], q.get("options"))}), flush=True)


if __name__ == "__main__":
    main()
