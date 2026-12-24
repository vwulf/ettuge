# aten-model: a Lean model of libtorch's Core ATen

Roadmap track **M**, tiers **M1** to **M13**. ProofFormer re-implemented Laakkonen's
Funcformer in Lean, proved things about it, and then checked libtorch against it
through torchproof. This package does the same for libtorch's own operations. It
writes each one in Lean, as an index rule, with the formula ATen's CPU kernel uses,
and checks it against libtorch on random inputs.

The result is a model of what each operation means: which entries it reads, how
it broadcasts, which arguments it rejects, how it rounds, and what NaN, ±0 and ±∞
do. libtorch stays the implementation. The model doesn't replace libtorch's floats
or its speed; it states what they compute.

- `AtenModel/Tensor.lean`: a tensor is a shape and its entries in row-major order.
  Every operation is built with `tabulate s f`, whose entry at index `i` is `f i`.
  That fact, `get_tabulate`, is proved (from `unravel (ravel i) = i`), along with
  `ext_get` (a tensor is its shape and its entries). So each operation's spec is
  the index rule it is written as.
- `AtenModel/Scalar.lean`: the scalar functions, as ATen computes them.
  - `fmod` is computed exactly, by Sterbenz subtraction.
  - `erf` is a positive-term series and `erfc` a continued fraction.
  - `expm1` and `log1p` use Kahan's trick.
  - `round` rounds halves to even, unlike `Float.round`.
  - `remainder` and floor division follow Python, built on `fmod` the way ATen does.
  - `pow` replaces some exponents with cheaper exact operations, as ATen does.
  - `lerp` uses two formulas so both ends are exact.
- `AtenModel/Pointwise.lean`: `map`, and `zipWith` and `zipWith3` with torch's
  broadcasting. `broadcastShapes` fails exactly where torch raises an error.
  Proofs: `get_map`, `get_zipWithCore`, `map_map`, `broadcastShapes_self`.
- `AtenModel/Shape.lean`: 32 shape operations and 9 factories. Each checks its
  arguments the way ATen does, then gives the index each output entry reads.
  - Regrouping axes: reshape, view, flatten, unflatten, squeeze, unsqueeze.
  - Permuting axes: permute, transpose, t, movedim.
  - Broadcasting: expand, broadcast_to.
  - Joining and splitting: cat, stack, split, chunk, unbind.
  - Selecting: narrow, select, slice.
  - Rearranging: flip, roll, repeat, tile, constant_pad_nd, tril, triu, diagonal.
  - Factories: full, zeros, ones, eye, arange, linspace.
  - Proofs: `data_reshape` (regrouping keeps the row-major data) and
    `get_permuteCore`.
- `AtenModel/Reduce.lean` (M2): reductions, scans, sorting and differences.
  - `reduceAxes` resolves `dim` the way torch does: none or `[]` means every
    axis, and a repeated axis is an error.
  - `reduceWith` folds each output entry's *group* of inputs, in row-major
    order; `get_reduceWith` states that.
  - Reductions: sum, mean, nansum, prod, amax and amin, max and min (whole or
    with positions), argmax and argmin, var and std with any correction,
    logsumexp, norm for any p, any, all and count_nonzero.
  - Scans: cumsum, cumprod, logcumsumexp, cummax and cummin.
  - Sorting: sort, topk, kthvalue, median and median along an axis.
  - diff.
- `AtenModel/Index.lean` (M2): indexing and strided views.
  - Reading: index_select, gather, take, masked_select, and advanced indexing
    `x[i, :, j]`, which moves the broadcast index axes to the front when they
    aren't adjacent.
  - Writing: scatter (src, value and reduce), scatter_add, scatter_reduce (sum,
    prod, mean, amax and amin, with or without `self`), index_add, index_copy,
    index_fill, masked_fill, put and index_put. These start from a copy of
    `self` and apply one update per index entry, in order.
  - Views: as_strided, where entry `i` is storage entry
    `offset + Σ iₖ·strideₖ`; unfold; narrow_copy.
