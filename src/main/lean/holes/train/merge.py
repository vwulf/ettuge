#!/usr/bin/env python3
"""Merge adapters into a model, one after the other, for vLLM or for the next round.

  merge.py --model DIR --out OUT_MODEL ADAPTER ...
"""
import argparse, json, pathlib, shutil, time
import peft, torch, transformers


def merge(model, adapters, out):
    # Merged in fp32 and rounded once, to fp16.
    merged = transformers.AutoModelForImageTextToText.from_pretrained(model, dtype=torch.float32)
    for a in adapters:
        merged = peft.PeftModel.from_pretrained(merged, a, torch_device="cpu").merge_and_unload()
    merged = merged.to(torch.float16)
    merged.config.dtype = torch.float16
    # Under another name until it is whole: half a model must not look like one.
    part = pathlib.Path(str(out) + ".part")
    merged.save_pretrained(part)
    for f in pathlib.Path(model).iterdir():
        if f.is_file() and ".safetensors" not in f.name and not (part / f.name).exists():
            shutil.copyfile(f, part / f.name)
    part.rename(out)


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("--model", required=True)
    a.add_argument("--out", required=True)
    a.add_argument("adapters", nargs="+")
    a = a.parse_args()
    started = time.time()
    merge(a.model, a.adapters, a.out)
    print(json.dumps({"step": "merge", "adapters": a.adapters, "merge_s": round(time.time() - started, 1)}))
