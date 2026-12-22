"""Record what Hugging Face's MambaForCausalLM computes for Mamba-130M
(state-spaces/mamba-130m-hf, Apache 2.0) on a short prompt, for Lean to
match. Run by hand after scripts/fetch-mamba130m.sh:

    python3 -I scripts/make-mamba-fixtures.py   # test/mamba130m.safetensors

Records, in float64: the prompt's ids (from Hugging Face's tokenizer), the
logits at a fixed set of vocabulary entries (the first 256 and every
position's top 20), every position's log-sum-exp, and 8 greedy tokens.

Hugging Face's Mamba casts to float32 even when loaded in float64: the slow
path's scan calls `.float()`, RMSNorm computes in float32, and
`residual_in_fp32` keeps the residual in float32. For a true float64 run this
script makes `.float()` keep float64 tensors as they are while the model
runs, patches RMSNorm to stay in the input's dtype, and turns
`residual_in_fp32` off (it changes nothing in float64).

Made with transformers 5.27.1, torch 2.16.0.
"""
import contextlib

import numpy as np
import torch
from safetensors.numpy import save_file
from transformers import AutoTokenizer, MambaForCausalLM
from transformers.models.mamba import modeling_mamba

DIR = ".lake/mamba130m"
PROMPT = "The Lean theorem prover is"


def rmsnorm_f64(self, x):
    v = x.pow(2).mean(-1, keepdim=True)
    return self.weight * (x * torch.rsqrt(v + self.variance_epsilon))


@contextlib.contextmanager
def keep_f64():
    orig = torch.Tensor.float
    torch.Tensor.float = lambda self, *a, **k: self if self.dtype == torch.float64 else orig(self, *a, **k)
    try:
        yield
    finally:
        torch.Tensor.float = orig


def main():
    modeling_mamba.MambaRMSNorm.forward = rmsnorm_f64
    tok = AutoTokenizer.from_pretrained(DIR)
    model = MambaForCausalLM.from_pretrained(DIR, dtype=torch.float64, residual_in_fp32=False).eval()
    ids = torch.tensor([tok(PROMPT)["input_ids"]])
    with torch.no_grad(), keep_f64():
        l = model(ids, use_cache=False).logits[0]
        gen = model.generate(ids, max_new_tokens=8, do_sample=False)[0, ids.shape[1]:]
    assert l.dtype == torch.float64
    cols = sorted(set(range(256)) | set(torch.topk(l, 20, dim=-1).indices.flatten().tolist()))
    res = {
        "ids": ids[0].numpy().astype(np.float64),
        "cols": np.array(cols, dtype=np.float64),
        "logits": l[:, cols].numpy(),
        "lse": torch.logsumexp(l, -1).numpy(),
        "greedy": gen.numpy().astype(np.float64),
    }
    print("ids", ids[0].tolist(), "| greedy", repr(tok.decode(gen)))
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/mamba130m.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "1e76775f628fbf1350fbe4dbb3d971ba64af25a1"})


if __name__ == "__main__":
    main()
