#!/usr/bin/env python3
"""The recall test of `lmproof-kv-recall`, for models too large for 64-bit floats.

    lake exe lmproof-kv-recall SEED text=text-SEED.json
    python3 scripts/recall.py MODEL_DIR text-1.json [text-2.json ...] [pickers=NAME,...]
    lake exe lmproof-kv-recall --sum FILE ...      # adds up what either of them printed

Needs torch and safetensors. MODEL_DIR has the config.json and model.safetensors of a
Llama-shaped model with the tokenizer of the one that wrote the text (all SmolLM2 have
the same). This is a second implementation, in 32-bit floats, of the decoder and of the
pickers named below: chunks of 32 tokens, blocks of 16 rows. On SmolLM2-135M it is
compared with the Lean one in the README.

The text is read once with the full cache. Then all questions and pickers go through
the model side by side, one token at a time, each with its own picks and its own rows.

A picker's name may end in `+apart`: then a block is stored in one part per key head,
and only the parts are loaded that the query heads of that key head picked. Without it,
a block that one head picks is loaded whole and every head sees it. The count of blocks
read counts parts as fractions of a block. The Lean package does not have this.
"""
import json
import math
import sys
import time

import torch
from safetensors.torch import load_file

CHUNK, BLOCK = 32, 16
DEFAULT = ["all", "ends", "ends+box2+mid2", "ends+mid8", "ends+mid16", "ends+row1", "ends+row2",
           "ends+row1+bits4", "ends+row2+bits4"]


def rounded(k):
    """Every row of every head at 4 bits a number (LMProofKv/Rounded.lean)."""
    d = k.abs().amax(-1, keepdim=True) / 8
    u = (k.abs() / d).nan_to_num(0).floor().clamp(max=7) + 0.5
    return torch.where(k < 0, -u, u) * d


class Model:
    def __init__(self, path):
        c = json.load(open(f"{path}/config.json"))
        self.layers, self.heads = c["num_hidden_layers"], c["num_attention_heads"]
        self.kv = c.get("num_key_value_heads") or self.heads
        self.hd, self.eps = c["hidden_size"] // self.heads, c["rms_norm_eps"]
        assert not c.get("rope_scaling") and c["hidden_act"] == "silu"
        w = load_file(f"{path}/model.safetensors")
        self.w = {}
        for name in list(w):
            self.w[name.removeprefix("model.")] = w.pop(name).float()
        self.head = self.w.get("lm_head.weight", self.w["embed_tokens.weight"])
        self.freq = c.get("rope_theta", 10000.0) ** (-torch.arange(0, self.hd, 2, dtype=torch.float64) / self.hd)

    def norm(self, x, name):
        return x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + self.eps) * self.w[name + ".weight"]

    def rope(self, x, pos):
        """x: ..., positions, head size."""
        a = (pos.double()[:, None] * self.freq).repeat(1, 2)
        p, q = x.chunk(2, -1)
        return x * a.cos().float() + torch.cat([-q, p], -1) * a.sin().float()

    def project(self, i, x, pos):
        """x: batch, positions, width. Queries, keys and values: batch, heads, positions, head size."""
        h = self.norm(x, f"layers.{i}.input_layernorm")
        out = []
        for name, n in (("q", self.heads), ("k", self.kv), ("v", self.kv)):
            y = h @ self.w[f"layers.{i}.self_attn.{name}_proj.weight"].T
            y = y.view(*x.shape[:2], n, self.hd).transpose(1, 2)
            out.append(y if name == "v" else self.rope(y, pos))
        return out

    def finish(self, i, x, a):
        """The rest of layer i, from what attention returned (batch, heads, positions, head size)."""
        x = x + a.transpose(1, 2).flatten(2) @ self.w[f"layers.{i}.self_attn.o_proj.weight"].T
        h, m = self.norm(x, f"layers.{i}.post_attention_layernorm"), f"layers.{i}.mlp."
        g = torch.nn.functional.silu(h @ self.w[m + "gate_proj.weight"].T) * (h @ self.w[m + "up_proj.weight"].T)
        return x + g @ self.w[m + "down_proj.weight"].T

    def logits(self, x):
        return self.norm(x, "norm") @ self.head.T

    def read(self, ids, step=512):
        """The full cache of a text: for each layer, keys and values (heads, positions, head size)."""
        cache = [[torch.empty(self.kv, len(ids), self.hd) for _ in range(2)] for _ in range(self.layers)]
        for s in range(0, len(ids), step):
            e = min(s + step, len(ids))
            pos = torch.arange(s, e)
            mask = torch.arange(e)[None, :] <= pos[:, None]
            x = self.w["embed_tokens.weight"][ids[s:e]][None]
            for i, (K, V) in enumerate(cache):
                q, k, v = self.project(i, x, pos)
                K[:, s:e], V[:, s:e] = k[0], v[0]
                r = self.heads // self.kv
                a = torch.nn.functional.scaled_dot_product_attention(
                    q, K[None, :, :e].repeat_interleave(r, 1), V[None, :, :e].repeat_interleave(r, 1), attn_mask=mask)
                x = self.finish(i, x, a)
        return cache


