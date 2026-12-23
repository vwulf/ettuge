"""Record what Hugging Face's own code computes for Qwen3.5-0.8B-Base (A9,
Gated DeltaNet), for Lean to match. Run by hand after
scripts/fetch-qwen35.sh:

    python3 -I scripts/make-qwen35-fixtures.py tokens   # test/qwen35-tokens.json (needs tokenizers)
    python3 -I scripts/make-qwen35-fixtures.py logits   # test/qwen35.safetensors (needs torch, transformers)
    python3 -I scripts/make-qwen35-fixtures.py prefix   # test/qwen35-4layers.safetensors: the first 4 layers only

The token texts are make-hf-fixtures.py's, plus the two frozen corpus files.
Made with tokenizers 0.23.3, transformers 5.27.1, torch 2.16.0.
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = ".lake/qwen35"
REV = "dc7cdfe2ee4154fa7e30f5b51ca41bfa40174e68"


def texts():
    src = open(os.path.join(HERE, "make-hf-fixtures.py"), encoding="utf-8").read()
    start = src.index("TEXTS = [")
    end = src.index("]\n", start) + 2
    scope = {}
    exec(src[start:end], scope)
    return scope["TEXTS"]


def tokens():
    from tokenizers import Tokenizer
    t = Tokenizer.from_file(f"{DIR}/tokenizer.json")
    out = [{"text": s, "ids": t.encode(s).ids} for s in texts()]
    for p in ["test/corpus/lean-stack-why.md", "test/corpus/madhava-read-the-verse.md"]:
        s = open(p, encoding="utf-8").read()
        out.append({"text": s, "ids": t.encode(s).ids, "name": p})
    with open("test/qwen35-tokens.json", "w") as f:
        json.dump(out, f, ensure_ascii=False)
        f.write("\n")


PROMPT = "The Lean theorem prover is"


def logits():
    run(None)


def prefix():
    """The model cut to its first 4 layers (3 Gated DeltaNet, 1 gated
    attention), then the final norm and the head: what the backends check."""
    run(4)


def run(layers):
    """Qwen3.5's text model in float64, as Hugging Face's code computes it but
    kept in float64 throughout: its norms, rotary tables and both delta-rule
    implementations cast to float32 (`.float()`, `.to(torch.float32)`, a
    float32 `inv_freq`), so those casts are patched out."""
    import contextlib
    import numpy as np
    import torch
    from safetensors import safe_open
    from safetensors.numpy import save_file
    from transformers import AutoTokenizer
    from transformers.models.qwen3_5 import configuration_qwen3_5 as cfgm
    from transformers.models.qwen3_5 import modeling_qwen3_5 as mq

    @contextlib.contextmanager
    def keep_f64():
        orig_float, orig_to = torch.Tensor.float, torch.Tensor.to
        def to(self, *a, **k):
            if self.dtype == torch.float64:
                a = tuple(torch.float64 if x is torch.float32 else x for x in a)
                if k.get("dtype") is torch.float32:
                    k["dtype"] = torch.float64
            return orig_to(self, *a, **k)
        torch.Tensor.float = lambda self, *a, **k: self.double()
        torch.Tensor.to = to
        try:
            yield
        finally:
            torch.Tensor.float, torch.Tensor.to = orig_float, orig_to

    full = json.load(open(f"{DIR}/config.json"))
    tcd = dict(full["text_config"])
    if layers is not None:
        tcd["num_hidden_layers"] = layers
        tcd["layer_types"] = tcd["layer_types"][:layers]
    tc = cfgm.Qwen3_5TextConfig(**tcd)
    tc._attn_implementation = "sdpa"
    model = mq.Qwen3_5ForCausalLM(tc).to(torch.float64).eval()
    sd = {}
    with safe_open(f"{DIR}/model.safetensors", "pt") as f:
        for k in f.keys():
            if k.startswith("model.language_model.layers.") and layers is not None \
                    and int(k.split(".")[3]) >= layers:
                continue
            if k.startswith("model.language_model."):
                sd["model." + k[len("model.language_model."):]] = f.get_tensor(k).to(torch.float64)
    missing, unexpected = model.load_state_dict(sd, strict=False)
    assert unexpected == [] and all(m == "lm_head.weight" for m in missing), (missing, unexpected)
    model.tie_weights()
    rot = model.model.rotary_emb
    dim = rot.inv_freq.shape[0] * 2
    theta = tc.rope_parameters["rope_theta"]
    rot.inv_freq = 1.0 / (theta ** (torch.arange(0, dim, 2, dtype=torch.float64) / dim))
    tok = AutoTokenizer.from_pretrained(DIR)
    ids = torch.tensor([tok(PROMPT)["input_ids"]])
    with torch.no_grad(), keep_f64():
        l = model(ids, use_cache=False).logits[0]
        if layers is not None:
            gen = None
        else:
            gen = model.generate(ids, max_new_tokens=8, do_sample=False)[0, ids.shape[1]:]
    assert l.dtype == torch.float64
    cols = sorted(set(range(256)) | set(torch.topk(l, 20, dim=-1).indices.flatten().tolist()))
    if layers is not None:
        res = {"ids": ids[0].numpy().astype(np.float64), "cols": np.array(cols, dtype=np.float64),
               "logits": l[:, cols].numpy()}
        print("ids", ids[0].tolist(), "|", layers, "layers")
        save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, f"test/qwen35-{layers}layers.safetensors",
                  metadata={"made_by": "transformers 5.27.1, torch 2.16.0", "revision": REV, "layers": str(layers)})
        return
    res = {
        "ids": ids[0].numpy().astype(np.float64),
        "cols": np.array(cols, dtype=np.float64),
        "logits": l[:, cols].numpy(),
        "lse": torch.logsumexp(l, -1).numpy(),
        "greedy": gen.numpy().astype(np.float64),
    }
    print("ids", ids[0].tolist(), "| greedy", repr(tok.decode(gen)))
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/qwen35.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0", "revision": REV})


if __name__ == "__main__":
    {"tokens": tokens, "logits": logits, "prefix": prefix}[sys.argv[1]](*sys.argv[2:])
