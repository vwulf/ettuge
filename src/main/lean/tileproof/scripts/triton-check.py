"""Run tileproof's printed Triton kernels under Triton's CPU interpreter.

    TRITON_INTERPRET=1 python scripts/triton-check.py DIR [TOL]

DIR holds what `tileproof-check SEEDS DIR` wrote: kernels.py (the kernels,
printed from the Lean IR) and cases.json (each case's matrices, its launches,
and for each stage the Lean interpreter's result and ProofFormer's Flat
reference, every float as its 64 bits). For each case this replays the launches
on float64 buffers and compares every stage with both. Exits 1 if any differs
by more than TOL (default 1e-12).

No torch: the interpreter reads arguments through `data_ptr()` and a few
storage methods, which `Buffer` below provides over a numpy array.
"""

import importlib.util
import json
import os
import sys

import numpy as np


class _Float64:
    """What Triton's argument specialisation reads from `tensor.dtype`."""

    def __str__(self):
        return "torch.float64"

    __repr__ = __str__


class Buffer:
    """A contiguous float64 numpy array that Triton's interpreter accepts where
    it expects a torch tensor."""

    dtype = _Float64()
    device = "cpu"

    def __init__(self, arr):
        self.arr = np.ascontiguousarray(arr, dtype=np.float64)

    def data_ptr(self):
        return self.arr.ctypes.data

    # The interpreter copies each argument's storage to the host and back; for a
    # buffer already on the host both are the buffer itself.
    def untyped_storage(self):
        return self

    def cpu(self):
        return self

    def new_empty(self, *args, **kwargs):
        return Buffer(np.empty(0))

    def set_(self, storage, offset, size, stride):
        self.arr = storage.arr
        return self

    def storage_offset(self):
        return 0

    def size(self):
        return self.arr.shape

    def stride(self):
        return tuple(s // self.arr.itemsize for s in self.arr.strides)

    def copy_(self, other):
        if other.arr is not self.arr:
            self.arr[...] = other.arr
        return self


def floats(bits):
    return np.array(bits, dtype=np.uint64).view(np.float64)


def main():
    if os.environ.get("TRITON_INTERPRET") != "1":
        sys.exit("set TRITON_INTERPRET=1: these kernels run on Triton's CPU interpreter")
    out_dir = sys.argv[1]
    tol = float(sys.argv[2]) if len(sys.argv) > 2 else 1e-12

    spec = importlib.util.spec_from_file_location("kernels", os.path.join(out_dir, "kernels.py"))
    kernels = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(kernels)
    with open(os.path.join(out_dir, "cases.json")) as f:
        cases = json.load(f)["cases"]

    worst = {}
    failed = 0
    for case in cases:
        mats = {
            name: Buffer(floats(m["bits"]).reshape(m["rows"], m["cols"]))
            for name, m in case["mats"].items()
        }
        for launch in case["launches"]:
            args = []
            for a in launch["args"]:
                if "mat" in a:
                    args.append(mats[a["mat"]])
                elif "size" in a:
                    args.append(a["size"])
                else:
                    args.append(float(floats([a["scalar"]])[0]))
            getattr(kernels, launch["kernel"])[tuple(launch["grid"])](*args)
        for name, st in case["stages"].items():
            got = mats[name].arr.reshape(-1)
            for what in ("interp", "ref"):
                diff = float(np.max(np.abs(got - floats(st[what])), initial=0.0))
                if not np.isfinite(diff) or np.isnan(got).any():
                    diff = float("inf")
                suite = case.get("suite", "")
                key = (suite, name, what)
                worst[key] = max(worst.get(key, 0.0), diff)
                if diff > tol:
                    against = "Lean interpreter" if what == "interp" else "reference"
                    print(f"{suite}, {case['label']}: {name} vs {against} off by {diff:.3e}")
                    failed += 1

    print(f"triton-check: {len(cases)} cases under TRITON_INTERPRET=1")
    print("| Suite | Output | vs Lean interpreter | vs reference |")
    print("| --- | --- | --- | --- |")
    for (suite, name, what), diff in worst.items():
        if what == "interp":
            ref = worst.get((suite, name, "ref"), float("nan"))
            print(f"| {suite} | {name} | {diff:.1e} | {ref:.1e} |")
    if failed:
        print(f"{failed} comparisons over {tol:g}")
        sys.exit(1)
    print("  all agree")


if __name__ == "__main__":
    main()
