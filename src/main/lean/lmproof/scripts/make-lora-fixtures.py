"""Record what Hugging Face PEFT computes for a LoRA adapter on SmolLM2-135M,
for `lmproof-lora --smol` to match. Run by hand after scripts/fetch-smollm2.sh:

    python3 -I scripts/make-lora-fixtures.py record      # test/smollm2-lora.safetensors
    python3 -I scripts/make-lora-fixtures.py read DIR    # load an adapter directory Lean wrote
                                                         # (lmproof-lora --smol writes out/smol-lora)
                                                         # with PeftModel.from_pretrained and
                                                         # compare its logits with the fixture

The adapter is not stored: both sides draw it from the seeded generator of
LMProof.Model.Rng (`Lora.random`), reimplemented below, so the fixture holds
only what PEFT computed. The model runs in float64 with Hugging Face's float32
casts removed (`f64_exact` from make-hf-fixtures.py).

Made with peft 0.22.0, transformers 5.27.1, torch 2.16.0.
"""
import importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TEXT = "LoRA freezes the base model and learns a low-rank update for some of its projections."
SEED, R, ALPHA, BOUND = 7, 8, 16, 0.05
TARGETS = ["q_proj", "v_proj"]
MASK = (1 << 64) - 1
# Gradients stored entry by entry (the rest are checked through the global norm).
GRADS = ["model.layers.0.self_attn.q_proj.lora_A", "model.layers.0.self_attn.v_proj.lora_B",
         "model.layers.29.self_attn.q_proj.lora_B", "model.layers.29.self_attn.v_proj.lora_A"]


class Rng:
    """LMProof.Model.Rng: a 64-bit LCG with an xor-shift output."""
    def __init__(self, state):
        self.state = state & MASK

    def next(self):
        s = (self.state * 6364136223846793005 + 1442695040888963407) & MASK
        self.state = s
        return s ^ (s >> 29)

    def uniform(self):
        return ((self.next() >> 11) + 0.5) / 9007199254740992.0


def lora_random(cfg):
    """`Lora.random c l SEED BOUND`: for each adapted projection in Config.specs
    order, lora_A (r × in) then lora_B (out × r), every entry uniform in ±BOUND."""
    import numpy as np
    d, L = cfg.hidden_size, cfg.num_hidden_layers
    hd = getattr(cfg, "head_dim", None) or d // cfg.num_attention_heads
    shapes = {"q_proj": (cfg.num_attention_heads * hd, d), "k_proj": (cfg.num_key_value_heads * hd, d),
              "v_proj": (cfg.num_key_value_heads * hd, d), "o_proj": (d, cfg.num_attention_heads * hd),
              "gate_proj": (cfg.intermediate_size, d), "up_proj": (cfg.intermediate_size, d),
              "down_proj": (d, cfg.intermediate_size)}
    order = ["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"]
    g = Rng(SEED * 0x9E3779B97F4A7C15 + 5)
    out = {}
    for i in range(L):
        for name in order:
            if name not in TARGETS:
                continue
            o, n = shapes[name]
            part = "mlp" if name in ("gate_proj", "up_proj", "down_proj") else "self_attn"
            mod = f"model.layers.{i}.{part}.{name}"
            for which, shape in (("lora_A", (R, n)), ("lora_B", (o, R))):
                vals = [BOUND * (2 * g.uniform() - 1) for _ in range(shape[0] * shape[1])]
                out[f"{mod}.{which}"] = np.array(vals, dtype=np.float64).reshape(shape)
    return out


def setup():
    import torch
    from transformers import AutoModelForCausalLM, AutoTokenizer
    spec = importlib.util.spec_from_file_location("hf", os.path.join(HERE, "make-hf-fixtures.py"))
    hf = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hf)
    tok = AutoTokenizer.from_pretrained(".lake/smollm2")
    base = hf.f64_exact(AutoModelForCausalLM.from_pretrained(
        ".lake/smollm2", dtype=torch.float64, attn_implementation="sdpa")).eval()
    ids = tok(TEXT, return_tensors="pt").input_ids
    return base, ids


def record():
    import numpy as np, torch
    from peft import LoraConfig, get_peft_model
    from safetensors.numpy import save_file
    base, ids = setup()
    model = get_peft_model(base, LoraConfig(r=R, lora_alpha=ALPHA, target_modules=TARGETS,
                                            lora_dropout=0.0, bias="none", task_type="CAUSAL_LM"))
    ad = lora_random(base.config)
    with torch.no_grad():
        for name, p in model.named_parameters():
            if "lora_" in name:
                key = name.replace("base_model.model.", "").replace(".default.weight", "")
                p.copy_(torch.from_numpy(ad.pop(key)))
    assert not ad, f"adapters PEFT did not create: {list(ad)[:3]}"
    x, y = ids[:, :-1], ids[0, 1:]
    logits = model(x).logits[0]
    loss = torch.nn.functional.cross_entropy(logits, y)
    loss.backward()
    grads = {n.replace("base_model.model.", "").replace(".default.weight", ""): p.grad
             for n, p in model.named_parameters() if p.requires_grad}
    gnorm = torch.sqrt(sum((g * g).sum() for g in grads.values()))
    top = torch.topk(logits.detach(), 20, dim=-1).indices.flatten().tolist()
    cols = sorted(set(range(256)) | set(top))
    with torch.no_grad():
        merged = model.merge_and_unload()
        ml = merged(x).logits[0]
    out = {
        "ids": x[0].numpy().astype(np.float64), "targets": y.numpy().astype(np.float64),
        "cols": np.array(cols, dtype=np.float64), "bound": np.array([BOUND]),
        "loss": np.array([loss.item()]), "grad_norm": np.array([gnorm.item()]),
        "logits": logits.detach()[:, cols].numpy(), "merged_logits": ml[:, cols].numpy(),
    }
    for k in GRADS:
        out[f"grad.base_model.model.{k}.weight"] = grads[k].numpy()
    print(f"{x.shape[1]} tokens, loss {loss.item():.6f}, grad norm {gnorm.item():.6f}, "
          f"merge changes logits by at most {(ml - logits.detach()).abs().max().item():.3e}")
    save_file({k: np.ascontiguousarray(v) for k, v in out.items()}, "test/smollm2-lora.safetensors",
              metadata={"made_by": "peft 0.22.0, transformers 5.27.1, torch 2.16.0",
                        "revision": "93efa2f097d58c2a74874c7e644dbc9b0cee75a2",
                        "seed": str(SEED), "r": str(R), "alpha": str(ALPHA), "targets": ",".join(TARGETS)})


def read(path):
    import numpy as np, torch
    from peft import PeftModel
    from safetensors.numpy import load_file
    base, _ = setup()
    model = PeftModel.from_pretrained(base, path).eval()
    fx = load_file("test/smollm2-lora.safetensors")
    x = torch.from_numpy(fx["ids"].astype(np.int64))[None]
    cols = fx["cols"].astype(np.int64)
    with torch.no_grad():
        logits = model(x).logits[0][:, cols].numpy()
    d = np.abs(logits - fx["logits"]).max()
    print(f"PeftModel.from_pretrained({path}): logits vs the fixture, worst difference {d:.3e}")
    sys.exit(0 if d < 1e-9 else 1)


if __name__ == "__main__":
    {"record": record, "read": read}[sys.argv[1]](*sys.argv[2:])
