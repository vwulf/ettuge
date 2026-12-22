"""Eval data and PyTorch reference scores for `lmproof-eval`. Run by hand after
scripts/fetch-smollm2.sh:

    python3 -I scripts/make-eval-fixtures.py data PARQUET   # test/evals/arc-easy-100.jsonl
    python3 -I scripts/make-eval-fixtures.py scores          # test/evals/smollm2-scores.safetensors

`data` takes the first 100 questions of the ARC-Easy test split (allenai/ai2_arc,
ARC-Easy/test-00000-of-00001.parquet, CC BY-SA 4.0) and writes them in the
prompt format lm-evaluation-harness uses for arc_easy: context
"Question: {question}\\nAnswer:", one continuation " {choice}" per choice.

acc_norm divides each log-likelihood by the continuation's length in characters,
as the harness does.

`scores` runs SmolLM2-135M in float64 with Hugging Face's float32 casts removed
(`f64_exact` from make-hf-fixtures.py) and records, for every choice, the summed
log-probability of its continuation tokens given the context, tokenized as the
harness does (`whole = enc(context + continuation)`, `ctx = enc(context)`, the
continuation is `whole[len(ctx):]`); and for BPB_TEXT the summed negative
log-likelihood of every token after the first.

Made with transformers 5.27.1, torch 2.16.0.
"""
import importlib.util, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = "test/evals/arc-easy-100.jsonl"
SCORES = "test/evals/smollm2-scores.safetensors"
BPB_TEXT = ("Kannada is a Dravidian language spoken predominantly by the people of Karnataka "
            "in southwestern India. It is written in its own script, which descends from the "
            "Kadamba script, and has a literary tradition of more than a thousand years.")


def data(parquet):
    import pyarrow.parquet as pq
    rows = pq.read_table(parquet).to_pylist()[:100]
    with open(DATA, "w") as f:
        for r in rows:
            labels = r["choices"]["label"]
            item = {"id": r["id"], "context": f"Question: {r['question']}\nAnswer:",
                    "choices": [" " + t for t in r["choices"]["text"]],
                    "answer": labels.index(r["answerKey"])}
            f.write(json.dumps(item, ensure_ascii=False) + "\n")


def scores():
    import numpy as np, torch
    from safetensors.numpy import save_file
    from transformers import AutoModelForCausalLM, AutoTokenizer
    spec = importlib.util.spec_from_file_location("hf", os.path.join(HERE, "make-hf-fixtures.py"))
    hf = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hf)
    tok = AutoTokenizer.from_pretrained(".lake/smollm2")
    model = hf.f64_exact(AutoModelForCausalLM.from_pretrained(
        ".lake/smollm2", dtype=torch.float64, attn_implementation="sdpa")).eval()
    enc = lambda s: tok(s, add_special_tokens=False).input_ids
    items = [json.loads(l) for l in open(DATA)]
    ll, counts = [], []
    correct = correct_norm = 0
    for it in items:
        ctx = enc(it["context"])
        scores_, norms = [], []
        for ch in it["choices"]:
            whole = enc(it["context"] + ch)
            cont = whole[len(ctx):]
            with torch.no_grad():
                logp = torch.log_softmax(model(torch.tensor([whole])).logits[0], -1)
            s = sum(logp[len(ctx) - 1 + k, t].item() for k, t in enumerate(cont))
            ll.append(s)
            scores_.append(s)
            norms.append(s / len(ch))  # the harness divides by characters
        counts.append(len(it["choices"]))
        correct += int(np.argmax(scores_) == it["answer"])
        correct_norm += int(np.argmax(norms) == it["answer"])
    ids = enc(BPB_TEXT)
    with torch.no_grad():
        logp = torch.log_softmax(model(torch.tensor([ids])).logits[0], -1)
    nll = -sum(logp[k, ids[k + 1]].item() for k in range(len(ids) - 1))
    print(f"{len(items)} items: acc {correct / len(items):.4f}, acc_norm {correct_norm / len(items):.4f}; "
          f"text: {len(ids)} tokens, nll {nll:.6f}")
    save_file({"loglik": np.array(ll), "choices": np.array(counts, dtype=np.float64),
               "bpb_nll": np.array([nll])}, SCORES,
              metadata={"bpb_text": BPB_TEXT, "made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "93efa2f097d58c2a74874c7e644dbc9b0cee75a2",
                        "acc": str(correct), "acc_norm": str(correct_norm), "items": str(len(items))})


if __name__ == "__main__":
    {"data": data, "scores": scores}[sys.argv[1]](*sys.argv[2:])
