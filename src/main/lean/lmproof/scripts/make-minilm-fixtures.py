"""Record what the two MiniLM checkpoints compute for the texts of
test/minilm-texts.json, for Lean to match. Run by hand after scripts/fetch-minilm.sh:

    python3 -I scripts/make-minilm-fixtures.py    # test/minilm.safetensors

Token ids are `tokenizers`' own. The vectors are transformers' `BertModel` in float64,
mean-pooled over the tokens and made one long, which is what sentence-transformers does
for all-MiniLM-L6-v2. The scores are `BertForSequenceClassification`'s in float64.

Made with transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0.
"""
import json

import numpy as np
import torch
from safetensors.numpy import save_file
from tokenizers import Tokenizer
from transformers import BertForSequenceClassification, BertModel

data = json.load(open("test/minilm-texts.json"))
texts = data["texts"]


def load(name, cls, limit, **kw):
    tok = Tokenizer.from_file(f".lake/{name}/tokenizer.json")
    tok.no_padding()
    tok.enable_truncation(limit)
    return tok, cls.from_pretrained(f".lake/{name}", dtype=torch.float64, attn_implementation="eager", **kw).eval()


out = {}
tok, net = load("minilm", BertModel, 256, add_pooling_layer=False)
with torch.no_grad():
    for i, t in enumerate(texts):
        ids = tok.encode(t).ids
        v = net(input_ids=torch.tensor([ids])).last_hidden_state[0].mean(0)
        out[f"ids{i}"] = np.array(ids, dtype=np.float64)
        out[f"vec{i}"] = (v / v.norm()).numpy()
    tok, net = load("minilm-rerank", BertForSequenceClassification, 512)
    for i, (q, p) in enumerate(data["pairs"]):
        e = tok.encode(texts[q], texts[p])
        s = net(input_ids=torch.tensor([e.ids]), token_type_ids=torch.tensor([e.type_ids])).logits[0]
        out[f"pair{i}"] = np.array([e.ids, e.type_ids], dtype=np.float64)
        out[f"score{i}"] = s.numpy()
        print(texts[q][:40], "|", texts[p][:40], float(s[0]))
save_file({k: np.ascontiguousarray(v) for k, v in out.items()}, "test/minilm.safetensors",
          metadata={"made_by": "transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0"})
