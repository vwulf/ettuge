"""Record what Hugging Face's DeepSeek-V3 code computes for
yujiepan/deepseek-v3.1-tiny-random (random weights; MLA attention, YaRN RoPE,
one dense and one MoE layer), for Lean to match. Run by hand after
scripts/fetch-tinydeepseek.sh:

    python3 -I scripts/make-mla-fixtures.py   # test/tinydeepseek.safetensors

For one prompt: its ids; the logits in float64 at a fixed set of vocabulary
entries (the first 256 and every position's top 20) and each position's
log-sum-exp; the MoE layer's router logits, chosen experts (sorted) and their
weights; and a greedy continuation.

Hugging Face computes RMSNorm, YaRN's frequencies and the router in float32
even when the model is float64; the three are patched to stay in the model's
dtype (the same formulas), so the float64 run is float64 throughout. Attention
is SDPA (eager casts the softmax to float32); experts run eagerly.

Made with transformers 5.27.1, torch 2.16.0, tokenizers 0.23.3.
"""
import math

import numpy as np
import torch
import torch.nn.functional as F
import transformers.models.deepseek_v3.modeling_deepseek_v3 as m
from safetensors.numpy import save_file
from tokenizers import Tokenizer
from transformers import AutoModelForCausalLM

DIR = ".lake/tinydeepseek"
PROMPT = "The Lean theorem prover is a programming language and"
NEW_TOKENS = 12


def rms_forward(self, h):
    var = h.pow(2).mean(-1, keepdim=True)
    return self.weight * (h * torch.rsqrt(var + self.variance_epsilon))


def mscale(scale, ms=1.0):
    return 1.0 if scale <= 1 else 0.1 * ms * math.log(scale) + 1.0


def yarn(c):
    """`_compute_yarn_parameters` in float64."""
    rp = c.rope_parameters
    base, dim, factor = rp["rope_theta"], c.qk_rope_head_dim, rp["factor"]
    ms, msa = rp.get("mscale"), rp.get("mscale_all_dim")
    att = mscale(factor, ms) / mscale(factor, msa) if ms and msa else mscale(factor)
    orig = rp["original_max_position_embeddings"]
    corr = lambda rot: (dim * math.log(orig / (rot * 2 * math.pi))) / (2 * math.log(base))
    low = max(math.floor(corr(rp.get("beta_fast") or 32)), 0)
    high = min(math.ceil(corr(rp.get("beta_slow") or 1)), dim - 1)
    if low == high:
        high += 0.001
    ramp = torch.clamp((torch.arange(dim // 2, dtype=torch.float64) - low) / (high - low), 0, 1)
    pos = base ** (torch.arange(0, dim, 2, dtype=torch.float64) / dim)
    ef = 1 - ramp
    return (1.0 / (factor * pos)) * (1 - ef) + (1.0 / pos) * ef, att


def rope_forward(self, x, position_ids):
    inv, att = yarn(self.config)
    freqs = position_ids[..., None].to(torch.float64) * inv
    emb = torch.cat((freqs, freqs), dim=-1)
    return (emb.cos() * att).to(x.dtype), (emb.sin() * att).to(x.dtype)


def router_forward(self, h):
    h = h.view(-1, self.hidden_dim)
    logits = F.linear(h, self.weight.to(h.dtype))
    scores = logits.sigmoid()
    choice = scores + self.e_score_correction_bias.to(h.dtype)
    g = choice.view(-1, self.num_group, self.num_experts // self.num_group).topk(2, dim=-1)[0].sum(-1)
    gi = torch.topk(g, k=self.topk_group, dim=-1, sorted=False)[1]
    gm = torch.zeros_like(g).scatter_(1, gi, 1)
    sm = gm.unsqueeze(-1).expand(-1, self.num_group, self.num_experts // self.num_group).reshape(-1, self.num_experts)
    choice = choice.masked_fill(~sm.bool(), float("-inf"))
    idx = torch.topk(choice, k=self.top_k, dim=-1, sorted=False)[1]
    w = scores.gather(1, idx)
    if self.norm_topk_prob:
        w = w / (w.sum(dim=-1, keepdim=True) + 1e-20)
    w = w * self.routed_scaling_factor
    ROUTED.append((logits, idx, w))
    return logits, w, idx


ROUTED = []
m.DeepseekV3RMSNorm.forward = rms_forward
m.DeepseekV3RotaryEmbedding.forward = rope_forward
m.DeepseekV3TopkRouter.forward = router_forward


def main():
    tok = Tokenizer.from_file(f"{DIR}/tokenizer.json")
    model = AutoModelForCausalLM.from_pretrained(DIR, dtype=torch.float64, attn_implementation="sdpa",
                                                 experts_implementation="eager").eval()
    ids = torch.tensor([tok.encode(PROMPT, add_special_tokens=False).ids])
    with torch.no_grad():
        ROUTED.clear()
        l64 = model(ids).logits[0]
        rl, idx, w = ROUTED[0]
        g = ids
        for _ in range(NEW_TOKENS):
            nxt = model(g).logits[0, -1].argmax()
            g = torch.cat([g, nxt.view(1, 1)], dim=1)
    order = torch.argsort(idx, dim=-1)
    cols = sorted(set(range(256)) | set(torch.topk(l64, 20, dim=-1).indices.flatten().tolist()))
    res = {
        "ids": ids[0].numpy().astype(np.float64),
        "cols": np.array(cols, dtype=np.float64),
        "logits": l64[:, cols].numpy(),
        "lse": torch.logsumexp(l64, -1).numpy(),
        "router_logits": rl.numpy(),
        "top_experts": idx.gather(1, order).numpy().astype(np.float64),
        "top_weights": w.gather(1, order).numpy(),
        "greedy": g[0].numpy().astype(np.float64),
    }
    print("ids", ids[0].tolist(), "| scaling", model.model.layers[0].self_attn.scaling,
          "| greedy", g[0].tolist()[ids.shape[1]:])
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/tinydeepseek.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "d3186cba82fd4af2da91374fb717ce3de443a6d9"})


if __name__ == "__main__":
    main()
