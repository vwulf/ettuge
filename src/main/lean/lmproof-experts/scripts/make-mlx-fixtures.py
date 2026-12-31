"""Record the groups that MLX itself makes: test/mlx.safetensors.

    python scripts/make-mlx-fixtures.py     (mlx or mlx-cpu, numpy, safetensors)

Matrices of 6 rows and 128 columns, with some groups that are special: all zeros, all equal,
only positive, only negative, one large weight.
"""
import mlx.core as mx
import numpy as np
from pathlib import Path
from safetensors.numpy import save_file

rng = np.random.default_rng(0)
x = (rng.standard_normal((6, 128)) * np.float32(0.05)).astype(np.float32)
x[0, :64] = 0
x[1, 64:] = -0.25
x[2, :64] = np.abs(x[2, :64]) + 1
x[3, 64:] = -np.abs(x[3, 64:])
x[4, 7] = 3
out = {}
for name, dtype in [("f32", mx.float32), ("bf16", mx.bfloat16)]:
    w = mx.array(x).astype(dtype)
    out[f"{name}.input"] = np.array(w.astype(mx.float32))
    for bits in (2, 4, 8):
        for size in (32, 64):
            q, s, b = mx.quantize(w, group_size=size, bits=bits)
            assert s.dtype == dtype
            p = f"{name}.{bits}.{size}."
            out[p + "weight"], out[p + "scales"], out[p + "biases"] = (
                np.array(q), np.array(s.astype(mx.float32)), np.array(b.astype(mx.float32)))
save_file(out, Path(__file__).resolve().parent.parent / "test" / "mlx.safetensors", metadata={"mlx": mx.__version__})
