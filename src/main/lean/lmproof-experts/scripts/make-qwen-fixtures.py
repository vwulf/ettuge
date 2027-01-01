"""Record what PyTorch computes for Qwen's mixtures in float64.

    python scripts/make-qwen-fixtures.py small    test/qwen-small/: a small random model, as Qwen publishes them, and its logits
    python scripts/make-qwen-fixtures.py          test/qwen36-mlx4.safetensors: Qwen3.6-35B-A3B with MLX's 4-bit weights

The second needs .lake/qwen36-mlx4 (scripts/fetch-qwen36-mlx4.sh). Each 4-bit weight is widened to scale * code + bias in float64.
One layer is in memory at a time, and only the experts that are chosen. Hugging Face's code casts to float32 in several places;
those casts are patched out. Made with torch 2.16.0, transformers 5.27.1.
"""
import json, re, shutil, sys
import torch
from pathlib import Path
from safetensors import safe_open
from safetensors.torch import save_file, load_file
from transformers.models.qwen3_5_moe import modeling_qwen3_5_moe as M
from transformers.models.qwen3_5_moe.configuration_qwen3_5_moe import Qwen3_5MoeTextConfig as Config

here = Path(__file__).resolve().parent.parent
torch.set_grad_enabled(False)
F64 = torch.float64

# No float32 anywhere.
torch.Tensor.float = lambda self, *a, **k: self.double()
to = torch.Tensor.to
def keep(self, *a, **k):
    if self.dtype == F64:
        a = tuple(F64 if x is torch.float32 else x for x in a)
        if k.get("dtype") is torch.float32: k["dtype"] = F64
    return to(self, *a, **k)
torch.Tensor.to = keep

seen = []
def route(self, h):
    logits = torch.nn.functional.linear(h.reshape(-1, h.shape[-1]), self.weight)
    v, i = torch.topk(torch.softmax(logits, -1), self.top_k, -1)
    v = v / v.sum(-1, keepdim=True)
    seen.append((i, v))
    return logits, v, i
M.Qwen3_5MoeTopKRouter.forward = route

def tables(cfg, n):
    rp = cfg.rope_parameters
    dim = int(cfg.head_dim * rp["partial_rotary_factor"])
    a = torch.outer(torch.arange(n, dtype=F64), 1.0 / rp["rope_theta"] ** (torch.arange(0, dim, 2, dtype=F64) / dim))
    a = torch.cat([a, a], -1)[None]
    return a.cos(), a.sin()

def run(cfg, ids, get, expert):
    """The logits after each token. `get` gives a tensor, or some rows of it, by its name, `expert` the three matrices of one expert."""
    def experts(self, h, idx, w):
        out = torch.zeros_like(h)
        for e in idx.unique().tolist():
            gate, up, down = expert(self.layer, e)
            r, j = torch.where(idx == e)
            x = h[r]
            out.index_add_(0, r, ((torch.nn.functional.silu(x @ gate.T) * (x @ up.T)) @ down.T) * w[r, j, None])
        return out
    M.Qwen3_5MoeExperts.forward = experts
    cfg._attn_implementation = "sdpa"
    pe = tables(cfg, len(ids))
    x = torch.cat([get("embed_tokens.weight", slice(t, t + 1)) for t in ids])[None]
    for l in range(cfg.num_hidden_layers):
        with torch.device("meta"): m = M.Qwen3_5MoeDecoderLayer(cfg, l)
        sd = {k: get(f"layers.{l}.{k}").reshape(v.shape) for k, v in m.state_dict().items() if ".experts." not in k}
        m.load_state_dict(sd, strict=False, assign=True)
        m.mlp.experts.layer = l
        x = m(x, position_embeddings=pe, attention_mask=None)
        x = x[0] if isinstance(x, tuple) else x
        assert x.dtype == F64
        print("layer", l, file=sys.stderr, flush=True)
    w = 1 + get("norm.weight")
    y = w * (x[0] * torch.rsqrt(x[0].pow(2).mean(-1, keepdim=True) + cfg.rms_norm_eps))
    return torch.cat([y @ get("lm_head.weight", slice(j, j + 8192)).T for j in range(0, cfg.vocab_size, 8192)], -1)

f = lambda t: t.double().contiguous()

