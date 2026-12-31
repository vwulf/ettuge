"""Check the Lean driver against Triton's Python driver.

    python scripts/compile-compare.py DIR LEAN_PIPELINES [LIST]

DIR holds ttir/NAME.ttir (from `tileproof-check SEEDS DIR`) and lean-build/
(from `tileproof-compile DIR …`, which compiled them with no Python).
LEAN_PIPELINES is the output of `tileproof-compile --print-pipelines`. With LIST, the file given to
`tileproof-compile --list` (lines `NAME WARPS`), it compares those kernels.

This compiles every kernel again with triton 3.9.0's own Python driver, for the
same target and default options, running every stage in process: `make_ttir`
(which `triton.compile` skips for a `.ttir` file), `make_ttgir`, `make_llir`,
`make_ptx`, `make_cubin`. It checks that

1. the three MLIR pass pipelines Lean runs are the ones Triton's pass managers
   hold (`get_pipeline_str`), character for character;
2. each kernel's PTX from Lean is the PTX Triton writes, byte for byte;
3. each cubin is the same, byte for byte, and so are the metadata Triton
   records for a launch (name, warps, shared memory, scratch).

Exits 1 on any difference. Needs triton==3.9.0; no GPU.
"""

import difflib
import json
import os
import sys

from triton._C.libtriton import ir
from triton.backends.compiler import GPUTarget
from triton.compiler.compiler import make_backend

TARGET = GPUTarget("cuda", 80, 32)


def main():
    out_dir, lean_pipes = sys.argv[1], sys.argv[2]
    lean = dict(line.split(" ", 1) for line in open(lean_pipes).read().splitlines() if line)

    backend = make_backend(TARGET)
    cap = TARGET.arch

    captured = {}
    run = ir.pass_manager.run

    def capture(self, mod, name):
        captured.setdefault(name, self.get_pipeline_str())
        return run(self, mod, name)

    ir.pass_manager.run = capture

    # Each kernel's name, the name Lean compiled it under, and Triton's options.
    if len(sys.argv) > 3:
        jobs = [(n, f"{n}@w{w}", {"num_warps": int(w)}) for n, w in map(str.split, open(sys.argv[3]))]
    else:
        jobs = [(f[:-5], f[:-5], {}) for f in sorted(os.listdir(os.path.join(out_dir, "ttir"))) if f.endswith(".ttir")]
    failed = 0
    print(f"compile-compare: {len(jobs)} kernels, Lean driver vs triton's Python driver, sm{cap}")
    print("| Kernel | PTX | cubin | metadata |")
    print("| --- | --- | --- | --- |")
    for kernel, name, chosen in jobs:
        options = backend.parse_options(chosen)
        src = os.path.join(out_dir, "ttir", kernel + ".ttir")
        context = ir.context()
        ir.load_dialects(context)
        backend.load_dialects(context)
        mod = ir.parse_mlir_module(src, context)
        mod.context = context
        md = {}
        backend.make_ttir(mod, md, options, cap)
        backend.make_ttgir(mod, md, options, cap)
        llir = backend.make_llir(mod, md, options, cap)
        ptx = backend.make_ptx(llir, md, options, cap)
        cubin = backend.make_cubin(ptx, md, options, cap)

        lb = os.path.join(out_dir, "lean-build")
        with open(os.path.join(lb, name + ".ptx")) as f:
            lean_ptx = f.read()
        with open(os.path.join(lb, name + ".cubin"), "rb") as f:
            lean_cubin = f.read()
        with open(os.path.join(lb, name + ".json")) as f:
            lean_md = json.load(f)
        want_md = {k: md[k] for k in ("name", "num_warps", "shared", "global_scratch_size",
                                      "global_scratch_align")}
        same = (lean_ptx == ptx, lean_cubin == cubin, lean_md == want_md)
        print(f"| {name} | {'same' if same[0] else 'DIFFERS'} | {'same' if same[1] else 'DIFFERS'} "
              f"| {'same' if same[2] else f'DIFFERS: {lean_md} vs {want_md}'} |")
        if not all(same):
            failed += 1
            with open(os.path.join(lb, name + ".python.ptx"), "w") as f:
                f.write(ptx)
            if not same[0]:
                diff = difflib.unified_diff(lean_ptx.splitlines(), ptx.splitlines(),
                                            "lean.ptx", "python.ptx", lineterm="", n=2)
                print("\n".join(list(diff)[:80]))

    # The pipelines Lean prints are the ones for the default number of warps.
    for stage in ("make_ttir", "make_ttgir", "make_llir") if len(sys.argv) == 3 else ():
        if lean.get(stage) != captured.get(stage):
            print(f"{stage}: the Lean pipeline differs from Triton's:\n  lean:   {lean.get(stage)}\n"
                  f"  triton: {captured.get(stage)}")
            failed += 1
        else:
            print(f"{stage}: same pipeline")
    if failed:
        print(f"{failed} differences")
        sys.exit(1)
    print("  all the same")


if __name__ == "__main__":
    main()
