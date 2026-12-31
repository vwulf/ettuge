"""Triton kernels written by hand, to time tileproof's against.

Each does the job of the tileproof kernel of the same name with the same
parameters in the same order (matrices, sizes, floats), so tileproof-cuda
launches both with the same code. They are written the way Triton's own
tutorials write them: a pointer tile that moves along the loop, `tl.dot` with
its accumulator, and the online softmax of the fused attention tutorial. Nothing
is taken from tileproof's printed Python.

`MASKS` is a compile-time constant. With it the kernels are right at every
shape, as tileproof's are. Without it they are right only when each size is a
multiple of its block, which is the usual shortcut in hand-tuned kernels.
`TF32` is `tl.dot`'s `allow_tf32`, True by default in Triton.

scripts/cuda-cubins.py compiles them.
"""

import triton
import triton.language as tl


@triton.jit
def vadd(x_ptr, y_ptr, out_ptr, N, B: tl.constexpr, MASKS: tl.constexpr, TF32: tl.constexpr):
    offs = tl.program_id(0) * B + tl.arange(0, B)
    mask = offs < N if MASKS else None
    x = tl.load(x_ptr + offs, mask=mask)
    y = tl.load(y_ptr + offs, mask=mask)
    tl.store(out_ptr + offs, x + y, mask=mask)


@triton.jit
def matmul(a_ptr, b_ptr, out_ptr, N, K, M, BM: tl.constexpr, BN: tl.constexpr, BK: tl.constexpr,
           MASKS: tl.constexpr, TF32: tl.constexpr):
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    cols = tl.program_id(1) * BN + tl.arange(0, BN)
    ks = tl.arange(0, BK)
    a_ptrs = a_ptr + rows[:, None] * K + ks[None, :]
    b_ptrs = b_ptr + ks[:, None] * M + cols[None, :]
    acc = tl.zeros((BM, BN), dtype=out_ptr.dtype.element_ty)
    for k in range(0, K, BK):
        if MASKS:
            a = tl.load(a_ptrs, mask=(rows[:, None] < N) & (k + ks[None, :] < K), other=0.0)
            b = tl.load(b_ptrs, mask=(k + ks[:, None] < K) & (cols[None, :] < M), other=0.0)
        else:
            a = tl.load(a_ptrs)
            b = tl.load(b_ptrs)
        acc = tl.dot(a, b, acc, allow_tf32=TF32)
        a_ptrs += BK
        b_ptrs += BK * M
    out_ptrs = out_ptr + rows[:, None] * M + cols[None, :]
    if MASKS:
        tl.store(out_ptrs, acc, mask=(rows[:, None] < N) & (cols[None, :] < M))
    else:
        tl.store(out_ptrs, acc)


@triton.jit
def softmaxLoop(x_ptr, out_ptr, N, M, BM: tl.constexpr, BN: tl.constexpr, MASKS: tl.constexpr, TF32: tl.constexpr):
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    js = tl.arange(0, BN)
    ptrs = x_ptr + rows[:, None] * M + js[None, :]
    outs = out_ptr + rows[:, None] * M + js[None, :]
    top = tl.full((BM,), float("-inf"), dtype=x_ptr.dtype.element_ty)
    total = tl.zeros((BM,), dtype=x_ptr.dtype.element_ty)
    for j in range(0, M, BN):
        if MASKS:
            x = tl.load(ptrs + j, mask=(rows[:, None] < N) & (j + js[None, :] < M), other=float("-inf"))
        else:
            x = tl.load(ptrs + j)
        new = tl.maximum(top, tl.max(x, axis=1))
        total = total * tl.exp(top - new) + tl.sum(tl.exp(x - new[:, None]), axis=1)
        top = new
    for j in range(0, M, BN):
        if MASKS:
            mask = (rows[:, None] < N) & (j + js[None, :] < M)
            x = tl.load(ptrs + j, mask=mask, other=0.0)
            tl.store(outs + j, tl.exp(x - top[:, None]) / total[:, None], mask=mask)
        else:
            x = tl.load(ptrs + j)
            tl.store(outs + j, tl.exp(x - top[:, None]) / total[:, None])


@triton.jit
def _x_wt(x_ptr, w_ptr, rows, cols, N, I, O, BM: tl.constexpr, BN: tl.constexpr, BK: tl.constexpr,
          MASKS: tl.constexpr, TF32: tl.constexpr):
    """x wᵀ for x : N×I, w : O×I."""
    ks = tl.arange(0, BK)
    x_ptrs = x_ptr + rows[:, None] * I + ks[None, :]
    # Loaded already transposed: BK × BN.
    w_ptrs = w_ptr + cols[None, :] * I + ks[:, None]
    acc = tl.zeros((BM, BN), dtype=x_ptr.dtype.element_ty)
    for k in range(0, I, BK):
        if MASKS:
            x = tl.load(x_ptrs, mask=(rows[:, None] < N) & (k + ks[None, :] < I), other=0.0)
            w = tl.load(w_ptrs, mask=(cols[None, :] < O) & (k + ks[:, None] < I), other=0.0)
        else:
            x = tl.load(x_ptrs)
            w = tl.load(w_ptrs)
        acc = tl.dot(x, w, acc, allow_tf32=TF32)
        x_ptrs += BK
        w_ptrs += BK
    return acc


@triton.jit
def _put(ptr, tile, rows, cols, N, O, MASKS: tl.constexpr):
    ptrs = ptr + rows[:, None] * O + cols[None, :]
    if MASKS:
        tl.store(ptrs, tile, mask=(rows[:, None] < N) & (cols[None, :] < O))
    else:
        tl.store(ptrs, tile)


