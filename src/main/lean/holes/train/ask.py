#!/usr/bin/env python3
"""Ask a model for answers to one or more batches, on the GPU with vLLM.

  ask.py --model DIR --root CUT --batch NAME:PART:VIEW:TRIES ... --out answers.jsonl.gz

PART is `scored` or `practice`. With `--greedy` parts the first try is the most likely answer, as
in `complete.py`; the others are sampled. `--engine transformers` is for a trial on a machine
without a GPU.
"""
import argparse, json, pathlib, time
from plan import Shower, add_practice_options, practice, read, scored, trim, write

# Lines at column 0 are never part of an answer, so the model can stop there.
STOPS = ["\ntheorem ", "\nlemma ", "\n/--", "\nend ", "\nprivate ", "\n@["]


def limit(p):
    return 64 if p["cut"] == "step" else 192


class Vllm:
    def __init__(self, model, longest):
        from vllm import LLM
        # Merged weights are served in fp16: bf16 can round a small update away.
        self.llm = LLM(model=model, dtype="float16", max_model_len=longest, language_model_only=True,
                       enable_prefix_caching=True, prefix_match_unit=16, gpu_memory_utilization=0.9,
                       generation_config="vllm")
        self.tok = self.llm.get_tokenizer()

    def __call__(self, jobs):
        """jobs: (tokens, most new tokens, temperature, seed, how many)"""
        from vllm import SamplingParams, TokensPrompt
        outs = self.llm.generate(
            [TokensPrompt(prompt_token_ids=t) for t, *_ in jobs],
            [SamplingParams(n=n, max_tokens=m, temperature=temp, seed=seed, stop=STOPS) for _, m, temp, seed, n in jobs])
        made = sum(len(c.token_ids) for o in outs for c in o.outputs)
        return [[c.text for c in o.outputs] for o in outs], made


class Transformers:
    def __init__(self, model, longest):
        import torch, transformers
        self.torch = torch
        self.tok = transformers.AutoTokenizer.from_pretrained(model)
        self.model = transformers.AutoModelForImageTextToText.from_pretrained(model, dtype=torch.bfloat16)

    def __call__(self, jobs):
        outs, made = [], 0
        for tokens, m, temp, seed, n in jobs:
            self.torch.manual_seed(seed)
            sampling = dict(do_sample=True, temperature=temp, num_return_sequences=n) if temp else dict(do_sample=False)
            ids = self.torch.tensor([tokens])
            got = self.model.generate(input_ids=ids, attention_mask=self.torch.ones_like(ids), max_new_tokens=m, stop_strings=STOPS, tokenizer=self.tok,
                                      pad_token_id=self.tok.eos_token_id, **sampling)[:, len(tokens):]
            made += got.numel()
            outs.append([self.tok.decode(g, skip_special_tokens=True) for g in got])
        return outs, made


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--model", required=True)
    a.add_argument("--name", required=True, help="what the answers are signed with")
    a.add_argument("--problems", required=True)
    a.add_argument("--found", required=True)
    a.add_argument("--root", required=True)
    a.add_argument("--batch", action="append", required=True, metavar="PART:VIEW:TRIES")
    a.add_argument("--per-theorem", type=int, default=3)
    a.add_argument("--round", type=int, default=0, help="a new round of practice takes new problems and new tries")
    a.add_argument("--chars", type=int, default=24000)
    a.add_argument("--only", type=int, default=10**9, help="the first so many problems of each part")
    a.add_argument("--longest", type=int, default=24576)
    add_practice_options(a)
    a.add_argument("--engine", choices=["vllm", "transformers"], default="vllm")
    a.add_argument("--out", required=True)
    a = a.parse_args()
    problems, shower = read(a.problems), Shower(a.root, read(a.found), a.chars)
    parts = {"scored": scored(problems), "practice": practice(problems, a.per_theorem, a.round, a.practice and read(a.practice), a.most)}
    started = time.time()
    engine = {"vllm": Vllm, "transformers": Transformers}[a.engine](a.model, a.longest)
    loaded = time.time()
    # vLLM gives the k-th try the seed plus k, so the rounds' seeds have to be far apart to give new tries.
    seed = 1 + 1000 * a.round
    jobs, whose, seen = [], [], 0
    for b in a.batch:
        part, view, tries = b.split(":")
        for p in sorted(parts[part][: a.only], key=lambda p: (p["pkg"], p["file"], p["cmdStart"])):
            shown = shower.show(p, view)
            tokens = engine.tok(shown, add_special_tokens=False)["input_ids"]
            # Too long for the model ends the run here: a silent zero would look like a wrong answer.
            if len(tokens) + limit(p) > a.longest:
                raise SystemExit(f"{p['id']}: {len(tokens)} tokens, more than --longest allows")
            seen += len(tokens)
            n, first = int(tries), 0
            if part == "scored":
                jobs.append((tokens, limit(p), 0.0, 0, 1)); whose.append((p, shown, part, view, 0)); first = 1
            if n > first:
                jobs.append((tokens, limit(p), 0.7 if part == "scored" else 0.8, seed, n - first))
                whose.append((p, shown, part, view, first))
    outs, made = engine(jobs)
    rows = [{"id": p["id"], "by_": f"{a.name}/{part}/{view}#{first + k}", "answer": trim(p, shown, text)[0]}
            for (p, shown, part, view, first), texts in zip(whose, outs) for k, text in enumerate(texts)]
    write(a.out, rows)
    print(json.dumps({"step": "ask", "name": a.name, "answers": len(rows), "prompts": len(jobs), "prompt_tokens": seen,
                      "new_tokens": made, "load_s": round(loaded - started, 1), "write_s": round(time.time() - loaded, 1)}))


if __name__ == "__main__":
    main()
