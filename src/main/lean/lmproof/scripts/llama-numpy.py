"""Hugging Face's LlamaForCausalLM forward pass (modeling_llama.py), transcribed in
numpy, against the logits Lean computes for the same checkpoint:

    lake exe lmproof-train --resume out/checkpoint.safetensors --logits out/logits.safetensors
    python3 scripts/llama-numpy.py out/checkpoint.safetensors out/logits.safetensors

Sizes are those of lmproof-train's default model. Run by hand (pip install numpy
safetensors); CI runs Lean only.
"""
import numpy as np, sys
from safetensors.numpy import load_file
W = load_file(sys.argv[1]); D = load_file(sys.argv[2])
ids = D["ids"].astype(int); n = len(ids)
H, KV, hd, L, eps, theta = 4, 2, 16, 2, 1e-5, 10000.0
def rms(x, w): return w * (x / np.sqrt((x * x).mean(-1, keepdims=True) + eps))
inv_freq = 1.0 / theta ** (np.arange(0, hd, 2) / hd)
ang = np.outer(np.arange(n), inv_freq); emb = np.concatenate([ang, ang], -1)
cos, sin = np.cos(emb), np.sin(emb)
def rot_half(x): return np.concatenate([-x[..., hd // 2:], x[..., :hd // 2]], -1)
def rope(x): return x * cos + rot_half(x) * sin
x = W["model.embed_tokens.weight"][ids]
for i in range(L):
    p = f"model.layers.{i}."
    h = rms(x, W[p + "input_layernorm.weight"])
    q = (h @ W[p + "self_attn.q_proj.weight"].T).reshape(n, H, hd).transpose(1, 0, 2)
    k = (h @ W[p + "self_attn.k_proj.weight"].T).reshape(n, KV, hd).transpose(1, 0, 2)
    v = (h @ W[p + "self_attn.v_proj.weight"].T).reshape(n, KV, hd).transpose(1, 0, 2)
    q, k = rope(q), rope(k)
    k = np.repeat(k, H // KV, 0); v = np.repeat(v, H // KV, 0)
    s = q @ k.transpose(0, 2, 1) / np.sqrt(hd) + np.triu(np.full((n, n), -np.inf), 1)
    a = np.exp(s - s.max(-1, keepdims=True)); a /= a.sum(-1, keepdims=True)
    o = (a @ v).transpose(1, 0, 2).reshape(n, H * hd)
    x = x + o @ W[p + "self_attn.o_proj.weight"].T
    h = rms(x, W[p + "post_attention_layernorm.weight"])
    g = h @ W[p + "mlp.gate_proj.weight"].T
    x = x + ((g / (1 + np.exp(-g))) * (h @ W[p + "mlp.up_proj.weight"].T)) @ W[p + "mlp.down_proj.weight"].T
logits = rms(x, W["model.norm.weight"]) @ W["lm_head.weight"].T
d = np.abs(logits - D["logits"]).max()
print(f"{n} tokens: max |lean - numpy| = {d:.3e}, max |logit| = {np.abs(logits).max():.2f}, argmax agree: {(logits.argmax(-1) == D['logits'].argmax(-1)).all()}")
