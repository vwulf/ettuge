"""Compile tileproof's printed Triton IR to cubins, and run it on the CPU.

    python scripts/ttir-check.py DIR [TOL]
    python scripts/ttir-check.py DIR TOL --f32 CUDA_DIR

DIR holds what `tileproof-check SEEDS DIR` wrote: ttir/NAME.ttir (each kernel
printed from the Lean IR as Triton IR, TTIR) and cases.json. Needs triton==3.9.0
and numpy; no GPU, no torch, and no Python kernel source.

For each kernel this

1. parses and verifies the TTIR with Triton's own MLIR, then runs Triton's TTIR
   pass pipeline over it (`make_ttir`: inlining, canonicalisation, combining,
   CSE, loop unrolling). `triton.compile` skips that stage for a `.ttir` file,
   so it is run here, as it would be for a kernel written in Python. The result
   goes to ttir-opt/NAME.ttir;
2. compiles that to PTX and a cubin for sm80 (`GPUTarget("cuda", 80, 32)`),
   written to cubin/NAME.cubin, and fails if Triton refuses it.

Then it replays every case of cases.json on the optimised TTIR with a small
numpy interpreter for the operations it contains (below), and compares each
stage with the Lean interpreter's result and the reference, as
scripts/triton-check.py does for the Python kernels. So what is checked is the
IR Triton itself parsed and optimised, not the text tileproof printed. Exits 1
if a kernel fails to compile, an operation is unknown, or a stage differs by
more than TOL (default 1e-12).

With --f32 it replays the cases on the f32 version of each kernel, which
`tileproof-cuda print CUDA_DIR` writes to CUDA_DIR/ttir/NAME_f32.ttir, in numpy's
32-bit floats. It compiles nothing then (scripts/cuda-cubins.py does), and
measures each difference relative to max(1, |x|), as the GPU programs do.
"""

import json
import os
import re
import sys

import numpy as np
import triton
from triton._C.libtriton import ir
from triton.backends.compiler import GPUTarget
from triton.compiler.compiler import make_backend

TARGET = GPUTarget("cuda", 80, 32)
F32 = "--f32" in sys.argv
FLOAT = np.float32 if F32 else np.float64


# --- Compiling ---------------------------------------------------------------


def optimise(path, out_path):
    """Triton's TTIR stage, which `triton.compile` skips for IR files."""
    backend = make_backend(TARGET)
    options = backend.parse_options({})
    context = ir.context()
    ir.load_dialects(context)
    backend.load_dialects(context)
    module = ir.parse_mlir_module(path, context)
    module.context = context
    backend.make_ttir(module, {}, options, TARGET.arch)
    with open(out_path, "w") as f:
        f.write(str(module))


def compile_cubin(path):
    return triton.compile(path, target=TARGET).asm["cubin"]


# --- Reading the IR ----------------------------------------------------------


def strip_locs(line):
    """Drop `loc(...)` annotations, whose parentheses nest."""
    out = []
    i = 0
    while i < len(line):
        if line.startswith(" loc(", i) or line.startswith("loc(", i):
            j = line.index("(", i)
            depth = 0
            while True:
                if line[j] == "(":
                    depth += 1
                elif line[j] == ")":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            i = j + 1
        else:
            out.append(line[i])
            i += 1
    return "".join(out).rstrip()


class Op:
    def __init__(self, results, name, text, body=None):
        self.results = results  # result names, e.g. ["%4#0", "%4#1"] or ["%7"]
        self.name = name
        self.text = text  # everything after the op name
        self.body = body or []


RESULT = re.compile(r"^(%[\w$.-]+)(?::(\d+))? = (.*)$")


def parse_block(lines, i):
    """Ops until a closing `}`; returns (ops, index after it)."""
    ops = []
    while i < len(lines):
        line = lines[i].strip()
        if line.startswith("}"):
            return ops, i + 1
        if line.startswith("^bb"):
            # The block arguments of a reduce region.
            ops.append(Op([], "^bb", line))
            i += 1
            continue
        m = RESULT.match(line)
        if m:
            res, n, rest = m.group(1), m.group(2), m.group(3)
            results = [f"{res}#{k}" for k in range(int(n))] if n else [res]
        else:
            results, rest = [], line
        if rest.startswith('"'):
            name = rest[1:rest.index('"', 1)]
            text = rest[rest.index('"', 1) + 1:]
        else:
            name, _, text = rest.partition(" ")
        body = []
        if line.endswith("{") or line.endswith("({"):
            body, i = parse_block(lines, i + 1)
            # A generic op's region closes with `}) : (types) -> type`.
            text = text + " " + lines[i - 1].strip()
        else:
            i += 1
        ops.append(Op(results, name, text, body))
    return ops, i


