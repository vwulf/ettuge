"""Greedy answers of at most 32 tokens, one line of JSON each.

    python3 run.py MODEL_DIR OUT.jsonl CONDITIONS [--half] [--f32] [--found FOUND.jsonl]

CONDITIONS: a comma-separated list of none, right, wrong, five, top5, rev5, top1.
With --found, the output of `lmproof-search answer`, also words1, words5, meaning1, joined5,
reread1 and so on: the first passages that that search finds. Only its questions are asked.
--half takes every other SQuAD question. Weights are bfloat16 (as published) unless --f32.
"""
import json
import sys
import time

import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

path, out, conds = sys.argv[1:4]
conds = conds.split(",")
items = json.load(open("items.json"))
if "--half" in sys.argv:
    items = [i for i in items if i["set"] != "squad" or int(i["id"].split("-")[1]) % 2 == 0]
if "--found" in sys.argv:
    found = {r["id"]: r for r in map(json.loads, open(sys.argv[sys.argv.index("--found") + 1]))}
    items = [i for i in items if i["id"] in found]
    for i in items:
        for c in conds:
            search, k = c.rstrip("0123456789"), c.lstrip("abcdefghijklmnopqrstuvwxyz")
            if search in found[i["id"]]:
                i[c] = found[i["id"]][search][:int(k)]
tok = AutoTokenizer.from_pretrained(path)
tok.padding_side = "left"
model = AutoModelForCausalLM.from_pretrained(
    path, dtype=torch.float32 if "--f32" in sys.argv else torch.bfloat16).eval()


def prompt(item, cond):
    q = f"Question: {item['question']}"
    if cond == "none":
        text = f"Answer the question in a few words.\n\n{q}"
    else:
        ps = item[cond] if isinstance(item[cond], list) else [item[cond]]
        text = "Answer the question in a few words, using the text below.\n\n" + "\n\n".join(ps) + f"\n\n{q}"
    return tok.apply_chat_template([dict(role="user", content=text)], tokenize=False, add_generation_prompt=True)


jobs = sorted(((i, c, prompt(i, c)) for i in items for c in conds), key=lambda j: len(j[2]))
size = 4 if any(c == "five" or c.endswith("5") for c in conds) else 16
start = time.time()
with torch.inference_mode(), open(out, "w") as f:
    for k in range(0, len(jobs), size):
        batch = jobs[k:k + size]
        x = tok([j[2] for j in batch], return_tensors="pt", padding=True, add_special_tokens=False)
        y = model.generate(**x, max_new_tokens=32, do_sample=False, repetition_penalty=1.0,
                           pad_token_id=tok.pad_token_id)
        for (i, c, _), o in zip(batch, y[:, x.input_ids.shape[1]:]):
            f.write(json.dumps(dict(id=i["id"], cond=c, out=tok.decode(o, skip_special_tokens=True)),
                               ensure_ascii=False) + "\n")
        f.flush()
print(out, len(jobs), "answers in", round(time.time() - start), "s")
