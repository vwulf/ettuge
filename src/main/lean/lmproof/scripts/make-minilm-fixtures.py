"""Record what the three MiniLM checkpoints compute for the texts of
test/minilm-texts.json, for Lean to match. Run by hand after scripts/fetch-minilm.sh:

    python3 -I scripts/make-minilm-fixtures.py    # test/minilm.safetensors

Token ids are `tokenizers`' own. The vectors are transformers' `BertModel` in float64,
mean-pooled over the tokens and made one long, which is what sentence-transformers does
for all-MiniLM-L6-v2. The scores are `BertForSequenceClassification`'s in float64. The
margins are `BertForQuestionAnswering`'s best span of at most 21 tokens in the passage
less its score for the first token, in float64.

Made with transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0.
"""
import json

import numpy as np
import torch
from safetensors.numpy import save_file
from tokenizers import Tokenizer
from transformers import BertForQuestionAnswering, BertForSequenceClassification, BertModel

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
    # its vocabulary is the re-reader's, so the token ids above are its too
    vocab = [line.rstrip("\n") for line in open(".lake/minilm-squad2/vocab.txt", encoding="utf-8")]
    assert tok.get_vocab() == {t: i for i, t in enumerate(vocab)}
    net = BertForQuestionAnswering.from_pretrained(".lake/minilm-squad2", dtype=torch.float64, attn_implementation="eager").eval()
    for i, (q, p) in enumerate(data["pairs"]):
        e = tok.encode(texts[q], texts[p])
        o = net(input_ids=torch.tensor([e.ids]), token_type_ids=torch.tensor([e.type_ids]))
        s, t = o.start_logits[0], o.end_logits[0]
        inside = [k for k, n in enumerate(e.sequence_ids) if n == 1]
        best = max(float(s[a] + t[b]) for a in inside for b in inside if a <= b <= a + 20)
        out[f"margin{i}"] = np.array([best - float(s[0] + t[0])])
        print("margin", texts[q][:40], "|", texts[p][:40], out[f"margin{i}"][0])
save_file({k: np.ascontiguousarray(v) for k, v in out.items()}, "test/minilm.safetensors",
          metadata={"made_by": "transformers 5.27.1, tokenizers 0.23.3, torch 2.16.0"})