def parse_module(src):
    lines = [strip_locs(l) for l in src.splitlines()]
    lines = [l for l in lines if l.strip() and not l.startswith("#loc") and not l.strip().startswith("//")]
    for i, l in enumerate(lines):
        m = re.match(r"\s*tt\.func (?:public |private )?@(\w+)\((.*)\)(?: attributes .*)? \{$", l)
        if m:
            name = m.group(1)
            params = re.findall(r"(%[\w$.-]+): ([^,]+?)(?=, %|$)", m.group(2))
            body, _ = parse_block(lines, i + 1)
            return name, [p for p, _ in params], body
    raise ValueError("no tt.func in the module")


SHAPE = re.compile(r"tensor<((?:\d+x)+)")


def result_shape(text):
    """The shape of the last tensor type in `text` (the result's)."""
    shapes = SHAPE.findall(text)
    return tuple(int(d) for d in shapes[-1].rstrip("x").split("x"))


def operands(text):
    return re.findall(r"%[\w$.#-]+", text.split(" : ")[0])


# --- Running it --------------------------------------------------------------


class Ptr:
    """A tensor of pointers into one buffer: the buffer and element offsets."""

    def __init__(self, buf, off):
        self.buf = buf
        self.off = off


def const(text):
    value, _, ty = text.rpartition(" : ")
    m = re.match(r"dense<(.*)>$", value)
    v = m.group(1) if m else value
    if v in ("true", "false"):
        x = v == "true"
    elif "f64" in ty or "f32" in ty:
        if not v.startswith("0x"):
            x = float(v)
        elif "f32" in ty:
            x = np.uint32(int(v, 16)).view(np.float32)
        else:
            x = np.uint64(int(v, 16)).view(np.float64)
    else:
        x = np.int32(int(v))
    if m:
        dt = np.bool_ if ty.endswith("xi1>") else (np.int32 if "xi32" in ty else FLOAT)
        return np.full(result_shape(ty), x, dtype=dt)
    return x


def divsi(a, b):
    q = np.abs(a.astype(np.int64)) // np.abs(b.astype(np.int64))
    return (q * np.sign(a) * np.sign(b)).astype(np.int32)


CMP = {"slt": np.less, "sle": np.less_equal, "sgt": np.greater, "sge": np.greater_equal,
       "eq": np.equal, "ne": np.not_equal}

BINARY = {
    "arith.addf": np.add, "arith.subf": np.subtract, "arith.mulf": np.multiply,
    "arith.divf": np.divide, "arith.maxnumf": np.fmax, "arith.minnumf": np.fmin,
    "arith.maximumf": np.maximum, "arith.minimumf": np.minimum,
    "arith.addi": lambda a, b: (np.asarray(a, np.int32) + np.asarray(b, np.int32)).astype(np.int32),
    "arith.subi": lambda a, b: (np.asarray(a, np.int32) - np.asarray(b, np.int32)).astype(np.int32),
    "arith.muli": lambda a, b: (np.asarray(a, np.int32) * np.asarray(b, np.int32)).astype(np.int32),
    "arith.divsi": lambda a, b: divsi(np.asarray(a, np.int32), np.asarray(b, np.int32)),
    "arith.andi": np.logical_and, "arith.ori": np.logical_or,
}

UNARY = {"math.exp": np.exp, "math.sqrt": np.sqrt, "arith.negf": np.negative}

REDUCE = {"arith.addf": np.sum, "arith.maxnumf": np.fmax.reduce, "arith.maximumf": np.max}