- `AtenModel/NN.lean` (M3): the neural-network layer, built on the M2 machinery.
  Layouts are torch's `(N, C, *spatial)`, and most operations also take an
  unbatched `(C, *spatial)` input.
  - Softmax: softmax, log_softmax and their `_` forms.
  - Normalisation: layer_norm (and native_layer_norm, with its mean and
    reciprocal standard deviation), rms_norm, batch_norm (training and
    evaluation), group_norm and instance_norm.
  - Convolution: conv1d/2d/3d, conv_transpose1d/2d/3d and `convolution`, with
    stride, padding, dilation, output padding and groups, as one index rule
    over the kernel window.
  - Pooling: max_pool1d/2d/3d (with indices), avg_pool1d/2d/3d (ceil mode,
    `count_include_pad`, `divisor_override`), adaptive average and max pooling.
  - Resampling: reflection and replication padding, nearest and linear
    upsampling, pixel_shuffle and pixel_unshuffle, im2col.
  - Others: glu, cosine_similarity, pdist, cdist, embedding, one_hot.
  - Losses: mse, l1, smooth_l1, huber, binary_cross_entropy (with and without
    logits), kl_div, nll_loss and cross_entropy (with label smoothing).
- `AtenModel/Linalg.lean` (M4): linear algebra on batches of matrices
  `(*, m, n)`, whose batch axes broadcast where torch broadcasts them.
  - Products, as index rules: mm, bmm, matmul (with its 1-D and batched
    cases), mv, dot, vdot, inner, outer, addmm, addmv, addr, addbmm, baddbmm,
    kron, trace, tensordot, einsum, linalg.vecdot, linalg.cross, multi_dot,
    chain_matmul, matrix_power and vander.
  - Factorisations, as the textbook LAPACK algorithms: LU with partial
    pivoting (`getrf`), Cholesky (`potrf`), Householder QR (`geqrf`, `orgqr`)
    and householder_product.
  - Solvers built on them: lu_factor, lu, lu_solve, det, slogdet, inv, solve,
    solve_triangular, triangular_solve, cholesky_solve and cholesky_inverse.
  - Spectral: eigh and eigvalsh by cyclic Jacobi, and the SVD (`torch.svd`)
    by one-sided Jacobi, then pinv, matrix_rank, matrix norms (±1, ±2, ±∞,
    fro, nuc), cond, lstsq and matrix_exp.
- `AtenModel/Exact.lean` (M4): the LU code runs on exact rationals too, and
  `#guard`s check on every build that `P·L·U = A`, `A·A⁻¹ = I`, `A·X = B`
  and `det(A·B) = det A·det B` hold exactly on fixed matrices.
