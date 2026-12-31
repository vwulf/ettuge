"""Record what PyTorch computes for OLMoE in float64: test/olmoe.safetensors.

    python scripts/make-olmoe-fixtures.py     (torch, transformers, safetensors, tokenizers)

Needs .lake/olmoe (scripts/fetch-olmoe.sh). One layer is in memory at a time, so 15 GB is
enough. Hugging Face's code casts to float32 in three places, which are replaced here: the
norm, the router's softmax and the rotary tables.
"""
import json, sys, urllib.request
import torch
from pathlib import Path
from safetensors import safe_open
from safetensors.torch import save_file
from tokenizers import Tokenizer
from transformers.models.olmoe import modeling_olmoe as M
from transformers.models.olmoe.configuration_olmoe import OlmoeConfig

here = Path(__file__).resolve().parent.parent
d = here / ".lake" / "olmoe"
REV = "6d84c48581ece794365f2b8e9cfb043c68ade9c5"
tok = Tokenizer.from_str(urllib.request.urlopen(
    f"https://huggingface.co/allenai/OLMoE-1B-7B-0924/resolve/{REV}/tokenizer.json").read().decode())
text = (here.parent / "ele" / "Ele" / "Meter.lean").read_text()
ids = tok.encode("A mixture of experts is a model that asks a few of its parts at a time. " + text).ids[:384]
N = 64  # positions compared with PyTorch; the rest is for timing

torch.set_grad_enabled(False)
raw = json.loads((d / "config.json").read_text())
cfg = OlmoeConfig(**{k: v for k, v in raw.items() if k not in ("architectures", "torch_dtype", "transformers_version")})
cfg._attn_implementation = "sdpa"

def norm(self, x):
    return self.weight * (x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + self.variance_epsilon))
M.OlmoeRMSNorm.forward = norm

seen = []
def route(self, h):
    logits = torch.nn.functional.linear(h.reshape(-1, h.shape[-1]), self.weight)
    v, i = torch.topk(torch.softmax(logits, -1), self.top_k, -1)
    assert not self.norm_topk_prob
    seen.append((i, v))
    return logits, v, i
M.OlmoeTopKRouter.forward = route

files = {}
for f in sorted(d.glob("*.safetensors")):
    h = safe_open(f, "pt")
    for k in h.keys(): files[k] = h
get = lambda k: files[k].get_tensor(k).double()

hd = cfg.hidden_size // cfg.num_attention_heads
theta = raw["rope_theta"]
inv = 1.0 / theta ** (torch.arange(0, hd, 2, dtype=torch.float64) / hd)
a = torch.outer(torch.arange(N, dtype=torch.float64), inv)
a = torch.cat([a, a], -1)[None]
pe = (a.cos(), a.sin())

x = get("model.embed_tokens.weight")[torch.tensor(ids[:N])][None]
for l in range(cfg.num_hidden_layers):
    p = f"model.layers.{l}."
    sd = {k: get(p + k) for k in ("input_layernorm.weight", "post_attention_layernorm.weight", "mlp.gate.weight")}
    for k in ("q_proj", "k_proj", "v_proj", "o_proj", "q_norm", "k_norm"):
        sd[f"self_attn.{k}.weight"] = get(f"{p}self_attn.{k}.weight")
    e = lambda j, k: get(f"{p}mlp.experts.{j}.{k}_proj.weight")
    sd["mlp.experts.gate_up_proj"] = torch.stack([torch.cat([e(j, "gate"), e(j, "up")]) for j in range(cfg.num_experts)])
    sd["mlp.experts.down_proj"] = torch.stack([e(j, "down") for j in range(cfg.num_experts)])
    with torch.device("meta"): m = M.OlmoeDecoderLayer(cfg, l)
    m.load_state_dict(sd, strict=True, assign=True)
    x = m(x, position_embeddings=pe, attention_mask=None)
    del m, sd
    print("layer", l, file=sys.stderr)
w = get("model.norm.weight")
y = w * (x[0] * torch.rsqrt(x[0].pow(2).mean(-1, keepdim=True) + cfg.rms_norm_eps))
logits = y @ get("lm_head.weight").T
cols = torch.arange(0, cfg.vocab_size, 1301)
f = lambda t: t.double().contiguous()
save_file({
    "ids": f(torch.tensor(ids)), "cols": f(cols), "logits": f(logits[:, cols]), "lse": f(torch.logsumexp(logits, -1)),
    "argmax": f(logits.argmax(-1)), "experts": f(torch.stack([i for i, _ in seen])),
    "weights": f(torch.stack([v for _, v in seen]))}, here / "test" / "olmoe.safetensors")
