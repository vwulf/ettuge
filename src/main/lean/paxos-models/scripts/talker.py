#!/usr/bin/env python3
"""Qwen3.5 as twelve agents, for models that the Lean side cannot run yet (its two kinds of attention are not in lmproof-mlx).

  talker.py MODEL [--adapter DIR ...] [--first FILE] [--think N]

Reads a line of JSON and writes one: {"agent": 3, "system": "..."} begins agent 3's conversation anew, and
{"agent": 3, "line": "...", "keep": true} is answered with {"text": "..."}; without "keep" it is as if never asked. Adapters are
PEFT's, added one after the other as if each had been merged. --first is text that comes before every prompt; it is read once and shared.
With --think the model first writes up to N tokens of thought, which are not kept.
"""
import argparse, json, pathlib, re, sys
import mlx.core as mx, mlx.nn as nn
from mlx_lm import load
from mlx_lm.models.cache import KVCache, make_prompt_cache

LONGEST = 24
THOUGHT = "<think>\n\n</think>\n\n"


class Added(nn.Module):
    """A layer and the sum of its adapters."""
    def __init__(self, base, pairs):
        super().__init__()
        self.base = base
        self.a = mx.concatenate([a for a, _ in pairs], axis=0).T
        self.b = mx.concatenate([b for _, b in pairs], axis=1).T

    def __call__(self, x):
        return self.base(x) + ((x @ self.a) @ self.b).astype(x.dtype)


def adapt(model, dirs):
    found = {}
    for d in dirs:
        c = json.loads((pathlib.Path(d) / "adapter_config.json").read_text())
        scale = c["lora_alpha"] / c["r"]
        w = mx.load(str(pathlib.Path(d) / "adapter_model.safetensors"))
        for k in [k for k in w if ".lora_A." in k]:
            layer = re.search(r"layers\.\d+\..*(?=\.lora_A)", k).group()
            found.setdefault(layer, []).append((w[k].astype(mx.bfloat16), (scale * w[k.replace("lora_A", "lora_B")]).astype(mx.bfloat16)))
    mods = dict(model.named_modules())
    used = set()
    for path, m in mods.items():
        layer = re.search(r"layers\.\d+\..*$", path)
        if layer and layer.group() in found and "vis" not in path:
            parent, name = path.rsplit(".", 1)
            setattr(mods[parent], name, Added(m, found[layer.group()]))
            used.add(layer.group())
    if used != set(found):
        raise SystemExit(f"no layer for {sorted(set(found) - used)[:5]}")
    print(f"{len(used)} layers, {len(dirs)} adapters", file=sys.stderr)


class Talker:
    def __init__(self, model, tok, first, think=0):
        self.model, self.tok, self.think, self.thought = model, tok, think, ""
        self.end = tok.encode("<|im_end|>", add_special_tokens=False)[0]
        cache = make_prompt_cache(model)
        self.head = f"<|im_start|>system\n{first}"
        self.shared = 0
        if first:
            ids = self.ids(self.head)
            self.feed(cache, ids)
            self.shared = len(ids)
        self.base = [c.keys_and_values() if isinstance(c, KVCache) and c.offset else None for c in cache]
        self.start = self.keep(cache)
        self.agents = {}

    def ids(self, text):
        return self.tok.encode(text, add_special_tokens=False)

    def feed(self, cache, ids):
        for i in range(0, len(ids), 512):
            out = self.model(mx.array([ids[i:i + 512]]), cache=cache)
            mx.eval([c.keys_and_values() if isinstance(c, KVCache) else c.cache for c in cache], out)
        return out[0, -1]

    # Of keys and values only what comes after the shared text is an agent's own.
    def keep(self, cache):
        out = []
        for c in cache:
            if isinstance(c, KVCache):
                out.append([mx.contiguous(x[..., self.shared:, :]) for x in c.keys_and_values()] if c.offset else None)
            else:
                out.append(list(c.cache))
        mx.eval(out)
        return out

    def back(self, kept):
        cache = make_prompt_cache(self.model)
        for c, k, b in zip(cache, kept, self.base):
            if not isinstance(c, KVCache):
                c.cache = list(k)
            elif k is not None:
                # New arrays, as the cache writes into its own.
                c.keys, c.values = [mx.concatenate([x, y], axis=2) for x, y in zip(b, k)] if b else k
                c.offset = c.keys.shape[2]
        return cache

    def begin(self, agent, system):
        head = "" if self.shared else self.head
        cache = self.back(self.start)
        self.feed(cache, self.ids(f"{head}{system}<|im_end|>\n"))
        self.agents[agent] = [self.keep(cache), ""]

    def answer(self, agent, line, keep):
        kept, unread = self.agents[agent]
        cache = self.back(kept)
        self.feed(cache, self.ids(f"{unread}<|im_start|>user\n{line}<|im_end|>\n<|im_start|>assistant\n"))
        now = self.keep(cache) if keep else None
        if self.think:
            row, out = self.feed(cache, self.ids("<think>\n")), []
            stop = self.ids("</think>")[0]
            while len(out) < self.think and int(mx.argmax(row)) not in (stop, self.end):
                out.append(int(mx.argmax(row)))
                row = self.feed(cache, [out[-1]])
            self.thought = self.tok.decode(out)
            row, out = self.feed(cache, self.ids("\n</think>\n\n")), []
        else:
            row, out = self.feed(cache, self.ids(THOUGHT)), []
        while len(out) < LONGEST:
            t = int(mx.argmax(row))
            if t == self.end or t in self.tok.eos_token_ids:
                break
            out.append(t)
            if "\n" in self.tok.decode([t]):
                break
            row = self.feed(cache, [t])
        text = self.tok.decode(out)
        if keep:
            self.agents[agent] = [now, f"{text}<|im_end|>\n"]
        return text


def main():
    a = argparse.ArgumentParser()
    a.add_argument("model")
    a.add_argument("--adapter", action="append", default=[])
    a.add_argument("--first", type=pathlib.Path)
    a.add_argument("--think", type=int, default=0)
    a = a.parse_args()
    model, tok = load(a.model)
    adapt(model, a.adapter)
    T = Talker(model, tok, a.first.read_text() + "\n\n" if a.first else "", a.think)
    print(f"{T.shared} tokens before every prompt", file=sys.stderr)
    for l in sys.stdin:
        q = json.loads(l)
        if "system" in q:
            T.begin(q["agent"], q["system"])
            print("{}", flush=True)
        else:
            text = T.answer(q["agent"], q["line"], q.get("keep", False))
            print(json.dumps({"text": text, "thought": T.thought}), flush=True)
    print(f"peak {mx.get_peak_memory() / 1e6:.0f} MB", file=sys.stderr)


if __name__ == "__main__":
    main()