def small():
    d = here / "test" / "qwen-small"
    shutil.rmtree(d, ignore_errors=True)
    d.mkdir(parents=True)
    torch.manual_seed(7)
    text = dict(vocab_size=48, hidden_size=24, num_hidden_layers=5, num_attention_heads=4, num_key_value_heads=2, head_dim=16,
                linear_conv_kernel_dim=4, linear_key_head_dim=8, linear_value_head_dim=12, linear_num_key_heads=2,
                linear_num_value_heads=4, moe_intermediate_size=16, shared_expert_intermediate_size=24, num_experts=6,
                num_experts_per_tok=2, rms_norm_eps=1e-6, tie_word_embeddings=False, attn_output_gate=True, hidden_act="silu",
                layer_types=["linear_attention", "full_attention", "linear_attention", "linear_attention", "full_attention"],
                rope_parameters=dict(rope_type="default", rope_theta=10000.0, partial_rotary_factor=0.25))
    cfg = Config(**text)
    with torch.device("meta"): ref = M.Qwen3_5MoeForCausalLM(cfg)
    w = {}
    for k, v in ref.state_dict().items():
        x = torch.randn(v.shape, dtype=torch.float32)
        # Sizes that matter: norms near 1 (stored less 1), rates and gates of ordinary size, matrices that keep rows near 1.
        if "norm.weight" in k: x = 0.3 * x + (1 if "linear_attn.norm" in k else 0)
        elif "A_log" in k or "dt_bias" in k or "conv1d" in k: x = 0.5 * x
        elif v.dim() >= 2 and "embed" not in k: x = x / v.shape[-1] ** 0.5 * 1.5
        k = k.replace("model.", "model.language_model.", 1) if k.startswith("model.") else k
        w[k] = x.contiguous()
    save_file(w, d / "model.safetensors")
    (d / "config.json").write_text(json.dumps({"architectures": ["Qwen3_5MoeForConditionalGeneration"], "text_config": text}, indent=1) + "\n")
    get = lambda k, part=slice(None): w[k if k == "lm_head.weight" else "model.language_model." + k][part].double()
    def expert(l, e):
        gu = get(f"layers.{l}.mlp.experts.gate_up_proj")[e]
        return gu[:cfg.moe_intermediate_size], gu[cfg.moe_intermediate_size:], get(f"layers.{l}.mlp.experts.down_proj")[e]
    ids = torch.randint(0, 48, (19,)).tolist()
    logits = run(cfg, ids, get, expert)
    save_file({"ids": f(torch.tensor(ids)), "logits": f(logits), "experts": f(torch.stack([i for i, _ in seen])),
               "weights": f(torch.stack([v for _, v in seen]))}, here / "test" / "qwen-small.safetensors")

def mlx4(n=64):
    from tokenizers import Tokenizer
    d = here / ".lake" / "qwen36-mlx4"
    files = {}
    for p in sorted(d.glob("*.safetensors")):
        h = safe_open(p, "pt")
        for k in h.keys(): files[k] = h
    def widen(base, part=slice(None)):
        g = lambda k: files[f"{base}.{k}"].get_slice(f"{base}.{k}")[part]
        w, s, b = g("weight"), g("scales").double(), g("biases").double()
        bits = 8 if re.search(r"mlp\.(gate|shared_expert_gate)$", base) else 4
        codes = torch.stack([(w.long() >> t) & (2 ** bits - 1) for t in range(0, 32, bits)], -1).flatten(-2)
        m = codes.shape[-1] // s.shape[-1]
        return s.repeat_interleave(m, -1) * codes.double() + b.repeat_interleave(m, -1)
    root = "language_model.model."
    def get(k, part=slice(None)):
        full = "language_model.lm_head.weight" if k == "lm_head.weight" else root + k
        base = full.removesuffix(".weight")
        if f"{base}.scales" in files: return widen(base, part)
        x = files[full].get_tensor(full).double()
        # MLX stores these norms whole, Hugging Face less 1.
        return x - 1 if re.search(r"(layernorm|q_norm|k_norm)\.weight$|^norm\.weight$", k) else x
    def expert(l, e):
        return tuple(widen(f"{root}layers.{l}.mlp.switch_mlp.{k}_proj", e) for k in ("gate", "up", "down"))
    cfg = Config(**json.loads((d / "config.json").read_text())["text_config"])
    text = (here.parent / "ele" / "Ele" / "Meter.lean").read_text()
    ids = Tokenizer.from_file(str(d / "tokenizer.json")).encode(
        "A mixture of experts is a model that asks a few of its parts at a time. " + text).ids[:384]
    logits = run(cfg, ids[:n], get, expert)
    cols = torch.arange(0, cfg.vocab_size, 6451)
    save_file({"ids": f(torch.tensor(ids)), "cols": f(cols), "logits": f(logits[:, cols]), "lse": f(torch.logsumexp(logits, -1)),
               "argmax": f(logits.argmax(-1)), "experts": f(torch.stack([i for i, _ in seen])),
               "weights": f(torch.stack([v for _, v in seen]))}, here / "test" / "qwen36-mlx4.safetensors")

small() if sys.argv[1:] == ["small"] else mlx4()
