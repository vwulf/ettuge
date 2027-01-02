#!/usr/bin/env python3
"""Ask a model one test set, with vLLM on a GPU, or a llama.cpp server for a trial.

  ask.py --model DIR --name NAME --set minif2f|holes --how continue|chat --first K --tries N --out FILE

Writes the raw text of every answer, with its length, so that reading them can be redone without the GPU.
"""
import argparse, json, pathlib, sys, time, urllib.request
from forms import HERE, STOPS, Holes, MiniF2F
from plan import write


def vllm(a, jobs, sampling):
    from vllm import LLM, SamplingParams, TokensPrompt
    llm = LLM(model=a.model, dtype=a.dtype, max_model_len=32768, enable_prefix_caching=True, generation_config="vllm",
              gpu_memory_utilization=0.92, max_num_seqs=64 if a.how == "chat" else 256, **({"language_model_only": True} if a.how == "continue" else {}))
    tok = llm.get_tokenizer()
    ids = [tok.apply_chat_template([{"role": "user", "content": q}], tokenize=True, add_generation_prompt=True, return_dict=False)
           if a.how == "chat" else tok(q, add_special_tokens=False)["input_ids"] for q, _ in jobs]
    for i, (_, m) in zip(ids, jobs):
        if len(i) + min(m, 1024) > 32768:
            raise SystemExit(f"a question of {len(i)} tokens is too long")
    if a.stop_loops:
        from vllm.sampling_params import RepetitionDetectionParams
        sampling = {**sampling, "repetition_detection": RepetitionDetectionParams(max_pattern_size=60, min_pattern_size=1, min_count=20)}
    started = time.time()
    outs = llm.generate([TokensPrompt(prompt_token_ids=i) for i in ids],
                        [SamplingParams(n=a.tries, max_tokens=min(m, 32768 - len(i)), **sampling) for i, (_, m) in zip(ids, jobs)])
    return [[(c.text, len(c.token_ids), c.finish_reason) for c in o.outputs] for o in outs], time.time() - started


def server(a, jobs, sampling):
    started, outs = time.time(), []
    for q, m in jobs:
        outs.append([])
        for k in range(a.tries):
            body = {**sampling, "max_tokens": min(m, a.most_tokens), "seed": sampling["seed"] + k}
            chat = a.how == "chat"
            body |= {"messages": [{"role": "user", "content": q}]} if chat else {"prompt": q}
            r = urllib.request.Request(a.server + ("/v1/chat/completions" if chat else "/v1/completions"), json.dumps(body).encode(),
                                       {"Content-Type": "application/json"})
            r = json.load(urllib.request.urlopen(r, timeout=20000)); c = r["choices"][0]
            outs[-1].append((c["message"]["content"] if chat else c["text"], r["usage"]["completion_tokens"], c["finish_reason"]))
    return outs, time.time() - started


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--model")
    a.add_argument("--name", required=True)
    a.add_argument("--set", choices=["minif2f", "holes"], required=True)
    a.add_argument("--how", choices=["continue", "chat"], required=True)
    a.add_argument("--first", type=int, default=0)
    a.add_argument("--tries", type=int, default=8)
    a.add_argument("--root", help="the packages at the commit the holes were cut from")
    a.add_argument("--dtype", default="float16")
    a.add_argument("--stop-loops", action="store_true", help="end an answer that repeats up to 60 tokens 20 times over")
    a.add_argument("--server", help="a llama.cpp server, for a trial")
    a.add_argument("--only", type=int, default=10**9)
    a.add_argument("--most-tokens", type=int, default=30000, help="with --server")
    a.add_argument("--out", required=True)
    a = a.parse_args()
    data = HERE.parent / "data"
    s = MiniF2F(data / "minif2f.jsonl.gz") if a.set == "minif2f" else Holes(data / "problems.jsonl.gz", a.root)
    ps = s.problems[: a.only]
    if a.set == "holes":  # Neighbours in a file share most of their question, which vLLM then reads once.
        ps = sorted(ps, key=lambda p: (p["pkg"], p["file"], p["cmdStart"]))
    jobs = [(s.ask(p, a.how), s.limit(p, a.how)) for p in ps]
    # vLLM gives try k the seed plus k.
    sampling = {"seed": 1 + a.first}
    sampling |= {"temperature": 0.6, "top_p": 0.95, "top_k": 20} if a.how == "chat" else {"temperature": 0.7, "stop": STOPS}
    outs, secs = (server if a.server else vllm)(a, jobs, sampling)
    rows = [{"key": s.key(p), "set": a.set, "how": a.how, "name": a.name, "try": a.first + k, "text": t, "tokens": n, "why": w}
            for p, o in zip(ps, outs) for k, (t, n, w) in enumerate(o)]
    pathlib.Path(a.out).parent.mkdir(parents=True, exist_ok=True)
    write(a.out, rows)
    n = sum(r["tokens"] for r in rows)
    print(json.dumps({"step": "ask", "name": a.name, "set": a.set, "how": a.how, "first": a.first, "answers": len(rows), "new_tokens": n,
                      "mean": round(n / len(rows)), "cut_off": sum(r["why"] == "length" for r in rows), "seconds": round(secs), "per_second": round(n / secs)}))


if __name__ == "__main__":
    main()
