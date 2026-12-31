#!/usr/bin/env python3
"""Fine-tune a LoRA on examples, and merge it into the model for the next round.

  learn.py --model DIR --examples e.jsonl.gz --adapter OUT_ADAPTER --merged OUT_MODEL

Only the proof counts in the loss, not the file shown before it. The layers and the learning
rate follow BertilBraun/LLM-Search-Lean-Proofs (arXiv 2612.08936), which trained this model on Lean.
"""
import argparse, json, math, pathlib, random, shutil, time
import peft, torch, transformers
from plan import read

LAYERS = "q_proj k_proj v_proj o_proj in_proj_qkv in_proj_z in_proj_a in_proj_b out_proj gate_proj up_proj down_proj".split()
# The vision tower has layers of the same names, and is not used here.
TARGETS = rf"(?!.*\bvisual\b).*\.({'|'.join(LAYERS)})"


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--model", required=True)
    a.add_argument("--examples", required=True)
    a.add_argument("--adapter", required=True)
    a.add_argument("--merged", required=True)
    a.add_argument("--rank", type=int, default=64)
    a.add_argument("--lr", type=float, default=5e-5)
    a.add_argument("--epochs", type=int, default=2)
    a.add_argument("--batch", type=int, default=8, help="examples in one step")
    a.add_argument("--checkpoint-every", type=int, default=20)
    a.add_argument("--seed", type=int, default=0)
    a = a.parse_args()
    started, device = time.time(), "cuda" if torch.cuda.is_available() else "cpu"
    torch.manual_seed(a.seed)
    tok = transformers.AutoTokenizer.from_pretrained(a.model)
    rows = []
    for e in read(a.examples):
        shown, proof = (tok(e[k], add_special_tokens=False)["input_ids"] for k in ("prompt", "completion"))
        rows.append((shown, proof))
    model = transformers.AutoModelForImageTextToText.from_pretrained(a.model, dtype=torch.bfloat16).to(device)
    model.config.use_cache = False
    model.gradient_checkpointing_enable(gradient_checkpointing_kwargs={"use_reentrant": False})
    model = peft.get_peft_model(model, peft.LoraConfig(r=a.rank, lora_alpha=a.rank, lora_dropout=0.0, target_modules=TARGETS))
    model.train()
    weights = [w for w in model.parameters() if w.requires_grad]
    opt = torch.optim.AdamW(weights, lr=a.lr, weight_decay=0.0)
    steps = a.epochs * math.ceil(len(rows) / a.batch)
    warm = max(1, round(0.03 * steps))
    rate = lambda s: min(1.0, (s + 1) / warm) * (0.1 + 0.9 * 0.5 * (1 + math.cos(math.pi * min(1.0, s / steps))))
    sched = torch.optim.lr_scheduler.LambdaLR(opt, rate)
    rng, step, tokens, losses = random.Random(a.seed), 0, 0, []
    for epoch in range(a.epochs):
        order = rng.sample(range(len(rows)), len(rows))
        for i in range(0, len(order), a.batch):
            some = [rows[k] for k in order[i : i + a.batch]]
            count, total = sum(len(proof) for _, proof in some), 0.0
            for shown, proof in some:
                ids = torch.tensor([shown + proof], device=device)
                with torch.autocast(device, dtype=torch.bfloat16):
                    # Scores are worked out only where the proof is: the vocabulary has 248,320 words.
                    out = model(input_ids=ids, attention_mask=torch.ones_like(ids), logits_to_keep=len(proof) + 1).logits[0, :-1]
                loss = torch.nn.functional.cross_entropy(out.float(), ids[0, -len(proof):], reduction="sum") / count
                loss.backward()
                total += loss.item()
                tokens += ids.numel()
            if not math.isfinite(total):
                raise SystemExit(f"step {step}: the loss is {total}")
            torch.nn.utils.clip_grad_norm_(weights, 1.0)
            opt.step(); sched.step(); opt.zero_grad(set_to_none=True)
            step += 1
            losses.append(total)
            print(f"epoch {epoch} step {step}/{steps} loss {total:.4f} {time.time() - started:.0f}s", flush=True)
            if step % a.checkpoint_every == 0:
                model.save_pretrained(a.adapter + ".partial")
    model.save_pretrained(a.adapter)
    trained = time.time()
    del model, opt
    if device == "cuda":
        torch.cuda.empty_cache()
    # Merged in fp32 and rounded once, to fp16.
    base = transformers.AutoModelForImageTextToText.from_pretrained(a.model, dtype=torch.float32)
    merged = peft.PeftModel.from_pretrained(base, a.adapter, torch_device="cpu").merge_and_unload().to(torch.float16)
    merged.config.dtype = torch.float16
    # Under another name until it is whole: half a model must not look like one.
    part = pathlib.Path(a.merged + ".part")
    merged.save_pretrained(part)
    for f in pathlib.Path(a.model).iterdir():
        if f.is_file() and ".safetensors" not in f.name and not (part / f.name).exists():
            shutil.copyfile(f, part / f.name)
    part.rename(a.merged)
    k = max(1, min(5, len(losses) // 2))
    print(json.dumps({"step": "learn", "examples": len(rows), "steps": step, "tokens": tokens, "train_s": round(trained - started, 1),
                      "merge_s": round(time.time() - trained, 1), "loss_first": round(sum(losses[:k]) / k, 4),
                      "loss_last": round(sum(losses[-k:]) / k, 4),
                      "gpu_gb": round(torch.cuda.max_memory_allocated() / 1e9, 1) if device == "cuda" else None}))


if __name__ == "__main__":
    main()