class Program:
    def __init__(self, bufs, pids):
        self.bufs = bufs
        self.pids = pids

    def run(self, ops, env):
        for op in ops:
            out = self.step(op, env)
            if op.name == "scf.yield":
                return out
            if op.name == "tt.return":
                return None
            if op.results:
                if len(op.results) == 1:
                    env[op.results[0]] = out
                else:
                    for r, v in zip(op.results, out):
                        env[r] = v
                    env[op.results[0].split("#")[0]] = out[0]
        return None

    def step(self, op, env):
        n, t = op.name, op.text
        args = [env[a] for a in operands(t)] if n not in ("scf.for", "tt.reduce") else None
        if n == "arith.constant":
            return const(t)
        if n == "tt.get_program_id":
            return np.int32(self.pids["xyz".index(t.split()[0])])
        if n == "tt.make_range":
            s = int(re.search(r"start = (\d+)", t).group(1))
            e = int(re.search(r"end = (\d+)", t).group(1))
            return np.arange(s, e, dtype=np.int32)
        if n == "tt.splat":
            (v,) = args
            shape = result_shape(t)
            if isinstance(v, Ptr):
                return Ptr(v.buf, np.full(shape, v.off, dtype=np.int64))
            return np.full(shape, v)
        if n == "tt.broadcast":
            (v,) = args
            shape = result_shape(t)
            if isinstance(v, Ptr):
                return Ptr(v.buf, np.broadcast_to(v.off, shape))
            return np.broadcast_to(v, shape)
        if n == "tt.expand_dims":
            axis = int(re.search(r"axis = (\d+)", t).group(1))
            return np.expand_dims(args[0], axis)
        if n == "tt.trans":
            order = [int(x) for x in re.search(r"array<i32: ([\d, ]+)>", t).group(1).split(",")]
            return np.transpose(args[0], order)
        if n == "tt.addptr":
            p, off = args
            return Ptr(p.buf, p.off + np.asarray(off, np.int64))
        if n == "tt.load":
            p = args[0]
            mask = args[1] if len(args) > 1 else np.ones(p.off.shape, bool)
            other = args[2] if len(args) > 2 else np.zeros(p.off.shape, FLOAT)
            buf = self.bufs[p.buf]
            if np.any(mask & ((p.off < 0) | (p.off >= buf.size))):
                raise IndexError(f"load out of bounds of {p.buf}")
            safe = np.where(mask, p.off, 0)
            return np.where(mask, buf.reshape(-1)[safe], other)
        if n == "tt.store":
            p, v = args[0], args[1]
            mask = args[2] if len(args) > 2 else np.ones(p.off.shape, bool)
            buf = self.bufs[p.buf].reshape(-1)
            off = np.broadcast_to(p.off, mask.shape)[mask]
            if np.any((off < 0) | (off >= buf.size)):
                raise IndexError(f"store out of bounds of {p.buf}")
            buf[off] = np.broadcast_to(v, mask.shape)[mask]
            return None
        if n == "arith.cmpi":
            pred = t.split(",")[0].strip()
            return CMP[pred](args[0], args[1])
        if n in BINARY:
            return BINARY[n](args[0], args[1])
        if n in UNARY:
            return UNARY[n](args[0])
        if n == "math.fma":
            return args[0] * args[1] + args[2]
        if n == "arith.select":
            return np.where(args[0], args[1], args[2])
        if n == "tt.dot":
            return args[0] @ args[1] + args[2]
        if n == "tt.reduce":
            x = env[operands(t)[0]]
            axis = int(re.search(r"axis = (\d+)", t).group(1))
            combine = [o.name for o in op.body if o.name not in ("^bb", "tt.reduce.return")]
            if len(combine) != 1 or combine[0] not in REDUCE:
                raise ValueError(f"unknown reduction {combine}")
            return REDUCE[combine[0]](x, axis=axis)
        if n == "scf.for":
            m = re.match(r"(%[\w$.-]+) = (%[\w$.#-]+) to (%[\w$.#-]+) step (%[\w$.#-]+)", t)
            iv, lo, hi, st = m.group(1), env[m.group(2)], env[m.group(3)], env[m.group(4)]
            inits = re.findall(r"(%[\w$.-]+) = (%[\w$.#-]+)", t.split("iter_args(")[1]) if "iter_args(" in t else []
            names = [a for a, _ in inits]
            vals = [env[v] for _, v in inits]
            j = int(lo)
            while j < int(hi):
                inner = dict(env)
                inner[iv] = np.int32(j)
                inner.update(zip(names, vals))
                out = self.run(op.body, inner)
                vals = out if out is not None else vals
                j += int(st)
            return vals if len(op.results) != 1 else vals[0]
        if n == "scf.yield":
            return args
        if n == "tt.return":
            return None
        raise ValueError(f"unknown operation {n}")