@triton.jit
def linear(x_ptr, w_ptr, out_ptr, N, I, O, BM: tl.constexpr, BN: tl.constexpr, BK: tl.constexpr,
           MASKS: tl.constexpr, TF32: tl.constexpr):
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    cols = tl.program_id(1) * BN + tl.arange(0, BN)
    acc = _x_wt(x_ptr, w_ptr, rows, cols, N, I, O, BM, BN, BK, MASKS, TF32)
    _put(out_ptr, acc, rows, cols, N, O, MASKS)


@triton.jit
def linearBiasRelu(x_ptr, w_ptr, b_ptr, out_ptr, N, I, O, BM: tl.constexpr, BN: tl.constexpr,
                   BK: tl.constexpr, MASKS: tl.constexpr, TF32: tl.constexpr):
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    cols = tl.program_id(1) * BN + tl.arange(0, BN)
    acc = _x_wt(x_ptr, w_ptr, rows, cols, N, I, O, BM, BN, BK, MASKS, TF32)
    b = tl.load(b_ptr + cols, mask=cols < O, other=0.0) if MASKS else tl.load(b_ptr + cols)
    _put(out_ptr, tl.maximum(acc + b[None, :], 0.0), rows, cols, N, O, MASKS)


@triton.jit
def linearBiasRes(x_ptr, w_ptr, b_ptr, res_ptr, out_ptr, N, I, O, BM: tl.constexpr, BN: tl.constexpr,
                  BK: tl.constexpr, MASKS: tl.constexpr, TF32: tl.constexpr):
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    cols = tl.program_id(1) * BN + tl.arange(0, BN)
    acc = _x_wt(x_ptr, w_ptr, rows, cols, N, I, O, BM, BN, BK, MASKS, TF32)
    res_ptrs = res_ptr + rows[:, None] * O + cols[None, :]
    if MASKS:
        b = tl.load(b_ptr + cols, mask=cols < O, other=0.0)
        res = tl.load(res_ptrs, mask=(rows[:, None] < N) & (cols[None, :] < O), other=0.0)
    else:
        b = tl.load(b_ptr + cols)
        res = tl.load(res_ptrs)
    _put(out_ptr, acc + b[None, :] + res, rows, cols, N, O, MASKS)


@triton.jit
def attentionRes(q_ptr, k_ptr, v_ptr, res_ptr, out_ptr, N, K, M, D, scale, BM: tl.constexpr,
                 BN: tl.constexpr, BK: tl.constexpr, BD: tl.constexpr, MASKS: tl.constexpr, TF32: tl.constexpr):
    ty = q_ptr.dtype.element_ty
    rows = tl.program_id(0) * BM + tl.arange(0, BM)
    js = tl.arange(0, BN)
    ks = tl.arange(0, BK)
    ds = tl.arange(0, BD)
    q_ptrs = q_ptr + rows[:, None] * K + ks[None, :]
    # The keys are loaded already transposed: BK × BN.
    k_ptrs = k_ptr + js[None, :] * K + ks[:, None]
    v_ptrs = v_ptr + js[:, None] * D + ds[None, :]
    q = tl.load(q_ptrs, mask=(rows[:, None] < N) & (ks[None, :] < K), other=0.0) if MASKS else tl.load(q_ptrs)
    top = tl.full((BM,), float("-inf"), dtype=ty)
    total = tl.zeros((BM,), dtype=ty)
    acc = tl.zeros((BM, BD), dtype=ty)
    for j in range(0, M, BN):
        if MASKS:
            k = tl.load(k_ptrs, mask=(j + js[None, :] < M) & (ks[:, None] < K), other=0.0)
            v = tl.load(v_ptrs, mask=(j + js[:, None] < M) & (ds[None, :] < D), other=0.0)
        else:
            k = tl.load(k_ptrs)
            v = tl.load(v_ptrs)
        s = tl.dot(q, k, allow_tf32=TF32) / scale
        if MASKS:
            s = tl.where(j + js[None, :] < M, s, float("-inf"))
        new = tl.maximum(top, tl.max(s, axis=1))
        p = tl.exp(s - new[:, None])
        shrink = tl.exp(top - new)
        total = total * shrink + tl.sum(p, axis=1)
        acc = tl.dot(p, v, acc * shrink[:, None], allow_tf32=TF32)
        top = new
        k_ptrs += BN * K
        v_ptrs += BN * D
    res_ptrs = res_ptr + rows[:, None] * D + ds[None, :]
    outs = out_ptr + rows[:, None] * D + ds[None, :]
    if MASKS:
        mask = (rows[:, None] < N) & (ds[None, :] < D)
        res = tl.load(res_ptrs, mask=mask, other=0.0)
        tl.store(outs, acc / total[:, None] + res, mask=mask)
    else:
        tl.store(outs, acc / total[:, None] + tl.load(res_ptrs))


# Each kernel's matrices, sizes, floats and block-size constants, in order.
KERNELS = {
    "vadd": (vadd, 3, ["N"], [], ["B"]),
    "matmul": (matmul, 3, ["N", "K", "M"], [], ["BM", "BN", "BK"]),
    "softmaxLoop": (softmaxLoop, 2, ["N", "M"], [], ["BM", "BN"]),
    "linear": (linear, 3, ["N", "I", "O"], [], ["BM", "BN", "BK"]),
    "linearBiasRelu": (linearBiasRelu, 4, ["N", "I", "O"], [], ["BM", "BN", "BK"]),
    "linearBiasRes": (linearBiasRes, 5, ["N", "I", "O"], [], ["BM", "BN", "BK"]),
    "attentionRes": (attentionRes, 5, ["N", "K", "M", "D"], ["scale"], ["BM", "BN", "BK", "BD"]),
}