class Picks:
    """Which stored blocks each sequence loads at one layer, for each key head, by the picker's name."""

    def __init__(self, names, kv):
        self.kv = kv
        self.parts = [set(n.split("+")) for n in names]

    def flags(self, q, exact, coarse, lo, hi, stored):
        """q: sequences, heads, 1, head size. exact, coarse: each head's score of each row, sequences by heads
        by rows. lo, hi: boxes, sequences by heads by blocks by head size."""
        S, H = q.shape[:2]
        out = torch.zeros(S, self.kv, stored, dtype=torch.bool)
        if stored == 0:
            return out
        best = {}

        def top(kind, n, score):
            if kind not in best:
                best[kind] = score().argsort(dim=-1, descending=True, stable=True)
            return best[kind][..., :n]


        for s, parts in enumerate(self.parts):
            if "all" in parts:
                out[s] = True
                continue
            out[s, :, 0] = True
            out[s, :, -2:] = True
            for p in parts:
                if p[:3] in ("box", "mid", "row"):
                    n = int(p[3:])
                    if p[:3] == "row":
                        name, rows = ("coarse", coarse) if "bits4" in parts else ("exact", exact)
                        b = top(name, n, lambda: rows[..., :stored * BLOCK].unflatten(-1, (stored, BLOCK)).amax(-1))
                    elif p[:3] == "mid":
                        b = top("mid", n, lambda: ((lo + hi) @ q.transpose(-1, -2))[..., 0])
                    else:
                        b = top("box", n, lambda: (hi @ q.clamp(min=0).transpose(-1, -2)
                                                   + lo @ q.clamp(max=0).transpose(-1, -2))[..., 0])
                    if "apart" in parts:
                        out[s].scatter_(1, b[s].reshape(self.kv, -1), True)
                    else:
                        out[s, :, b[s].flatten()] = True
        return out


def boxes(k):
    k = k.unflatten(-2, (k.shape[-2] // BLOCK, BLOCK))
    return k.amin(-2), k.amax(-2)


@torch.no_grad()
def main():
    opts = dict(a.split("=", 1) for a in sys.argv[2:] if "=" in a)
    names = opts["pickers"].split(",") if "pickers" in opts else DEFAULT
    m = Model(sys.argv[1])
    r = m.heads // m.kv
    for file in [a for a in sys.argv[2:] if "=" not in a]:
        t0 = time.time()
        data = json.load(open(file))
        ids, asks = data["text"], data["asks"]
        cache = m.read(ids)
        whole = len(ids) // CHUNK * CHUNK
        read_s, t0 = time.time() - t0, time.time()
        # The rows of whole chunks are shared; the open chunk's go with each sequence.
        shared = [(K[:, :whole], rounded(K[:, :whole]), V[:, :whole], *boxes(K[:, :whole])) for K, V in cache]
        seqs = [(n, a) for n in names for a in asks]
        S = len(seqs)
        tokens = [a["question"] + a["answer"] for _, a in seqs]
        steps = [len(t) - 1 for t in tokens]

        own = [[X[:, whole:].expand(S, -1, -1, -1) for X in kv] for kv in cache]
        picks = Picks([n for n, _ in seqs], m.kv)
        right, logp = [True] * S, [0.0] * S
        reads, offered, had = torch.zeros(S), torch.zeros(S), torch.zeros(S)
        for j in range(max(steps)):
            pos = len(ids) + j
            live = torch.tensor([j < n for n in steps])
            stored = pos // CHUNK * CHUNK // BLOCK
            x = m.w["embed_tokens.weight"][torch.tensor([t[min(j, len(t) - 1)] for t in tokens])][:, None]
            for i in range(m.layers):
                q, k, v = m.project(i, x, torch.tensor([pos]))
                own[i] = [torch.cat([own[i][0], k], 2), torch.cat([own[i][1], v], 2)]
                (sK, sR, sV, sLo, sHi), (oK, oV) = shared[i], own[i]
                per = lambda X: X.repeat_interleave(r, -3)  # one per query head

                def scores(s, o):
                    a = torch.einsum("shd,hld->shl", q[:, :, 0], per(s))
                    return torch.cat([a, (q @ per(o).transpose(-1, -2))[:, :, 0]], -1)

                exact = scores(sK, oK)
                filed = stored * BLOCK - whole
                lo, hi = boxes(oK[:, :, :filed])
                lo, hi = (torch.cat([per(a).expand(S, -1, -1, -1), per(b)], 2) for a, b in ((sLo, lo), (sHi, hi)))
                flags = picks.flags(q, exact, scores(sR, rounded(oK)), lo, hi, stored)
                reads += flags.sum((1, 2)) / m.kv * live
                offered += stored * live
                for s, (_, a) in enumerate(seqs):
                    if j == len(a["question"]) - 1:
                        had[s] += flags[s, :, a["at"] // BLOCK].float().mean()
                seen = torch.cat([flags.repeat_interleave(BLOCK, -1),
                                  torch.ones(S, m.kv, whole + oK.shape[2] - stored * BLOCK, dtype=torch.bool)], -1)
                p = (exact / math.sqrt(m.hd)).masked_fill(~seen.repeat_interleave(r, 1), -math.inf).softmax(-1)
                a = torch.einsum("shl,hld->shd", p[..., :whole], per(sV))
                a += (p[:, :, None, whole:] @ per(oV))[:, :, 0]
                x = m.finish(i, x, a[:, :, None])
            logits = m.logits(x[:, 0]).log_softmax(-1)
            for s, (_, a) in enumerate(seqs):
                n = len(a["question"])
                if n - 1 <= j < steps[s]:
                    want = tokens[s][j + 1]
                    right[s] = right[s] and int(logits[s].argmax()) == want
                    logp[s] += float(logits[s, want])
        print(f"{file}: {len(ids)} tokens read in {read_s:.0f} s, {S} questions in {time.time() - t0:.0f} s")
        for s, (n, a) in enumerate(seqs):
            print(f"RECALL {n} {a['wording']} {int(right[s])} {round(float(reads[s]))} {int(offered[s])} "
                  f"{float(had[s]) / m.layers:.6f} {a['at'] / len(ids):.6f} {logp[s]:.6f}", flush=True)


main()
