import sys
from pathlib import Path
import numpy as np, mlx.core as mx
from mlx_lm.models.cache import make_prompt_cache
from mlx_lm.utils import load_model
from safetensors.numpy import load_file
f = load_file("test/olmoe-mlx4.safetensors")
want = np.array(f["logits"], dtype=np.float64); n = len(f["lse"]); cols = f["cols"].astype(int)
ids = mx.array(f["ids"].astype("int32"))[:n]
model, _ = load_model(Path(".lake/olmoe-mlx4"))
for parts in ([n], [n // 2] + [1] * (n - n // 2)):
    cache, at, out = make_prompt_cache(model), 0, []
    for k in parts:
        out.append(np.array(model(ids[None, at:at + k], cache=cache)[0].astype(mx.float32))); at += k
    l = np.concatenate(out).astype(np.float64); got = l[:, cols].reshape(-1)
    print("MLX from Python", len(parts), "pieces:", abs(got - want.reshape(-1)).max() / abs(want).max(), "same", int((l.argmax(1) == f["argmax"].astype(int)).sum()))
