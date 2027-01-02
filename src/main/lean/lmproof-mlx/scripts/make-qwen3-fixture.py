"""Writes test/qwen3-logits.safetensors: MLX's own Qwen3 (mlx_lm) in float32 on a CPU, on the 4-bit 0.6B model of
fetch-qwen3.sh. Needs `pip install "mlx[cpu]" mlx-lm`."""
import mlx.core as mx
from mlx_lm import load
from mlx_lm.models.cache import make_prompt_cache

mx.set_default_device(mx.cpu)
model, tok = load(".lake/qwen3/0.6B")
model.set_dtype(mx.float32)
text = ("<|im_start|>system\nYou agree on things.<|im_end|>\n<|im_start|>user\nName 3 fruits; it's 12:45, DON'T wait!\n\n"
        "OK?  (x+1)<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")
ids = tok.encode(text)
cache = make_prompt_cache(model)
logits = model(mx.array([ids]), cache=cache)[0]
cols = list(range(0, logits.shape[1], 1187))
out = list(ids)
row = logits[-1]
for _ in range(8):
    out.append(mx.argmax(row).item())
    row = model(mx.array([[out[-1]]]), cache=cache)[0, -1]
f = lambda x: mx.array(x).astype(mx.float32)
mx.save_safetensors("test/qwen3-logits.safetensors", {
    "text": f(list(text.encode())), "ids": f(ids), "cols": f(cols), "logits": logits[:, mx.array(cols)], "greedy": f(out)}, metadata={"format": "mlx"})
