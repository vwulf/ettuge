"""Part 5's sentence through SmolLM2-135M, in PyTorch (the witness, not the Lean).

    pip install torch transformers
    python part5_check.py DIR    # DIR holds tokenizer.json, config.json, model.safetensors
                                 # from huggingface.co/HuggingFaceTB/SmolLM2-135M
"""
import json, math, sys, torch
from transformers import AutoModelForCausalLM, AutoTokenizer
d = sys.argv[1]
tok = AutoTokenizer.from_pretrained(d)
model = AutoModelForCausalLM.from_pretrained(d, dtype=torch.float32).eval()
print("numbers in the model:", f"{sum(p.numel() for p in model.parameters()):,}")
ids = tok("Kannada is a Dravidian language spoken in").input_ids
print(len(ids), "pieces:", [tok.decode([i]) for i in ids])
with torch.no_grad():
    p = model(torch.tensor([ids])).logits[0, -1].softmax(-1)
top = p.topk(6)
print("next:", [(tok.decode([i]), round(x, 3)) for x, i in zip(top.values.tolist(), top.indices.tolist())])
out = model.generate(torch.tensor([ids]), max_new_tokens=24, do_sample=False)[0]
print("24 more pieces:", tok.decode(out))
kn = "ಕನ್ನಡ"
print(kn, len(kn), "characters,", len(kn.encode()), "bytes,", len(tok(kn).input_ids), "pieces,",
      "round trip", tok.decode(tok(kn).input_ids) == kn)

merges = [tuple(m.split(" ")) if isinstance(m, str) else tuple(m)
          for m in json.load(open(d + "/tokenizer.json"))["model"]["merges"]]
rank = {m: i for i, m in enumerate(merges)}
w = list("Kannada")
while c := [(rank[q], q) for q in zip(w, w[1:]) if q in rank]:
    r, (a, b) = min(c); out, k = [], 0
    while k < len(w):
        two = w[k:k + 2] == [a, b]
        out.append(a + b if two else w[k]); k += 2 if two else 1
    w = out; print("  glue", r, w)
print("tiny model: choosing among", round(math.exp(6.27)), "then", round(math.exp(4.26)))
