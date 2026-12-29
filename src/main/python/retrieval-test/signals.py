"""What a model says, and how sure it is: is it a judge of what it knows and of what a text answers?

    python3 signals.py ask MODEL_DIR OUT.jsonl FOUND.jsonl...      # half of the tuning questions
    python3 signals.py table NAME=OUT.jsonl... -- FOUND.jsonl...

Each question is asked without a text (`none`), whether the model knows its answer (`know`), and,
with the best passage found (`fit`) and the best one other than the right one (`gone`): for the
answer (`ans`), for the answer or "not in the text" (`may`), and whether the text answers it (`yn`).
"""
import json
import re
import sys

from score import contains, norm

items = {i["id"]: i for f in ("items.json", "extra.json") for i in json.load(open(f))}


def read(files):
    return [json.loads(line) for f in files for line in open(f)]


def best(r, where):
    """The best passage and its score."""
    right = items[r["id"]]["right"] if where == "gone" else None
    return next((p, s / 1e6) for p, s in zip(r["reread"], r["scores"]) if p != right)


def prompt(kind, q, p):
    q = f"Question: {q}"
    return {
        "none": f"Answer the question in a few words.\n\n{q}",
        "know": f"{q}\n\nDo you know the answer to this question for certain? Reply yes or no.",
        "ans": f"Answer the question in a few words, using the text below.\n\n{p}\n\n{q}",
        "may": "Answer the question in a few words, using the text below. If the text does not answer it, "
               f'reply "not in the text".\n\n{p}\n\n{q}',
        "yn": f"{p}\n\n{q}\n\nDoes the text above answer the question? Reply yes or no."}[kind]


def ask(path, out, found):
    import torch
    from transformers import AutoModelForCausalLM, AutoTokenizer
    tok = AutoTokenizer.from_pretrained(path)
    tok.padding_side = "left"
    model = AutoModelForCausalLM.from_pretrained(path, dtype=torch.bfloat16).eval()
    yes, no = ([tok.encode(w, add_special_tokens=False)[0] for w in ws] for ws in (("yes", "Yes"), ("no", "No")))
    found = {r["id"]: r for r in found}
    jobs = []
    for i in [i for i in items.values() if i["set"] in ("tune", "trivia-tune")][::2]:
        r, q = found[i["id"]], i["question"]
        jobs += [(i["id"], k, "", prompt(k, q, None)) for k in ("none", "know")]
        for where in ("fit", "gone"):
            if where == "fit" or best(r, "gone") != best(r, "fit"):
                jobs += [(i["id"], k, where, prompt(k, q, best(r, where)[0])) for k in ("ans", "may", "yn")]
    with torch.inference_mode(), open(out, "w") as f:
        for judged in (True, False):
            js = sorted((j for j in jobs if (j[1] in ("know", "yn")) == judged), key=lambda j: len(j[3]))
            while js:
                size = max(1, min(16, 12000 // len(js[min(15, len(js) - 1)][3])))
                batch, js = js[:size], js[size:]
                x = tok([tok.apply_chat_template([dict(role="user", content=j[3])], tokenize=False,
                                                 add_generation_prompt=True) for j in batch],
                        return_tensors="pt", padding=True, add_special_tokens=False)
                if judged:
                    ps = model(**x, logits_to_keep=1).logits[:, -1].float().softmax(-1)
                    said = [dict(yes=(p[yes].sum() / (p[yes].sum() + p[no].sum() + 1e-9)).item()) for p in ps]
                else:
                    g = model.generate(**x, max_new_tokens=32, do_sample=False, repetition_penalty=1.0,
                                       pad_token_id=tok.pad_token_id, output_logits=True, return_dict_in_generate=True)
                    y = g.sequences[:, x.input_ids.shape[1]:]
                    lp = torch.stack(g.logits, 1).float().log_softmax(-1).gather(-1, y[..., None])[..., 0]
                    said = []
                    for ids, ps in zip(y.tolist(), lp.tolist()):
                        n = ids.index(tok.eos_token_id) + 1 if tok.eos_token_id in ids else len(ids)
                        said.append(dict(out=tok.decode(ids[:n], skip_special_tokens=True), least=min(ps[:n])))
                for j, s in zip(batch, said):
                    f.write(json.dumps(dict(id=j[0], kind=j[1], where=j[2], **s), ensure_ascii=False) + "\n")
                f.flush()


def auc(good, bad):
    """How often a good one has the larger number."""
    return sum((a > b) + (a == b) / 2 for a in good for b in bad) / (len(good) * len(bad))


def declines(text):
    return "not in text" in norm(text) or \
        re.search(r"\b(does not|doesnt|not) (mention|provide|specif|state|answer|contain)", norm(text)) is not None


def table(name, rows, found):
    said = {(r["id"], r["kind"], r["where"]): r for r in rows}
    good, bad = [], []
    for r in found:
        i = items[r["id"]]
        for where in ("fit", "gone"):
            if i["set"] == "tune" and (i["id"], "yn", where) in said:
                p, s = best(r, where)
                row = (s, said[i["id"], "yn", where]["yes"], said[i["id"], "ans", where]["least"],
                       declines(said[i["id"], "may", where]["out"]))
                if p == i["right"]:
                    good.append(row)
                elif not contains(p, i["answers"]):
                    bad.append(row)
    print(f"{name}: {len(good)} right passages, {len(bad)} wrong ones.", *[
        f"{what} {auc([g[k] for g in good], [b[k] for b in bad]):.0%}"
        for k, what in enumerate(("re-reader's score", "says yes", "least likely word"))], sep="  ")
    print("   declines:", *[f"{sum(x[3] for x in xs) / len(xs):.0%}" for xs in (good, bad)])
    known = [(said[i, "know", ""]["yes"] > .5, contains(r["out"], items[i]["answers"]))
             for (i, kind, _), r in said.items() if kind == "none"]
    print(f"   says it knows {sum(k for k, _ in known)} of {len(known)}, right on {sum(k and ok for k, ok in known)}")


if sys.argv[1] == "ask":
    ask(sys.argv[2], sys.argv[3], read(sys.argv[4:]))
else:
    cut = sys.argv.index("--")
    for arg in sys.argv[2:cut]:
        name, path = arg.split("=")
        table(name, read([path]), read(sys.argv[cut + 1:]))
