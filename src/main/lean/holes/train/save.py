#!/usr/bin/env python3
"""Copy the trained adapters from a folder laid out like the Runpod volume to a private Hugging Face repository.

  save.py prepare VOLUME_DIR OUT     lay out the files, and check that the weights are whole
  save.py upload OUT NAME            needs HF_TOKEN; refuses a public repository
  save.py check OUT NAME             downloads everything again and compares it

The logs of this repository's workflows are public, so the account's name is not printed.
"""
import hashlib, json, pathlib, shutil, sys, tempfile

BASE, REV = "Qwen/Qwen3.5-4B-Base", "1001bb4d826a52d1f399e183466143f4da7b741b"
ROUNDS = [("first", "own"), ("first", "removed"), ("second", "own"), ("third", "own")]


def sha(f):
    with open(f, "rb") as h:
        return hashlib.file_digest(h, "sha256").hexdigest()


def sums(out):
    return {str(f.relative_to(out)): sha(f) for f in sorted(out.rglob("*")) if f.is_file() and f.name not in ("SHA256SUMS", "README.md")}


def prepare(volume, out):
    import numpy as np
    from safetensors import safe_open
    for run, arm in ROUNDS:
        src, dst = volume / run, out / f"{run}-{arm}"
        dst.mkdir(parents=True)
        for a, b in {f"{arm}.adapter/adapter_model.safetensors": "adapter_model.safetensors",
                     f"{arm}.adapter/adapter_config.json": "adapter_config.json",
                     f"{arm}.examples.jsonl.gz": "examples.jsonl.gz", f"logs/learn-{arm}.log": "learn.log",
                     "times.jsonl": "times.jsonl",
                     "outbox/before.jsonl.gz": "before.jsonl.gz", "inbox/before.jsonl.gz": "before-verdicts.jsonl.gz",
                     f"outbox/after-{arm}.jsonl.gz": "after.jsonl.gz", f"inbox/after-{arm}.jsonl.gz": "after-verdicts.jsonl.gz"}.items():
            shutil.copyfile(src / a, dst / b)
        config = json.loads((dst / "adapter_config.json").read_text())
        print(run, arm, "was trained on", config["base_model_name_or_path"], "rank", config["r"], "alpha", config["lora_alpha"])
        # A first round goes on the public model. A later one does not, and keeps the path it had on
        # the GPU machine: loading it alone then fails, and does not quietly give the wrong model.
        if run == "first":
            config["base_model_name_or_path"], config["revision"] = BASE, REV
            (dst / "adapter_config.json").write_text(json.dumps(config, indent=2) + "\n")
        with safe_open(dst / "adapter_model.safetensors", "np") as w:
            names = list(w.keys())
            bad = [n for n in names if not np.isfinite(w.get_tensor(n)).all()]
            zero = [n for n in names if not w.get_tensor(n).any()]
            types = {w.get_slice(n).get_dtype() for n in names}
        assert names and not bad, bad[:5]
        print(f"  {len(names)} tensors of {types}, all finite, {len(zero)} all zero")
        print("  " + (dst / "learn.log").read_text().strip().splitlines()[-1])
    shutil.copyfile(pathlib.Path(__file__).with_name("weights.md"), out / "README.md")
    got = sums(out)
    (out / "SHA256SUMS").write_text("".join(f"{h}  {f}\n" for f, h in got.items()))
    print(len(got), "files")


def repo(name):
    import os
    from huggingface_hub import HfApi
    api = HfApi(token=os.environ["HF_TOKEN"])
    user = api.whoami()["name"]
    print(f"::add-mask::{user}", flush=True)
    return api, f"{user}/{name}"


def upload(out, name):
    api, r = repo(name)
    api.create_repo(r, private=True, exist_ok=True)
    assert api.repo_info(r).private, "the repository is public"
    card = (out / "README.md").read_text().replace("THIS_REPO", r)
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d) / "up"
        shutil.copytree(out, d, copy_function=lambda a, b: pathlib.Path(b).hardlink_to(a))
        (d / "README.md").unlink()
        (d / "README.md").write_text(card)
        api.upload_folder(repo_id=r, folder_path=str(d), commit_message="LoRA weights of three rounds on Lean proofs")
    print("uploaded")


def check(out, name):
    api, r = repo(name)
    info = api.repo_info(r)
    assert info.private
    with tempfile.TemporaryDirectory() as d:
        api.snapshot_download(r, revision=info.sha, local_dir=d)
        back = pathlib.Path(d)
        want = dict(reversed(l.split("  ")) for l in (out / "SHA256SUMS").read_text().splitlines())
        for f, h in want.items():
            assert sha(back / f) == h, f"{f} differs"
        assert (back / "SHA256SUMS").read_bytes() == (out / "SHA256SUMS").read_bytes()
        assert r in (back / "README.md").read_text()
    print(f"{len(want)} files downloaded again, all the same; private; revision {info.sha}")


if __name__ == "__main__":
    step, folder, last = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3]
    if step == "prepare":
        prepare(folder, pathlib.Path(last))
    else:
        {"upload": upload, "check": check}[step](folder, last)
