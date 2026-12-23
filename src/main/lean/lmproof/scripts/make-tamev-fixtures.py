"""Record what TAMEV-Micro (Tamkimd/tamev-micro-minilm, Apache 2.0) computes
for a few decisions, for Lean to match. Run by hand after
scripts/fetch-tamev.sh:

    python3 -I scripts/make-tamev-fixtures.py   # test/tamev.safetensors

The model's own code (`modeling_tamev.py`, loaded with trust_remote_code) is
not run. This script rebuilds the same computation from stock parts, read off
`modeling_tamev.py` at the pinned revision: the encoder is transformers'
`BertModel` with the backbone's config and the checkpoint's `encoder.*`
weights; the context (`state`, a newline, `question`) and each option are
encoded alone (no padding) and mean-pooled over their tokens; the pointer
head scores option `i` as `(W_q c) · (W_k o_i) / √64`, the probabilities are
`softmax(logits / T)` with the checkpoint's `T`, and `predict_decision`'s
calibration raises them to the power `calibration_by_k[K]` and renormalises.
Everything is float64 (BERT has no float32 casts in Hugging Face; eager
attention).

Checked once against the authors' own ONNX export (model.onnx at the same
revision, sha256 5a69ec55…, run in onnxruntime with the recorded ids): logits
within 1.4e-6 and probabilities within 2.5e-7, float32 rounding.

Records, per decision: the context's and options' ids, the pooled context
vector, the pooled option vectors, the logits, the probabilities and the
calibrated probabilities.

Made with transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0.
"""
import json

import numpy as np
import torch
from safetensors.numpy import save_file
from safetensors.torch import load_file
from tokenizers import Tokenizer
from transformers import BertConfig, BertModel

DIR = ".lake/tamev"
DECISIONS = [
    ("My transaction on a Visa card was rejected while I was travelling in Tokyo.",
     "Which service queue should handle this incident?",
     ["verify_travel_unblock", "file_fraud_dispute", "replace_damaged_card", "branch_appointment"]),
    ("Customer reports a debit card block during an overseas ATM withdrawal.",
     "Select the incident resolution playbook",
     ["Verify identity and lift the travel restriction", "Open an unauthorized-transaction fraud case",
      "Direct the customer to the nearest branch"]),
    ("The build failed on main after the last merge; two tests time out.",
     "Is this urgent?", ["Yes / True", "No / False"]),
    ("The movie was long, but the ending made it worth it.",
     "Rate the review", ["Rating 1", "Rating 2", "Rating 3", "Rating 4", "Rating 5"]),
    ("I want to move money from savings to my checking account.",
     "", ["transfer", "balance", "card_arrival", "exchange_rate", "pin_blocked", "top_up_failed"]),
]


def main():
    cfg = json.load(open(f"{DIR}/config.json"))
    tok = Tokenizer.from_file(f"{DIR}/tokenizer.json")
    tok.no_padding()
    bcfg = BertConfig.from_json_file(f"{DIR}/backbone-config.json")
    bcfg._attn_implementation = "eager"
    bb = BertModel(bcfg, add_pooling_layer=False)
    sd = load_file(f"{DIR}/model.safetensors")
    enc = {k[len("encoder."):]: v for k, v in sd.items() if k.startswith("encoder.") and not k.startswith("encoder.pooler.")}
    missing, unexpected = bb.load_state_dict(enc, strict=False)
    assert not unexpected and all("position_ids" in m for m in missing), (missing, unexpected)
    bb = bb.double().eval()
    wq = sd["pointer_head.q_proj.weight"].double()
    wk = sd["pointer_head.k_proj.weight"].double()
    t = max(float(sd["pointer_head.temperature"]), 0.05)
    scale = 1.0 / np.sqrt(cfg["projection_dim"])

    def ids_of(text, max_len):
        tok.enable_truncation(max_len)
        return tok.encode(text).ids

    def pooled(ids):
        x = torch.tensor([ids])
        with torch.no_grad():
            h = bb(input_ids=x, attention_mask=torch.ones_like(x)).last_hidden_state[0]
        return h.mean(0)

    res = {}
    for i, (state, question, options) in enumerate(DECISIONS):
        ctx = f"{state}\n{question}".strip() if question else state
        cids = ids_of(ctx, cfg["max_state_len"])
        oids = [ids_of(o, cfg["max_opt_len"]) for o in options]
        c = pooled(cids)
        o = torch.stack([pooled(x) for x in oids])
        logits = (wk @ o.T).T @ (wq @ c) * scale
        probs = torch.softmax(logits / t, -1)
        delta = cfg["calibration_by_k"].get(str(len(options)))
        cal = probs if delta is None else probs.clamp(min=1e-12) ** float(delta)
        cal = cal / cal.sum()
        p = f"d{i}."
        res[p + "ctx_ids"] = np.array(cids, dtype=np.float64)
        res[p + "opt_ids"] = np.array([t for x in oids for t in x], dtype=np.float64)
        res[p + "opt_lens"] = np.array([len(x) for x in oids], dtype=np.float64)
        res[p + "ctx_vec"] = c.numpy()
        res[p + "opt_vecs"] = o.numpy()
        res[p + "logits"] = logits.numpy()
        res[p + "probs"] = probs.numpy()
        res[p + "calibrated"] = cal.numpy()
        print(i, options[int(cal.argmax())], np.round(cal.numpy(), 4))
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/tamev.safetensors",
              metadata={"made_by": "transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0",
                        "revision": "c1b95679390911748aad57f634bed70e5f87a084"})


if __name__ == "__main__":
    main()
