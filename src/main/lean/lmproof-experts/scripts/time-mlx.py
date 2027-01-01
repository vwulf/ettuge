"""How fast MLX runs a model on this Mac, for comparison with `--gpu-run`: the same first tokens,
in pieces of 128, then the likeliest token each time.

    pip install mlx-lm==0.32.2
    python scripts/time-mlx.py .lake/olmoe-mlx4 128 100
"""

import sys
import time
from pathlib import Path

import mlx.core as mx
from mlx_lm.models.cache import make_prompt_cache
from mlx_lm.utils import load_model
from safetensors.numpy import load_file

path, prompt, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ids = mx.array(load_file("test/olmoe.safetensors")["ids"].astype("int32"))[:prompt]
model, _ = load_model(Path(path))
cache = make_prompt_cache(model)
t0 = time.time()
for i in range(0, prompt, 128):
    logits = model(ids[None, i : i + 128], cache=cache)
    mx.eval(logits)
token = mx.argmax(logits[0, -1])
mx.eval(token)
t1 = time.time()
text, times = [], []
for _ in range(count):
    times.append(time.time())
    text.append(token.item())
    token = mx.argmax(model(token[None, None], cache=cache)[0, -1])
t2 = time.time()
steady = (count - 10) / (t2 - times[10]) if count > 10 else 0
print(f"MLX: prompt {prompt} tokens {1000 * (t1 - t0):.0f} ms; {count} tokens {1000 * (t2 - t1):.0f} ms "
      f"({count / (t2 - t1):.1f} a second, {steady:.1f} after the first 10), peak {mx.get_peak_memory() / 1e9:.2f} GB; text starts {text[:8]}")