def floats(bits):
    return np.array(bits, dtype=np.uint64).view(np.float64)


def main():
    out_dir = sys.argv[1]
    tol = float(sys.argv[2]) if len(sys.argv) > 2 else 1e-12
    ttir_dir = os.path.join(out_dir, "ttir")
    opt_dir = os.path.join(out_dir, "ttir-opt")
    cubin_dir = os.path.join(out_dir, "cubin")
    os.makedirs(opt_dir, exist_ok=True)
    os.makedirs(cubin_dir, exist_ok=True)

    kernels = {}
    failed = 0
    names = sorted(f[:-5] for f in os.listdir(ttir_dir) if f.endswith(".ttir"))
    if F32:
        ttir_dir = os.path.join(sys.argv[sys.argv.index("--f32") + 1], "ttir")
        for name in names:
            path = os.path.join(opt_dir, name + "_f32.ttir")
            optimise(os.path.join(ttir_dir, name + "_f32.ttir"), path)
            with open(path) as f:
                kernels[name] = parse_module(f.read())
        print(f"ttir-check: {len(names)} kernels in f32, triton {triton.__version__}")
        names = []
    if not F32:
        print(f"ttir-check: {len(names)} kernels, triton {triton.__version__}, target sm{TARGET.arch}")
        print("| Kernel | TTIR lines | after Triton's TTIR passes | cubin bytes |")
        print("| --- | --- | --- | --- |")
    for name in names:
        src = os.path.join(ttir_dir, name + ".ttir")
        opt = os.path.join(opt_dir, name + ".ttir")
        try:
            optimise(src, opt)
            cubin = compile_cubin(opt)
        except Exception as e:  # noqa: BLE001 - report and carry on
            print(f"| {name} | FAILED: {str(e).splitlines()[0] if str(e) else type(e).__name__} | | |")
            failed += 1
            continue
        with open(os.path.join(cubin_dir, name + ".cubin"), "wb") as f:
            f.write(cubin)
        with open(opt) as f:
            text = f.read()
        kernels[name] = parse_module(text)
        n_src = sum(1 for _ in open(src))
        n_opt = sum(1 for l in text.splitlines() if l.strip() and not l.startswith("#loc"))
        print(f"| {name} | {n_src} | {n_opt} | {len(cubin)} |")
    if failed:
        print(f"{failed} kernels did not compile")
        sys.exit(1)

    with open(os.path.join(out_dir, "cases.json")) as f:
        cases = json.load(f)["cases"]
    worst = {}
    for case in cases:
        bufs = {name: floats(m["bits"]).astype(FLOAT) for name, m in case["mats"].items()}
        for launch in case["launches"]:
            fname, params, body = kernels[launch["kernel"]]
            env0 = {}
            for p, a in zip(params, launch["args"]):
                if "mat" in a:
                    env0[p] = Ptr(a["mat"], np.int64(0))
                elif "size" in a:
                    env0[p] = np.int32(a["size"])
                else:
                    v = floats([a["scalar"]])[0]
                    if F32 and np.isfinite(v):  # as native/tileproof-cuda.c does
                        v = np.clip(v, *(np.float64(x) for x in (np.finfo(FLOAT).min, np.finfo(FLOAT).max)))
                    env0[p] = FLOAT(v)
            gx, gy = launch["grid"]
            for x in range(gx):
                for y in range(gy):
                    Program(bufs, (x, y, 0)).run(body, dict(env0))
        for name, st in case["stages"].items():
            got = bufs[name]
            for what in ("interp", "ref"):
                want = floats(st[what])
                with np.errstate(invalid="ignore"):
                    gap = np.where(got == want, 0.0, np.abs(got - want))
                if F32:
                    gap = gap / np.maximum(1.0, np.abs(want))
                diff = float(np.max(gap, initial=0.0))
                if not np.isfinite(diff) or np.isnan(got).any():
                    diff = float("inf")
                suite = case.get("suite", "")
                key = (suite, name, what)
                worst[key] = max(worst.get(key, 0.0), diff)
                if diff > tol:
                    against = "Lean interpreter" if what == "interp" else "reference"
                    print(f"{suite}, {case['label']}: {name} vs {against} off by {diff:.3e}")
                    failed += 1

    print(f"\n{len(cases)} cases on the optimised TTIR (numpy)")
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