- `AtenModel/Decomp.lean` (M5): 58 of PyTorch's decompositions (from
  `torch/_decomp/decompositions.py` and `torch/_refs`, v2.15), rewritten line by
  line over the model's Core ATen operations, each citing the Python it follows.
  - Activations: silu, hardsigmoid (both of PyTorch's decompositions),
    hardswish, gelu (erf and tanh), elu, celu, selu, softplus, mish,
    leaky_relu, hardshrink, softshrink, threshold, relu6, log_sigmoid, glu.
  - Pointwise: xlogy, lerp (tensor and scalar weight), addcmul, addcdiv,
    nan_to_num, floor_divide.
  - Reductions: _softmax, _log_softmax, logsumexp, mean, var_mean, nansum,
    aminmax, dist, count_nonzero.
  - Products: trace, dot, mv, addmm, addmv, baddbmm, addr.
  - Losses: mse, l1, smooth_l1, huber, binary_cross_entropy,
    margin_ranking, hinge_embedding.
  - Normalisation: _fused_rms_norm, native_layer_norm, native_batch_norm
    (training).
  - Shapes and indexing: roll, tril, triu, take, embedding, narrow (as an
    `as_strided` view), t.
  - Proofs: `offsetOf_strides` (a contiguous tensor's own strides put index
    `i` at its row-major offset, so `as_strided(shape, stride(), 0)` is the
    identity view), `ravel_shift`, `narrow_reads_same` (the `as_strided`
    decomposition of `narrow` reads, for every output index, the entry the
    model's `narrow` reads) and `t_eq`.
- `AtenModel/Backward.lean` (M6): 30 of PyTorch's backward decompositions,
  the formulas a compiler lowers the backward graph with, written the same
  way: the pointwise activation backwards (tanh, sigmoid, softplus, elu from
  input and from result, hardsigmoid, hardtanh, hardswish, threshold,
  leaky_relu, gelu erf and tanh, mish, silu, log_sigmoid, logit, glu), the
  loss backwards (mse, smooth_l1, huber, binary_cross_entropy), the view
  backwards through `slice_scatter`, `select_scatter` and
  `diagonal_scatter`, embedding_dense_backward, the softmax and log_softmax
  backwards, and native_layer_norm_backward and native_batch_norm_backward
  with their weight and bias gradients.
- `AtenModel/BackwardNN.lean` (M7): the rest of the backward table that a
  CPU training step on Core ATen reaches, 14 operations: `_prelu_kernel`,
  `rrelu_with_noise` and `native_dropout` backwards; the `soft_margin_loss`,
  `nll_loss` and `nll_loss2d` backwards; `native_group_norm_backward` and
  `_fused_rms_norm_backward`; `max_pool2d_with_indices_backward` (a
  `scatter_add` into each plane); the reflection-pad backwards in 1, 2 and 3
  dimensions (the centre plus the reflected border regions, as the Python
  does); `unfold_backward`; and `col2im`. Convolution and upsampling have no
  Python entry in the table (their backwards are ATen kernels), so they aren't
  here.
- `AtenModel/Kernel.lean` (M8): the backward kernels with no Python
  decomposition, convolution's and upsampling's. The reference is the
  derivative of the model's own forward: each forward is linear in each of its
  arguments, so column `k` of its Jacobian is the forward at the unit tensor
  `eₖ`, and `vjp f s g` returns `⟨g, f(eₖ)⟩` for every `k`. The file also writes
  each backward directly, as the transpose of the forward's index rule
  (`convolutionBackward` with all three gradients, `upsampleNearestBackward`,
  `upsampleLinearBackward`).
- `Check.lean`: `aten-model-check [seeds] [group-or-name]` runs all 306 operations against
  libtorch through torchproof, then each decomposition against libtorch and
  against the model, then each backward decomposition against libtorch's
  backward kernel (or its autograd, where tch doesn't bind the kernel), then
  (M8) libtorch's convolution and upsampling backward kernels and the model's
  own against the derivative of the model's forward.

## What the check does

For each operation and seed, the check draws inputs:

- **Values.** Ordinary values are mixed with the ones where libraries differ:
  ±0, ±∞, NaN, halves, 1e300, subnormals, and 710 and −745 (where `exp`
  overflows and underflows).
- **Shapes.** Shapes have rank 0 to 4. They include axes of size 1, for
  broadcasting, and, rarely, empty axes.
- **Arguments.** Dimensions are sometimes out of range, permutations repeat an
  axis, sizes don't add up, and shapes don't broadcast.

Then it compares the model with libtorch:

- If one side raises an error, the other must raise one too.
- Otherwise the shapes must be equal, and every entry must be NaN on both sides,
  equal, or within `1e-14 + 1e-12·|torch|`.

## Results

These results are for 1,000 seeds per operation on the cloud container's CPU,
with torch 2.15.0 (M5's to M7's for 3,000). A 3,000-seed run (about nine
minutes) also agrees everywhere. CI runs 500 seeds.

| | Operations | Agree with libtorch | Bit for bit |
| --- | --- | --- | --- |
| M1 elementwise | 101 | 101 | 64 |
| M1 shape | 32 | 32 | 32 |
| M1 factories | 9 | 9 | 7 |
| M2 reductions, scans, sorting | 38 | 38 | 24 |
| M2 indexing | 17 | 17 | 16 |
| M2 views | 3 | 3 | 3 |
| M3 softmax, norms, conv, pooling, resampling (+ 3-d upsampling, M8) | 49 | 49 | 21 |
| M3 losses | 9 | 9 | 0 |
| M4 linear algebra | 48 | 48 | 8 |
| M5 decompositions against libtorch | 58 | 58, outside 10 documented divergences | 23 |
| M5 decompositions against the model | 48 | 48 | 43 |
| M6 backward decompositions against libtorch | 30 | 30, outside 7 documented divergences | 12 |
| M7 backward decompositions against libtorch | 14 | 14, outside 5 documented divergences | 9 |
| M8 backward kernels against the forward's derivative | 12 | 12 | 3 |

Where the model and libtorch aren't bit for bit equal, the difference is one or
two units in the last place: SLEEF's vectorised libm against glibc's. A few are
larger:

- `erfc` at large x: 1.3e-13, from rounding x².
- `gelu` where `1 + erf` cancels: 1.5e-11.
- `lerp` and `addcmul`: 1e-13, because libtorch fuses the multiply-add.
- `arange` and `linspace` near zero: the absolute difference is under 1e-14.
- Sums, means and scans: libtorch adds in a different order, vectorised with
  several accumulators, while the model folds left to right. These checks allow
  `1e-13·Σ|x|`, and variances and norms allow `1e-12·Σx²`. The worst seen is
  1.1e-14 relative.
- Convolutions, normalisation and losses: libtorch sums through a matrix
  multiply or in blocks, so their checks scale the tolerance the same way.
  Normalisation also allows an absolute 1e-10 after scaling by the reciprocal
  standard deviation: where a group's entries are nearly equal, `x − mean`
  cancels and the relative difference of a near-zero entry can reach 1.
  Elsewhere the worst M3 differences are 3.3e-10 relative in
  native_layer_norm and 1.7e-11 in linear upsampling.
- Linear algebra: LAPACK blocks its factorisations and BLAS blocks its
  products, so the checks scale the tolerance by the problem's condition: by
  `n·max|A|·max|A⁻¹|` for solves and inverses, `(σ_max/σ_min)²` for least
  squares, and `‖A‖/gap` for eigen- and singular vectors, where `gap` is the
  smallest distance between neighbouring eigenvalues or singular values. The
  largest per-entry relative differences are 1.7e-9 in eigh and 5.5e-10 in
  lstsq (relative to the entry, so large where an entry is near zero); 32 of
  the 48 stay below 1e-12.

Writing the model against libtorch turned up these behaviours:

- **Rounding.** `torch.round` rounds halves to even.
- **NaN and signs.** `torch.sign(NaN)` is 0. `clamp` gives NaN when the input
  or either bound is NaN. `log1p(-∞)` is NaN.
- **`roll`.** On an empty tensor, `roll` skips its dimension checks.
- **0-dimensional tensors.** `transpose` and `flatten` check dimensions against
  rank 1. `squeeze` rejects a repeated dimension.
- **`constant_pad_nd`.** It removes negative padding first, one side at a time,
  so `[1, -2]` on an axis of size 1 is an error even though the final size is 0.

M2 turned up more:

- **NaN and ties in reductions.** `argmax`, `max(dim)` and `median` take the
  first NaN if there is one, otherwise the first largest entry. `cummax` and
  `cummin` let a later entry win a tie, and a later NaN takes over the position.
- **Empty inputs.** Unlike every other norm, the ±∞ norms refuse an empty axis,
  because they have no identity. On an empty tensor, `index_fill` and
  `index_add` (rank above 1) skip checking the index values. `index_fill` still
  fails when it views the index with `self`'s shape and that view isn't empty. Advanced
  indexing checks every index even when the result is empty.
- **`logsumexp(x, dim=[])`.** With `keepdim=False`, this fails in libtorch 2.15.
  It reduces every axis but adds the `[1, …, 1]`-shaped max back in place into a
  0-dim result. The model raises the same error.
- **`diff` with `n = 0`** returns the input before checking `dim`.
- **`masked_fill` broadcasts `self` up to the mask's shape.** The mask is not
  just broadcast to `self`.
- **`scatter_reduce` in tch** is the old `scatter(…, reduce="add"|"multiply")`.
  The two-argument `scatter_reduce` is bound as `_scatter_reduce`. Both are
  modelled.

M3 turned up these:

- **`binary_cross_entropy_with_logits`** is `(1 − y)·x − lw·log_sigmoid(x)`,
  with log_sigmoid's kernel `min(x, 0) − log1p(e^(−|x|))`. The textbook stable
  form `(1 − y)·x + m + log(e^(−m) + e^(−x−m))` gives NaN at `x = −∞` in
  cases where libtorch gives −∞.
- **Empty normalisation groups.** layer_norm over an empty group gives mean 0
  and reciprocal standard deviation NaN. rms_norm refuses an empty
  `normalized_shape`, and its default `eps` is the dtype's machine epsilon.
- **Checks that live in Python.** "Expected more than 1 value per channel"
  comes from `F.batch_norm` and `F.instance_norm`, not ATen, so ATen's
  batch_norm happily normalises a single value.
- **Unbatched input.** conv1d/2d/3d accept `(C, *spatial)`, but the underlying
  `convolution` op does not.
- **Pooling.** max pooling lets NaN win and keeps the first of equal maxima.
  A window that lies wholly in the padding still reports an index: its first
  position stepped past the padding by the dilation. avg_pool3d alone checks
  that the unpadded input is at least the kernel size.
- **Nearest upsampling** computes its scale in single precision.
- **pixel_shuffle on an empty input** still reshapes it, while pixel_unshuffle
  returns it unchanged.
- **nll_loss** on an unbatched input with no reduction gives a 0-dimensional
  result.

M4 turned up these:

- **`addmv` with an empty matrix** returns `β·self` without expanding it, so
  the result has `self`'s shape. libtorch even warns that it resized its
  output. (`addmm` expands as expected.)
- **Matrix norms on empty axes.** For a positive order, `matrix_norm` gives 0
  where its last max would run over an empty axis. A negative order calls
  `amin` and raises.
- **Vector norms on empty tensors.** The +∞ norm and every negative norm
  refuse an empty axis, and refuse to reduce all axes. (M2's model only had
  ±∞; it now follows ATen's rule, `ord < 0 or ord = +∞`.)
- **`linalg.cond`.** An empty matrix has condition number 0, whatever its
  shape and order, so the square check is skipped. For orders ±1 and ±∞ a
  singular matrix gives +∞: ATen fills its inverse with ∞ and turns NaN into
  +∞.
- **`linalg.vecdot`** on two 1-D tensors calls `vdot` and ignores `dim`, so
  `dim=1` works on 1-D inputs.
- **`linalg.vander`** reads a 0-dim `x` as `[x]`, and needs `N > 1`.
- **LU.** `pivot=False` is refused on the CPU, but only for a non-empty
  input. `lu_factor` (not `lu`, and not `lu_factor_ex`) raises on an exactly
  zero pivot.
- **`lstsq` with `gelsy`** returns empty residuals and singular values even
  for a tall full-rank `A`. LAPACK returns early when `m`, `n` or the number
  of right-hand sides is 0, and the rank is then 0.
- **einsum** broadcasts a size-1 axis across operands, but a subscript
  repeated within one operand must have equal sizes.
- **Triangles.** cholesky (and its `upper=True` form), eigh (by `UPLO`),
  solve_triangular, cholesky_solve and cholesky_inverse read only one
  triangle. The checks put random values in the other one to confirm it.
- **The binding.** tch binds an optional string argument as a plain string,
  so `linalg_svd` and `linalg_svdvals` from torchproof always pass a
  `driver`, which the CPU refuses. The checks use the older `torch.svd`.

M5 runs each decomposition two ways. Against eager libtorch, it asks whether
what a compiler runs (`torch.compile` and `torch.export` run the decomposed
graph) computes what eager computes. Against the model, it asks whether the
model of the operation already is its decomposition.

- **Against the model, 43 of 48 are bit for bit.** The model was written
  from ATen's kernels, and most kernels compute exactly the formula of the
  decomposition, in the same order. The five that are not: silu (the model
  divides, `x / (1 + e^(−x))`, as the kernel does; the decomposition
  multiplies by `sigmoid`), hardsigmoid's second decomposition, gelu's tanh
  form (the decomposition computes `√2·(2/√π)·0.5` where the model has
  `√(2/π)`, and associates `a³` differently), rms_norm (the decomposition
  lists its axes last first, and the model's mean sums in the order the axes
  are listed) and batch_norm (the model divides by `√(var + eps)`, the
  decomposition multiplies by `rsqrt`).
- **Against libtorch, 23 of 58 are bit for bit,** and the rest are within
  rounding: SLEEF against glibc, libtorch's fused multiply-adds (addcmul
  1.5e-12, addmm 1.4e-12), and gelu's `1 + erf` cancellation (1.5e-11).
- **Two decompositions of one operator.** `hardsigmoid` has one in
  `_decomp` (`clamp(clamp(x + 3, min=0), max=6) / 6`), which is bit for bit
  eager, and one in `_refs` (`clamp(x / 6 + 0.5, 0, 1)`), which differs by up
  to 7.3e-13.

Outside rounding, M5 found ten places where a decomposition computes something
eager libtorch does not. The check knows these input domains, counts the cases
that fall in them as known divergences, and still fails on any other
disagreement:

- **`logsumexp(x, dim=[])` without keepdim.** Eager raises (see M2); the
  decomposition returns the value in a `[1, …, 1]` tensor.
- **`var_mean` with ±∞.** Eager var_mean's Welford update makes the *mean*
  NaN when a group holds an infinity; the decomposition's mean is `sum / n`,
  ±∞, which is what eager `mean` gives.
- **`addmv` with empty operands.** When the matrix is `m × 0`, eager returns
  `self` without broadcasting it to `[m]` (M4's finding); the decomposition
  broadcasts. When it is `0 × k`, the decomposition returns `β·self` whatever
  `self`'s shape, where eager raises.
- **`baddbmm`** adds `self` with broadcasting, so a `self` that eager refuses
  (it must expand to the product's shape) gives a larger result instead; with
  `β = 0` the decomposition never looks at `self`.
- **`binary_cross_entropy`** has no check that the input is in `[0, 1]`;
  eager raises, the decomposition returns NaN.
- **`margin_ranking_loss`'s reference** raises when the target's rank
  differs, as Python's `F.margin_ranking_loss` does; aten broadcasts.
- **`native_layer_norm` over an empty shape** saves mean NaN (`0/0`); eager
  saves 0 (M3's finding).
- **`roll`** checks its dims before returning an empty tensor; eager returns
  first (M1's finding).
- **`embedding`** with a 2-D or larger index uses `weight[indices]`, which
  wraps negative indices; eager raises "index out of range".

M6 checks the backward table the same way, against libtorch's eager backward.
25 of the 30 call the ATen backward kernel itself through torchproof. tch
doesn't bind `_softmax_backward_data`, `_log_softmax_backward_data`,
`native_layer_norm_backward` or `native_batch_norm_backward`, so those go
through autograd: the forward op, then `sum(y·g)` and `backward()`, which hands
the op's backward exactly `g`.

- **A float32 constant in a double kernel.** libtorch's
  `hardsigmoid_backward` multiplies by `1.0f / 6.0f`, a single-precision
  constant, even for doubles, so its gradients are 2.98e-8 relative off
  `g/6`. The decomposition uses the double `1/6` and is the more accurate
  one. The check allows `1e-8·max|g|` there.
- **NaN inputs.** Six backward decompositions are `where` on a comparison,
  and a comparison with NaN is false, so they return the other branch where
  libtorch's kernel propagates the NaN or picks the opposite branch:
  elu_backward (from the input and from the result) and hardswish_backward
  give a finite gradient where eager gives NaN; hardtanh_backward gives `g`
  where eager gives 0; logit_backward with `eps` gives 0 where eager gives
  NaN; and smooth_l1_loss_backward multiplies by `sign(NaN) = 0` where eager
  gives NaN. The check counts these as known divergences.
- **Underflow times infinity.** mish_backward with an infinite gradient at
  `x ≈ −745`: the decomposition's derivative stays subnormal, so the result
  is ±∞, while eager's rounds to 0 and gives NaN.
- **Everything else agrees to rounding.** The worst are
  native_batch_norm_backward (2.4e-8, where `x − mean` cancels),
  `_softmax_backward_data` (1.1e-10) and silu_backward (3.7e-12). The
  hardtanh line reports a huge relative error from an entry where eager gives
  0 and the decomposition gives a 1e-20 gradient: a NaN-input case that the
  absolute tolerance already accepts.

M7 adds the remaining backward decompositions. Group norm and RMS norm
go through autograd, as in M6; the rest call the ATen backward kernel.
Nine of the 14 agree bit for bit. The group-norm and RMS-norm lines report
huge relative errors from entries near 1e-300, where the absolute tolerance
already accepts the difference.

- **libtorch's max-pool backward writes out of bounds.** With dilation, a
  pooling window can lie wholly in the padding. libtorch's forward then
  returns −∞ and an index past the end of the input plane (for a 1×6 input,
  kernel 2×2, stride 2×1, padding 1, dilation 2: indices 7, 6, 7, 8, 9, 10).
  The model's forward agrees with that bit for bit. Fed those indices, the
  decomposition's `scatter_add` raises "index out of bounds", but eager
  `max_pool2d_with_indices_backward` writes there, outside its result, and
  corrupts the heap: the process later aborts with "Cannot increase refcount
  after it reached zero" or segfaults. The check counts this as a known
  divergence and doesn't call eager on such inputs. A standalone C++ test
  that shows the out-of-bounds write directly, with guard values after the
  result, is in [`repro/`](repro/README.md); it fails while the bug is there.
  Reported upstream as [pytorch/pytorch#211042](https://github.com/pytorch/pytorch/issues/211042).
- **`nll_loss_backward` doesn't check targets.** The forward raises for a
  target out of range; the eager backward doesn't check again, and an
  out-of-range target aborted the process. The check draws only valid
  targets for the backward.
- **`nll_loss` and `nll_loss2d` with an infinite gradient.** The
  decomposition scatters −1 at each target and multiplies the whole tensor by
  `g`, so the zeros elsewhere become `0·∞ = NaN`; eager writes only at the
  targets.
- **`soft_margin_loss_backward` at `x·t < −709`.** Eager computes
  `z/(1+z)` with `z = exp(−x·t) = ∞`, which is NaN; the decomposition gives
  the limit.
- **`unfold_backward` of a 0-dim input with size 0.** The decomposition's
  `squeeze` keeps the empty axis and returns shape `[0]`; eager returns a
  0-dim tensor.

Unique only up to sign:

- **Eigenvectors and singular vectors.** These are determined only up to the
  sign of each column (for singular vectors, of each `uᵢ, vᵢ` pair). The model
  makes its own choice, and the check flips the model's columns to match
  libtorch before comparing. The values, `R` in QR (LAPACK's sign convention,
  `β = −sign(α)·‖x‖`), the LU factors and pivots, inverses, solutions and
  pseudo-inverses are unique, and they're compared directly.
- **The 2-norm condition of a singular matrix.** In exact arithmetic σ_min is
  0; LAPACK returns rounding noise around 1e-17, so the result is about 1e17
  rather than +∞. The check doesn't compare those.

Things the model doesn't cover:

- **libtorch's vectorised `fmod`.** For a divisor below 2⁻¹⁰²², libtorch's
  vectorised `fmod` (SLEEF) returns NaN, while its scalar loop returns the exact
  remainder. So libtorch's answer depends on where the entry sits in the tensor.
  The model is C's `fmod`, and the checks skip subnormal divisors for `fmod`,
  `remainder` and floor division.
- **Ties in sorting.** libtorch doesn't promise which of two equal entries
  `sort`, `topk`, `kthvalue` and `median` place first. Their checks draw
  distinct values, so the positions they compare are unique. Likewise, writes
  that collide without accumulating (`scatter`, `index_copy`, `put`) are
  nondeterministic in libtorch, so those checks use distinct targets.
- **The sign of a NaN.** Lean's `Float.toBits` canonicalises NaNs, so `signbit`
  and `copysign` at NaN can't be stated, and their checks skip NaN.

M8 checks the backward kernels that have no decomposition to port:
`convolution_backward` (through autograd on `conv{1,2,3}d` and
`conv_transpose{1,2,3}d`, with input, weight and bias gradients),
`upsample_nearest{1,2,3}d_backward` and
`upsample_{linear1d,bilinear2d,trilinear3d}_backward` (called directly). Each
libtorch kernel, and the model's own kernel, is compared with `Kernel.vjp` of
the model's forward. The forwards for 3-d upsampling join M3's cases, since
the backward differentiates them. Over 1,000 seeds all 12 agree. Nearest
upsampling is bit for bit (each input gradient is a sum of copies of `g`, in
the same order); convolution and linear upsampling agree to rounding, the
worst 2.4e-12 relative in conv3d, within the sum-scaled tolerance.
Gradients are drawn finite: with ±∞ in `g`, the Jacobian's structural zeros
turn into `0·∞ = NaN` on one side and not the other, which says nothing about
either kernel. The check is not vacuous: perturbing one linear-interpolation
weight by 1e-7, or one term of `vjp`'s dot product, fails all 12.

## What is proved and what is checked

The proofs are in core Lean, with no Mathlib, and every build checks them. They
are about indices: each operation reads the entries its rule says, a reduction
folds exactly its group, and regrouping axes moves no data. Whether a scalar function is right, for example
whether `erf` approximates the error function, is checked against libtorch, not
proved. A proof over the reals would need Mathlib, and that is for a later tier.

M5's proofs are about views, the decompositions most likely to read the wrong
entry. A contiguous tensor's own strides put every index at its row-major
offset, so `as_strided(shape, stride(), 0)` is the identity view
(`offsetOf_strides`), and the decomposition of `narrow` into `as_strided` reads
exactly the entries the model's `narrow` reads (`narrow_reads_same`). That two
orders of floating-point operations round the same way can't be proved in core
Lean, where `Float` arithmetic is opaque; the check runs them instead.

For linear algebra the defining properties are proved for every matrix, over
any field (M9). The proofs need matrix algebra, so they live in a separate
package, [`../aten-model-proofs`](../aten-model-proofs), which requires Mathlib
and compiles this package's `Linalg.lean` as it is; this package stays core
Lean. Its own workflow builds it and checks that no proof uses `sorry` and
that each rests only on Lean's three standard axioms.

- `luPLU_mul`: `P·L·U = A` for every `m × n` matrix, with `P` a permutation,
  `L` unit lower triangular and `U` upper triangular.
- `detMat_eq_det`: `detMat` is `Matrix.det`; so `detMat_mul`
  (`det(A·B) = det A·det B`) and `detMat_transpose` follow from Mathlib.
- `luSolve_mul`: `getrs` solves `A·X = B` for every invertible `A`, and
  `luSolveT_mul` (M10): the transposed `getrs` solves `Aᵀ·X = B`.
- `invMat_mul`, `invMat_eq_none_iff`: `inv` returns the two-sided inverse,
  and returns `none` exactly when `det A = 0`.
- `cholMat_lower`, `cholMat_isSome_iff` (M11): over ℝ, `potrf` returns a lower
  triangular `L` with a positive diagonal and `L·Lᵀ = A`, and it succeeds
  exactly when the symmetric `A` is positive definite. For this, `cholMat` is
  written over a `Sqrtish` scalar (a `Fieldish` with `sqrt` and a positivity
  test); the `Float` instance computes exactly what the old code did.
- `qr_complete`, `qr_reduced`, `orgqr_eq` (M12): over ℝ, Householder QR gives
  `Q·R = A` with `Qᵀ·Q = I` and `R` upper triangular, in both modes, and
  `orgqr` (behind `householder_product`) is the product of the reflectors.
  `geqrf`/`orgqr` are now written over `Sqrtish` too (with a sign test
  `nonneg`), with unchanged `Float` results.
- `eighSweeps_inv`/`_spectral`, `hestenesSweeps_factor`/`_orth` (M13): over ℝ
  the Jacobi loops keep `Vᵀ·S·V = A` (resp. `A = G·Vᵀ`) with `V` orthogonal;
  when they stop, `S = V·D·Vᵀ` (resp. `G` has orthogonal columns). The loops are
  written over a `Jacobish` scalar (abs, comparisons, tolerances) as folds of
  `eighStep`/`hestenesStep`; `Float` results are unchanged.
- `rat_*`: the model's own `Fieldish Rat` instance is `ℚ`'s field with
  `|a| > |b|` pivoting, so every law above holds for the code `Exact.lean`
  runs, on every rational matrix, not only the fixed ones it checks.

The theorems need two things of the pivot comparison (`PivotOK`): only a
nonzero entry can beat another, and any nonzero entry beats zero. Over
`Float` nothing is proved; rounding is checked against libtorch instead.

## Build

```bash
(cd ../torchproof && ./scripts/build-shim.sh)   # libtorch and the shim, once
lake build
.lake/build/bin/aten-model-check 1000
```

## Next

- **The forward decompositions that remain.** M5 to M7 cover 102 of about
  700 registered decompositions, and every backward one a CPU training step
  on Core ATen reaches. Most of the rest are forward rules for operations
  outside Core ATen.
- **More linear algebra proofs**: QR (`geqrf`) and the spectral routines'
  defining properties, in `aten-model-proofs`.

Each new operation gets an index rule here and a case in `Check.lean`.
