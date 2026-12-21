"""Write test/fixture.safetensors with the Python `safetensors` package, and the
values it holds to test/fixture.json, for `lmproof-st` to read back.

    python3 scripts/make-fixture.py            # write the fixture
    python3 scripts/make-fixture.py out/x.safetensors out/x.json
                                               # check a file Lean wrote

Run once by hand (pip install safetensors numpy ml_dtypes); CI runs Lean only.
Made with safetensors 0.8.0, numpy 2.5.3, ml_dtypes.
"""
import json, sys
import numpy as np
import ml_dtypes
from safetensors.numpy import save_file, load_file

def make():
    rng = np.random.default_rng(20261221)
    tensors = {
        "model.embed_tokens.weight": rng.standard_normal((5, 3)).astype(np.float32),
        "model.norm.weight": rng.standard_normal((3,)).astype(np.float64),
        "lm_head.weight": rng.standard_normal((2, 2, 2)).astype(ml_dtypes.bfloat16),
        "half": np.array([1.0, -2.0, 65504.0, 6e-8, 0.333], dtype=np.float16),
        "scalar": np.array(7.5, dtype=np.float32),
        "empty": np.zeros((0, 4), dtype=np.float32),
    }
    save_file(tensors, "test/fixture.safetensors", metadata={"made_by": "safetensors-python"})
    expected = {k: {"shape": list(v.shape), "values": v.astype(np.float64).ravel().tolist()}
                for k, v in tensors.items()}
    with open("test/fixture.json", "w") as f:
        json.dump(expected, f, indent=1)
        f.write("\n")

def bits_to_floats(xs):
    return np.array(xs, dtype=np.uint64).view(np.float64).tolist()

def check(st_path, json_path):
    """The JSON Lean writes holds Float64 bit patterns: Lean prints floats to six places."""
    got = load_file(st_path)
    want = json.load(open(json_path))
    for w in want.values():
        w["values"] = bits_to_floats(w["values"])
        w["source"] = bits_to_floats(w["source"])
    assert set(got) == set(want), (sorted(got), sorted(want))
    for k, w in want.items():
        g = got[k]
        assert list(g.shape) == w["shape"], (k, g.shape, w["shape"])
        assert g.astype(np.float64).ravel().tolist() == w["values"], k
        if w.get("dtype") == "BF16":  # Lean's rounding is torch's: Float32, then nearest even
            want_bf = np.array(w["source"], dtype=np.float32).astype(ml_dtypes.bfloat16)
            assert want_bf.astype(np.float64).tolist() == w["values"], k + " rounding"
    print(f"python safetensors reads {st_path}: {len(got)} tensors match")

if __name__ == "__main__":
    if len(sys.argv) == 3:
        check(sys.argv[1], sys.argv[2])
    else:
        make()
