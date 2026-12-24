"""Reruns the Triton stories told in part 4, on Triton's own CPU interpreter.

    pip install triton==3.9.0 numpy
    TRITON_INTERPRET=1 python part4_check.py PATH/TO/ettuge

No GPU and no torch: `Buffer` from ettuge's tileproof/scripts/triton-check.py
stands in for a tensor.
"""
import importlib.util, math, sys
import numpy as np
import triton
import triton.language as tl

spec = importlib.util.spec_from_file_location(
    "tc", sys.argv[1] + "/src/main/lean/tileproof/scripts/triton-check.py")
tc = importlib.util.module_from_spec(spec); spec.loader.exec_module(tc)
Buffer = tc.Buffer

@triton.jit
def stats(x, sums, maxs, M, B: tl.constexpr, MASK: tl.constexpr, INF: tl.constexpr):
    r = tl.program_id(0)
    c = tl.arange(0, B)
    if MASK:
        t = tl.load(x + r * M + c, mask=c < M, other=0.0)
    else:
        t = tl.load(x + r * M + c)
    tl.store(sums + r, tl.sum(t, axis=0))
    if INF:
        t = tl.where(c < M, t, float("-inf"))
    tl.store(maxs + r, tl.max(t, axis=0))

def run(table, M, mask, inf, rows):
    x = Buffer(table)
    s, m = Buffer(np.zeros(rows)), Buffer(np.zeros(rows))
    stats[(rows,)](x, s, m, M, B=4, MASK=mask, INF=inf)
    return s.arr.tolist(), m.arr.tolist()

print("triton", triton.__version__)
# Two rows of three on one shelf, then a marker (99) that belongs to someone else.
shelf = np.array([-5., -3., -2., -7., -1., -4., 99., 99.])
print("no mask        (sums, maxs):", run(shelf, 3, False, False, 2))
print("mask, other=0  (sums, maxs):", run(shelf, 3, True, False, 2))
print("mask, then -inf(sums, maxs):", run(shelf, 3, True, True, 2))
print("right answers  (sums, maxs):", ([-10., -12.], [-2., -1.]))

print("exp(709), exp(710):", math.exp(709), end=" ")
try: print(math.exp(710))
except OverflowError as e: print("overflow")

def online(scores, values, block, shifts=None):
    """The fused attention kernel's loop, one row."""
    m, l, acc = -math.inf, 0.0, 0.0
    for t, i in enumerate(range(0, len(scores), block)):
        s, v = scores[i:i+block], values[i:i+block]
        new = max([m] + s) if shifts is None else shifts[t]
        a = math.exp(m - new)
        l = l * a + sum(math.exp(x - new) for x in s)
        acc = acc * a + sum(math.exp(x - new) * y for x, y in zip(s, v))
        m = new
    return acc / l
sc, va = [1., 3., 2., 5., 4.], [10., 20., 30., 40., 50.]
z = sum(map(math.exp, sc)); direct = sum(math.exp(a) * b for a, b in zip(sc, va)) / z
print("direct", direct, "online", online(sc, va, 2), "odd shifts", online(sc, va, 2, [0., 7., -1.]))
print("scores near 1000:", online([x + 1000 for x in sc], va, 2))
