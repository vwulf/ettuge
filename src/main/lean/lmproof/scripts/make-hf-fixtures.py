"""Record what Hugging Face's own code computes for SmolLM2-135M, for Lean to
match. Run by hand after scripts/fetch-smollm2.sh:

    python3 -I scripts/make-hf-fixtures.py tokens   # test/smollm2-tokens.json  (needs tokenizers)
    python3 -I scripts/make-hf-fixtures.py logits   # test/smollm2-logits.safetensors (needs torch, transformers)
    python3 -I scripts/make-hf-fixtures.py files OUT.json FILE...  # ids of whole files, for
                                                    # lmproof-hf-tok's by-hand check

Made with tokenizers 0.23.3, transformers 5.27.1, torch 2.16.0.
"""
import json, sys

TEXTS = [
    "Hello world",
    "The Lean stack: effects to tensors, proved and tested.",
    "it's 2026, I'll   go!\n\n  x",
    "  leading and trailing spaces  ",
    "tabs\tand\r\nwindows newlines\n\n\n",
    "Numbers: 3.14159, 1,000,000 and 42nd; ½ and ೬೭.",
    "ಕನ್ನಡ ನುಡಿ: ಎಲ್ಲರ ಕನ್ನಡ. Eke romanisation: kannaDa nuDi.",
    "日本語のテキスト、そして emoji 🙂🚀 and accents: café, naïve, Ærøskøbing.",
    "def f(x):\n    return x ** 2  # square\n",
    "theorem decode_encode (t : Tokenizer) : t.decode (t.encode s) = s := by simp",
    "<|endoftext|>Special tokens <|im_start|>user\nhi<|im_end|> inside text.",
    "CAPS and MiXeD case, don't won't they're we've I'm he'd she'll 'quoted'",
    "'s 't 're 've 'm 'll 'd ''s",
    "a" * 50 + " " + "ab" * 20,
    "",
    " ",
    "\n",
    "Ünïcödé ŵŏŕđš — dashes – and “quotes” … ellipsis",
    "x\u00a0y\u2003z\u3000w",
    "मराठी और हिन्दी, தமிழ், తెలుగు, മലയാളം",
]

def tokens():
    from tokenizers import Tokenizer
    t = Tokenizer.from_file(".lake/smollm2/tokenizer.json")
    out = [{"text": s, "ids": t.encode(s).ids} for s in TEXTS]
    with open("test/smollm2-tokens.json", "w") as f:
        json.dump(out, f, ensure_ascii=False, indent=0)
        f.write("\n")

PROMPTS = [
    "The Lean theorem prover is a programming language and",
    "Kannada is a Dravidian language spoken in",
]
NEW_TOKENS = 24


def f64_exact(model):
    """Hugging Face's Llama computes RMSNorm, RoPE's cos/sin and (in eager
    attention) the softmax in float32 even when the model is float64. Patch the
    first two to stay in the model's dtype and use SDPA attention, which keeps
    it, so the float64 run is float64 throughout."""
    import torch
    import transformers.models.llama.modeling_llama as m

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

    m.LlamaRMSNorm.forward = rms_forward
    m.LlamaRotaryEmbedding.forward = rope_forward
    return model


def greedy(model, ids, n):
    """Argmax continuation, the whole sequence recomputed at each step (no cache,
    no stopping at the end-of-text token)."""
    import torch
    for _ in range(n):
        with torch.no_grad():
            nxt = model(ids).logits[0, -1].argmax()
        ids = torch.cat([ids, nxt.view(1, 1)], dim=1)
    return ids[0]


def logits():
    """For each prompt: its ids, the logits at a fixed set of vocabulary entries
    (the first 256 and every position's top 20) and each position's log-sum-exp,
    from Hugging Face's model in float32 as shipped and in float64 with its
    float32 casts removed; and greedy continuations from both."""
    import numpy as np, torch
    from safetensors.numpy import save_file
    from transformers import AutoModelForCausalLM, AutoTokenizer
    tok = AutoTokenizer.from_pretrained(".lake/smollm2")
    m32 = AutoModelForCausalLM.from_pretrained(".lake/smollm2", dtype=torch.float32, attn_implementation="eager").eval()
    out = {}
    for k, p in enumerate(PROMPTS):
        ids = tok(p, return_tensors="pt").input_ids
        with torch.no_grad():
            l32 = m32(ids).logits[0].double()
            g32 = greedy(m32, ids, NEW_TOKENS)
        out[f"p{k}.ids"] = ids[0].numpy().astype(np.float64)
        out[f"p{k}.f32.logits"] = l32
        out[f"p{k}.f32.greedy"] = g32.numpy().astype(np.float64)
    m64 = f64_exact(AutoModelForCausalLM.from_pretrained(".lake/smollm2", dtype=torch.float64,
                                                         attn_implementation="sdpa").eval())
    for k, p in enumerate(PROMPTS):
        ids = tok(p, return_tensors="pt").input_ids
        with torch.no_grad():
            l64 = m64(ids).logits[0]
            g64 = greedy(m64, ids, NEW_TOKENS)
        top = torch.topk(l64, 20, dim=-1).indices.flatten().tolist()
        cols = sorted(set(range(256)) | set(top))
        out[f"p{k}.cols"] = np.array(cols, dtype=np.float64)
        out[f"p{k}.f64.logits"] = l64[:, cols].numpy()
        out[f"p{k}.f64.lse"] = torch.logsumexp(l64, -1).numpy()
        out[f"p{k}.f64.greedy"] = g64.numpy().astype(np.float64)
        l32 = out[f"p{k}.f32.logits"]
        out[f"p{k}.f32.lse"] = torch.logsumexp(l32, -1).numpy()
        out[f"p{k}.f32.logits"] = l32[:, cols].numpy()
        print(p, "| f32 vs f64 max diff", np.abs(out[f"p{k}.f32.logits"] - out[f"p{k}.f64.logits"]).max(),
              "| greedy same:", out[f"p{k}.f32.greedy"].tolist() == g64.tolist(), "|", repr(tok.decode(g64)))
    save_file({k: np.ascontiguousarray(v) for k, v in out.items()}, "test/smollm2-logits.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0", "revision": "93efa2f097d58c2a74874c7e644dbc9b0cee75a2"})


def files(out_path, *paths):
    from tokenizers import Tokenizer
    t = Tokenizer.from_file(".lake/smollm2/tokenizer.json")
    out = []
    for p in paths:
        s = open(p, encoding="utf-8").read()
        out.append({"text": s, "ids": t.encode(s).ids, "name": p})
    with open(out_path, "w") as f:
        json.dump(out, f, ensure_ascii=False)

if __name__ == "__main__":
    {"tokens": tokens, "logits": logits, "files": files}[sys.argv[1]](*sys.argv[2:])
