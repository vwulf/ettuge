"""Record what Hugging Face's Mixtral code computes for TinyMixtral-4x248M-MoE
(Isotonic/TinyMixtral-4x248M-MoE, Apache 2.0), for Lean to match. Run by hand
after scripts/fetch-tinymixtral.sh:

    python3 -I scripts/make-moe-fixtures.py   # test/tinymixtral.safetensors

For one prompt: its ids; the logits in float64 at a fixed set of vocabulary
entries (the first 256 and every position's top 20) and each position's
log-sum-exp; every layer's router logits and top-2 experts and weights; the
load-balancing loss in float64 (`aux64`, the formula of
`load_balancing_loss_func` without its float32 casts) and as Hugging Face
returns it (`aux_hf`, which counts and sums in float32); and greedy
continuations.

The experts run eagerly (the order the class above writes out; the grouped
matmul path refuses float64). Hugging Face's Mixtral computes RMSNorm, RoPE's cos/sin and the router's softmax
in float32 even when the model is float64; the three are patched to stay in the
model's dtype, so the float64 run is float64 throughout.

Made with transformers 5.27.1, torch 2.16.0, tokenizers 0.23.3.
"""
import numpy as np
import torch
import torch.nn.functional as F
import transformers.models.mixtral.modeling_mixtral as m
from safetensors.numpy import save_file
from tokenizers import Tokenizer
from transformers import AutoModelForCausalLM

DIR = ".lake/tinymixtral"
PROMPT = "The Lean theorem prover is a programming language and"
NEW_TOKENS = 12


def rms_forward(self, h):
    var = h.pow(2).mean(-1, keepdim=True)
    return self.weight * (h * torch.rsqrt(var + self.variance_epsilon))


def rope_forward(self, x, position_ids):
    hd = self.inv_freq.shape[0] * 2
    theta = self.config.rope_parameters["rope_theta"]
    inv = 1.0 / torch.pow(torch.tensor(theta, dtype=torch.float64),
                          torch.arange(0, hd, 2, dtype=torch.float64) / hd)
    freqs = position_ids[..., None].to(torch.float64) * inv
    emb = torch.cat((freqs, freqs), dim=-1)
    return emb.cos().to(x.dtype), emb.sin().to(x.dtype)


def router_forward(self, h):
    h = h.reshape(-1, self.hidden_dim)
    logits = F.linear(h, self.weight)
    probs = F.softmax(logits, dim=-1)
    top, idx = torch.topk(probs, self.top_k, dim=-1)
    top = top / top.sum(dim=-1, keepdim=True)
    return logits, top, idx


m.MixtralRMSNorm.forward = rms_forward
m.MixtralRotaryEmbedding.forward = rope_forward
m.MixtralTopKRouter.forward = router_forward


def aux64(router_logits, E, k):
    counts = torch.zeros(E, dtype=torch.float64)
    probs = torch.zeros(E, dtype=torch.float64)
    rows = 0
    for l in router_logits:
        p = F.softmax(l, dim=-1)
        _, sel = torch.topk(p, k, dim=-1)
        counts += F.one_hot(sel.reshape(-1), E).sum(0).double()
        probs += p.sum(0)
        rows += p.shape[0]
    return float(E * torch.sum((counts / rows) * (probs / rows)))


def main():
    tok = Tokenizer.from_file(f"{DIR}/tokenizer.json")
    model = AutoModelForCausalLM.from_pretrained(DIR, dtype=torch.float64, attn_implementation="sdpa",
                                                 experts_implementation="eager").eval()
    c = model.config
    ids = torch.tensor([tok.encode(PROMPT).ids])
    with torch.no_grad():
        out = model(ids, output_router_logits=True)
        l64 = out.logits[0]
        g = ids
        for _ in range(NEW_TOKENS):
            nxt = model(g).logits[0, -1].argmax()
            g = torch.cat([g, nxt.view(1, 1)], dim=1)
    rl = torch.stack(out.router_logits)  # [layers, tokens, experts]
    top_w, top_i = [], []
    for l in out.router_logits:
        p = F.softmax(l, dim=-1)
        v, i = torch.topk(p, c.num_experts_per_tok, dim=-1)
        top_w.append(v / v.sum(-1, keepdim=True))
        top_i.append(i)
    cols = sorted(set(range(256)) | set(torch.topk(l64, 20, dim=-1).indices.flatten().tolist()))
    a64 = aux64(out.router_logits, c.num_local_experts, c.num_experts_per_tok)
    res = {
        "ids": ids[0].numpy().astype(np.float64),
        "cols": np.array(cols, dtype=np.float64),
        "logits": l64[:, cols].numpy(),
        "lse": torch.logsumexp(l64, -1).numpy(),
        "router_logits": rl.numpy(),
        "top_experts": torch.stack(top_i).numpy().astype(np.float64),
        "top_weights": torch.stack(top_w).numpy(),
        "aux64": np.array([a64]),
        "aux_hf": np.array([float(out.aux_loss)]),
        "greedy": g[0].numpy().astype(np.float64),
    }
    print("ids", ids[0].tolist(), "| aux64", a64, "| aux_hf", float(out.aux_loss),
          "| greedy", repr(tok.decode(g[0].tolist())))
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/tinymixtral.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "1e3516176a6279ce93923060fcad848dc043af79"})


if __name__ == "__main__":
    main()
