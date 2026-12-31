"""Compile what `tileproof-cuda print DIR` listed, with Triton's own driver.

    python scripts/cuda-cubins.py DIR [--hand-only] [--only REGEX]

Writes DIR/cubin/NAME@wW.{cubin,json} for each line `NAME W` of DIR/compile.txt
(tileproof's printed TTIR; `tileproof-compile DIR --list DIR/compile.txt` makes
the same bytes with no Python), and DIR/hand/NAME{_hand,_nomask}@wW.{cubin,json}
for each line of DIR/hand.txt: the kernels of cuda_hand.py at the same block
sizes, with the promise Triton's launcher infers for aligned arguments.

`--only` compiles just the kernels whose name matches, to try something out.

Everything is for sm_80 (an A100), which later sm_8x GPUs run too. Needs
triton==3.9.0; no GPU, no torch.
"""

import json
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor

# Read when triton is imported: fused multiply-adds, as the Lean driver compiles.
os.environ.setdefault("TRITON_DEFAULT_FP_FUSION", "1")

from triton._C.libtriton import ir
from triton.backends.compiler import GPUTarget
from triton.compiler.code_generator import ast_to_ttir
from triton.compiler.compiler import ASTSource, make_backend

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cuda_hand import KERNELS  # noqa: E402

TARGET = GPUTarget("cuda", 80, 32)
META = ("name", "num_warps", "shared", "global_scratch_size", "global_scratch_align")


def finish(backend, module, warps, stem):
    """Every stage in process, from Triton IR on, and the files of a launch."""
    options = backend.parse_options({"num_warps": warps})
    md = {}
    cap = TARGET.arch
    backend.make_ttir(module, md, options, cap)
    backend.make_ttgir(module, md, options, cap)
    llir = backend.make_llir(module, md, options, cap)
    ptx = backend.make_ptx(llir, md, options, cap)
    cubin = backend.make_cubin(ptx, md, options, cap)
    with open(stem + ".ptx", "w") as f:
        f.write(ptx)
    with open(stem + ".cubin", "wb") as f:
        f.write(cubin)
    with open(stem + ".json", "w") as f:
        json.dump({k: md[k] for k in META}, f)


def ours(out_dir, name, warps):
    backend = make_backend(TARGET)
    context = ir.context()
    ir.load_dialects(context)
    backend.load_dialects(context)
    module = ir.parse_mlir_module(os.path.join(out_dir, "ttir", name + ".ttir"), context)
    module.context = context
    finish(backend, module, warps, os.path.join(out_dir, "cubin", f"{name}@w{warps}"))


def hand(out_dir, family, base, ty, warps, blocks, masks):
    tf32 = ty == "tf32"
    ty = "f64" if ty == "f64" else "f32"
    fn, mats, sizes, floats, consts = KERNELS[family]
    # attentionRes's head widths are one block each, read from the name.
    values = [int(x) for x in base.split("_")[1].split("x")]
    assert values[: len(blocks)] == blocks and len(values) == len(consts), base
    names = fn.arg_names
    signature = {n: "*" + ty.replace("f", "fp") for n in names[:mats]}
    signature.update({n: "i32" for n in sizes})
    signature.update({n: ty.replace("f", "fp") for n in floats})
    for n in names[mats + len(sizes) + len(floats):]:
        signature[n] = "constexpr"
    # What the launcher infers when every pointer and size is a multiple of 16.
    attrs = {(i,): [("tt.divisibility", 16)] for i in range(mats + len(sizes))}
    src = ASTSource(fn, signature, {**dict(zip(consts, values)), "MASKS": masks, "TF32": tf32}, attrs)
    backend = make_backend(TARGET)
    context = ir.context()
    ir.load_dialects(context)
    backend.load_dialects(context)
    options = backend.parse_options({"num_warps": warps})
    module = src.make_ir(TARGET, options, backend.get_codegen_implementation(options),
                         backend.get_module_map(), context)
    name = base + ("_f32" if ty == "f32" else "") + ("_tf32" if tf32 else "") + ("_hand" if masks else "_nomask")
    # The entry point gets the file's name, as tileproof's have.
    text = str(module).replace(f"@{family}(", f"@{name}(", 1)
    module = ir.parse_mlir_module(write(os.path.join(out_dir, "hand", f"{name}@w{warps}.ttir"), text), context)
    module.context = context
    finish(backend, module, warps, os.path.join(out_dir, "hand", f"{name}@w{warps}"))


def write(path, text):
    with open(path, "w") as f:
        f.write(text)
    return path


def job(j):
    kind, args = j
    try:
        (ours if kind == "ours" else hand)(*args)
        return None
    except Exception as e:  # one failure must not hide the others
        return f"{kind} {args[1:]}: {type(e).__name__}: {e}"


def main():
    out_dir = sys.argv[1]
    jobs = []
    if "--hand-only" not in sys.argv:
        for line in open(os.path.join(out_dir, "compile.txt")):
            name, warps = line.split()
            jobs.append(("ours", (out_dir, name, int(warps))))
    for line in open(os.path.join(out_dir, "hand.txt")):
        family, base, ty, warps, *blocks = line.split()
        for masks in (True, False):
            jobs.append(("hand", (out_dir, family, base, ty, int(warps), [int(b) for b in blocks], masks)))
    if "--only" in sys.argv:
        only = re.compile(sys.argv[sys.argv.index("--only") + 1])
        jobs = [j for j in jobs if only.search(j[1][1] if j[0] == "ours" else j[1][2])]
    for d in ("cubin", "hand"):
        os.makedirs(os.path.join(out_dir, d), exist_ok=True)
    with ProcessPoolExecutor() as pool:
        errors = [e for e in pool.map(job, jobs, chunksize=4) if e]
    print(f"cuda-cubins: {len(jobs) - len(errors)} of {len(jobs)} kernels compiled for sm_{TARGET.arch}")
    if errors:
        print("\n".join(errors[:20]), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
