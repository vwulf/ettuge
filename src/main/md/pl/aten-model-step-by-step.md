# A Lean Model of libtorch, Step by Step: Core ATen, Tiers M1 to M13

*Started Dec 16, 2026 · Vishwas · work in progress*

> The code is in [`src/main/lean/aten-model`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/aten-model). Every result on this page comes from `aten-model-check`, which CI runs on each change. The check fails the build if any operation disagrees with libtorch. The model builds on [torchproof](torchproof-step-by-step), the Lean binding to libtorch.

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. A tensor is an index function](#s1)
- [2. Scalars, the way ATen computes them](#s2)
- [3. Broadcasting and the shape operations](#s3)
- [4. Checkpoint: 142 operations against libtorch](#s4)
- [5. What writing the model turned up](#s5)
- [6. What is proved and what is checked](#s6)
- [7. Tier M2: reductions, indexing and views](#s7)
- [8. Tier M3: the neural-network layer](#s8)
- [9. Tier M4: linear algebra](#s9)
- [10. Tier M5: PyTorch's decompositions](#s10)
- [11. Tier M6: the backward decompositions](#s11)
- [12. Tier M7: the rest of the backward table](#s12)
- [13. Tier M8: backward kernels, against the forward's derivative](#s13)
- [14. Tier M9: the linear algebra laws, proved](#s14)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

ProofFormer re-implemented Funcformer in Lean and then checked libtorch against it. This track does the same for libtorch's own operations. Each operation is written in Lean, following ATen's CPU kernel, and the model is checked against libtorch on random inputs. libtorch stays the implementation and keeps responsibility for float correctness and speed. The model says what each operation means, and the check says libtorch computes that.

libtorch's 2,666 bound operations reduce to about 180 *Core ATen* operations, and those reduce to about 50 primitives. Tier M1 covers elementwise operations, shape operations and factories: 142 in all. Tier M2 adds reductions, scans, sorting, indexing and strided views: 58 more. Tier M3 adds the neural-network layer: softmax, normalisation, convolution, pooling, resampling and losses, 56 more. Tier M4 adds linear algebra: products, factorisations, solvers and spectral operations, 48 more. All 304 agree with libtorch over 3,000 random cases each, and 174 of them agree bit for bit. Tier M5 then checks 58 of PyTorch's own decompositions, the Python rules a compiler uses to lower an operator to Core ATen, against libtorch and against the model; it found ten input domains where a decomposition computes something eager libtorch does not. Tier M6 does the same for 30 backward decompositions, against libtorch's backward kernels, and tier M7 for the 14 remaining ones a CPU training step reaches; it found that libtorch's max-pool backward writes outside its result. M2 is in [section 7](#s7), M3 in [section 8](#s8), M4 in [section 9](#s9), M5 in [section 10](#s10), M6 in [section 11](#s11), M7, the rest of the backward table, in [section 12](#s12), and M8, the convolution and upsampling backward kernels checked against the derivative of the model's forward, in [section 13](#s13). M9 proves the linear algebra laws (`P·L·U = A`, `A·X = B`, `A·A⁻¹ = I`, and the determinant's) for every matrix over any field, with Mathlib, in [section 14](#s14).

## 1. A tensor is an index function {#s1}

A tensor in the model is a shape and its entries in row-major order. Every operation is written as an index rule: for each output index, the input entries it reads. `tabulate s f` turns such a rule into the array.

One theorem makes that sound. Reading index `i` of `tabulate s f` gives `f i`:

```lean
theorem get_tabulate [Inhabited α] {s i : List Nat} (f : List Nat → α) (h : Valid s i) :
    (tabulate s f).get i = f i
```

Its proof rests on `unravel s (ravel s i) = i`: turning an index into a row-major offset and back returns the index. With `ext_get`, a tensor is determined by its shape and its entries. Each operation's spec is then the rule it was written with. The proofs are in core Lean, with no Mathlib, and every build checks them.

## 2. Scalars, the way ATen computes them {#s2}

Most elementwise operations are one libm call, and Lean's `Float` already has those. The rest are written out from ATen's kernels, because the point of the model is to say *which* formula libtorch uses:

- **`fmod`** is not in Lean, so it is computed exactly. Each step subtracts the largest `y·2ᵏ` that fits. By Sterbenz's lemma that subtraction is exact, and the remainder at least halves each step.
- **`erf` and `erfc`.** `erf` is a series whose terms are all positive, so nothing cancels. `erfc` is a continued fraction past 2, where `1 - erf` would cancel.
- **`expm1` and `log1p`** use Kahan's trick: the rounding error of `exp` or `log` cancels between the two halves.
- **`round`** rounds halves to even, which is C's `nearbyint`. Lean's `Float.round` rounds them away from zero instead.
- **`remainder` and floor division** follow Python's `%` and `//`. They are built on `fmod` exactly as ATen's `div_floor_floating` builds them.
- **`pow` with a scalar exponent** first checks for 2, 3, 0.5, −0.5, −1 and −2 and uses multiplication, `sqrt` or division for those, as ATen does. Only other exponents go to `pow`.
- **`lerp`** uses two formulas, chosen by the weight, so that both ends come out exact.

## 3. Broadcasting and the shape operations {#s3}

`broadcastShapes` is torch's rule. Shapes are aligned at their last axis. A missing leading axis counts as size 1, and an axis of size 1 stretches to match. The rule fails exactly where torch raises its error. `zipWith` reads each argument at its broadcast index, and `get_zipWithCore` states that.

The 32 shape operations first check their arguments the way ATen does, and return torch's error where torch raises one. Then each gives the input index that every output entry reads. The operations that only regroup axes (reshape, view, flatten, unflatten, squeeze and unsqueeze) keep the row-major data unchanged, and `data_reshape` proves it for reshape. That is exactly what torch does for a contiguous tensor.

## 4. Checkpoint: 142 operations against libtorch {#s4}

`aten-model-check` draws random inputs for each operation and runs the model and libtorch on them:

- **Values.** Ordinary values are mixed with the ones where libraries differ: ±0, ±∞, NaN, halves, 1e300, subnormals, and the points where `exp` overflows and underflows.
- **Shapes.** Shapes have rank 0 to 4. Some axes have size 1, and a few are empty.
- **Arguments.** Some arguments are invalid on purpose: dimensions out of range, repeated axes in a permutation, sizes that don't add up, and shapes that don't broadcast.
- **Errors.** If one side raises an error, the other must raise one too.
- **Values.** Otherwise the shapes must match, and every entry must be NaN on both sides, equal, or within `1e-14 + 1e-12·|torch|`.

```
$ .lake/build/bin/aten-model-check 1000
aten-model-check: 142 operations, 1000 seeds each, rtol 1.0e-12, atol 1.0e-14
ok   elementwise  sign                       agree 1000, both raise 0, max rel err 0
ok   elementwise  erf                        agree 1000, both raise 0, max rel err 1.6e-15
ok   elementwise  erfc                       agree 1000, both raise 0, max rel err 1.3e-13
ok   elementwise  round                      agree 1000, both raise 0, max rel err 0
ok   elementwise  clamp                      agree 1000, both raise 0, max rel err 0
ok   elementwise  remainder                  agree 973, both raise 27, max rel err 0
ok   elementwise  fmod                       agree 971, both raise 29, max rel err 0
ok   shape        reshape                    agree 976, both raise 24, max rel err 0
ok   shape        cat                        agree 735, both raise 265, max rel err 0
ok   shape        roll                       agree 817, both raise 183, max rel err 0
ok   shape        constant_pad_nd            agree 898, both raise 102, max rel err 0
…
elementwise: 101 of 101 operations agree with libtorch
shape: 32 of 32 operations agree with libtorch
factory: 9 of 9 operations agree with libtorch
all operations agree
```

(Rows are excerpted. The full run prints one row per operation.)

103 operations agree bit for bit, including all 32 shape operations. The rest differ by one or two units in the last place, because libtorch uses SLEEF's vectorised libm and the model uses glibc. A few differ by more:

- `erfc` at large x: 1.3e-13, from rounding x².
- `gelu` where `1 + erf` cancels: 1.5e-11.
- `lerp` and `addcmul`: 1e-13, because libtorch fuses the multiply-add.

## 5. What writing the model turned up {#s5}

The first run agreed on 133 of the 142 operations. Each disagreement was a fact about libtorch that the first draft of the model got wrong:

- **NaN.** `clamp` gives NaN when a *bound* is NaN, not only when the input is. `log1p(-∞)` is NaN, not −∞.
- **`roll`.** On an empty tensor, `roll` returns at once and never checks its dimensions.
- **0-dimensional tensors.** `transpose` and `flatten` still check their dimensions, against rank 1. `squeeze` still rejects a dimension listed twice.
- **`constant_pad_nd`.** It removes negative padding first, one side at a time. So padding `[1, -2]` on an axis of size 1 is an error, even though the final size would be 0.

Two behaviours stay outside the model on purpose:

- **libtorch's vectorised `fmod`.** For a divisor below 2⁻¹⁰²², SLEEF's `fmod` returns NaN, while libtorch's scalar loop returns the exact remainder. So for the same inputs, libtorch's answer depends on where the entry falls in the tensor. The model is C's `fmod`, and the checks skip those divisors.
- **The sign of a NaN.** Lean canonicalises NaNs in `Float.toBits`, so the model can't state `signbit` or `copysign` at NaN.

## 6. What is proved and what is checked {#s6}

**Proved:** the index facts. Each operation reads the entries its rule names, broadcasting reads the broadcast index, and regrouping axes moves no data. These proofs are in core Lean and are checked on every build.

**Checked against libtorch:** everything about values. That covers the scalar formulas, the argument checks and the edge cases.

**Not yet proved:** that a scalar function is right over the reals, for example that `erf` approximates the error function. That needs Mathlib, and it comes in a later tier for the operations where it matters.

The next tiers follow the roadmap:

- **M2:** reductions, indexing, gather and scatter, and strided views ([section 7](#s7)).
- **M3:** convolution, pooling, norms and softmax ([section 8](#s8)).
- **M4:** linear algebra, proving the defining property (for example, QR multiplies back to A).
- **M5:** checking PyTorch's decomposition table against the model.

## 7. Tier M2: reductions, indexing and views {#s7}

M2 adds 58 operations in two files.

**Reductions, scans and sorting** are in `Reduce.lean`. A reduction folds each output entry's *group*: the entries that differ from it only along the reduced axes, taken in row-major order. `get_reduceWith` states that. The `dim` argument works as in torch: none or `[]` means every axis, negative values count from the end, and listing an axis twice is an error.

On top of that, the model fixes which entry each operation picks:

- `argmax`, `max(dim)` and `median` take the first NaN if there is one, otherwise the first extreme value.
- `cummax` and `cummin` let a later entry win a tie.
- `sort` puts NaN last.

**Indexing** is in `Index.lean`:

- Reading operations are index rules: `gather`, `index_select`, `take`, and advanced indexing `x[i, :, j]`. When the index axes aren't adjacent, advanced indexing moves them to the front.
- Writing operations start from a copy of `self` and apply one update per index entry: `scatter` in all its variants, `index_add`, `index_put` and the rest.
- `as_strided` is the general view: entry `i` is storage entry `offset + Σ iₖ·strideₖ`.

```
$ .lake/build/bin/aten-model-check 1000
…
reduction: 38 of 38 operations agree with libtorch
indexing: 17 of 17 operations agree with libtorch
view: 3 of 3 operations agree with libtorch
all operations agree
```

libtorch adds in a different order from the model. It vectorises and uses several accumulators, so sums agree to rounding, not bit for bit. The checks allow `1e-13·Σ|x|`, and the worst seen is 1.1e-14 relative. 43 of the 58 operations agree bit for bit.

This tier's first run, and a later run with 3,000 seeds per operation, found these behaviours:

- **Infinite norms.** The ±∞ norms refuse an empty axis, because they have no identity.
- **Empty `self`.** On an empty `self`, `index_add` and `index_fill` skip checking the index values, but not in every case. `index_add` checks them when `self` has rank 1. `index_fill` fails when it views the index with `self`'s shape and that view isn't empty.
- **Advanced indexing** checks every index, even when the result is empty.
- **`logsumexp(x, dim=[])`** with `keepdim=False` fails in libtorch 2.15. It reduces every axis, then tries to add a `[1, …, 1]`-shaped max in place into a 0-dimensional result.
- **`diff` with `n = 0`** returns its input before checking `dim`.
- **`masked_fill`** broadcasts `self` up to the mask's shape.
- **tch's `scatter_reduce`** is the older `scatter(…, reduce="add"|"multiply")`. The newer two-argument op is bound as `_scatter_reduce`.

Where libtorch itself is nondeterministic, the checks avoid it:

- **Ties in sorting.** `sort`, `topk`, `kthvalue` and `median` draw distinct values, so the positions they return are unique.
- **Colliding writes.** `scatter`, `index_copy` and `put` without accumulation write to distinct targets.

The next tier, M3, builds convolution, pooling, normalisation and softmax on these reductions.

## 8. Tier M3: the neural-network layer {#s8}

M3 adds 56 operations in one file, `NN.lean`. Each is again an index rule, now over torch's `(N, C, *spatial)` layout. Most also accept an unbatched `(C, *spatial)` input, which the model handles by adding a batch axis of 1 and removing it afterwards.

- **Softmax** and **log_softmax** are a reduction along one axis followed by an elementwise map: subtract the max, exponentiate, divide by the sum.
- **Normalisation** reduces over a group and maps each entry by `(x − mean)·rstd·γ + β`. The operations differ only in the group: the trailing axes (layer_norm, rms_norm), one channel across the batch (batch_norm), a block of channels in one sample (group_norm), or one channel in one sample (instance_norm).
- **Convolution** is one rule for all of conv1d/2d/3d and their transposes. Output entry `(n, o, p)` sums `x[n, c, p·s − pad + k·d]·w[o, c, k]` over the input channels `c` in its group and the kernel offsets `k` that land inside the input. The transposed form runs the same arithmetic backwards: an output position collects the input positions `i` with `i·s − pad + k·d = p`.
- **Pooling** uses the same window arithmetic, including ceil mode, which drops a last window that would start in the right padding. Adaptive pooling uses the windows `[⌊oS/O⌋, ⌈(o+1)S/O⌉)`.
- **Resampling**: reflection and replication padding, nearest and linear upsampling, pixel_shuffle and its inverse, and im2col.
- **Losses** are elementwise terms followed by a `none`, `mean` or `sum` reduction. nll_loss and cross_entropy add class weights, `ignore_index` and label smoothing.

```
$ .lake/build/bin/aten-model-check 1000
…
nn: 47 of 47 operations agree with libtorch
loss: 9 of 9 operations agree with libtorch
all operations agree
```

libtorch computes convolutions through a matrix multiply and sums normalisation statistics in blocks, so these agree to rounding. The checks scale their tolerance by the size of the terms, as for M2's sums. Normalisation also allows an absolute 1e-10 after scaling, because in a group of nearly equal entries `x − mean` cancels. 20 of the 56 agree bit for bit.

Writing M3 against libtorch turned up these behaviours:

- **`binary_cross_entropy_with_logits`** is `(1 − y)·x − lw·log_sigmoid(x)`, where log_sigmoid's kernel is `min(x, 0) − log1p(e^(−|x|))`. The textbook stable form gives NaN at `x = −∞` in cases where libtorch gives −∞.
- **Empty groups.** layer_norm over an empty group gives mean 0 and a NaN reciprocal standard deviation. rms_norm refuses an empty `normalized_shape`, and its default `eps` is the dtype's machine epsilon.
- **Checks that live in Python.** "Expected more than 1 value per channel" is raised by `F.batch_norm` and `F.instance_norm`, not by ATen.
- **Unbatched input.** conv1d/2d/3d accept it, but the underlying `convolution` op does not.
- **Pooling.** Max pooling lets NaN win and keeps the first of equal maxima. A window that lies wholly in the padding still reports an index: its first position, stepped past the padding by the dilation. Of the pooling operations, only avg_pool3d checks that the unpadded input is at least the kernel size.
- **Nearest upsampling** computes its scale in single precision.
- **On an empty input,** pixel_shuffle still reshapes, while pixel_unshuffle returns the input unchanged.
- **nll_loss** on an unbatched input with no reduction gives a 0-dimensional result.

The next tier, M4, is linear algebra.

## 9. Tier M4: linear algebra {#s9}

M4 adds 48 operations in `Linalg.lean`. A tensor of shape `(*, m, n)` is a batch of `m × n` matrices, and the batch axes broadcast between arguments where torch broadcasts them.

**Products** are index rules, like everything before them: entry `(i, j)` of `A·B` is `Σₖ A[i, k]·B[k, j]`. `matmul` adds torch's rules for 1-D arguments (a row vector on the left, a column vector on the right, and that axis dropped again) and for batched ones. `tensordot`, `einsum`, `kron`, `multi_dot`, `matrix_power` and the `add*` family follow.

**Factorisations** are algorithms, so the model runs the textbook LAPACK one:

- LU is `getrf`, Gaussian elimination with partial pivoting. The pivot is the first entry of largest absolute value, and a zero pivot is recorded rather than divided by.
- Cholesky is `potrf`, column by column, reading only one triangle.
- QR is `geqrf`, Householder reflectors in LAPACK's sign convention, so `R`'s diagonal can be negative. `Q` is accumulated from the reflectors as `orgqr` does.
- `solve`, `inv`, `det`, `slogdet`, `lu_solve` and the triangular and Cholesky solves are built on these.

For the **spectral** operations the model uses Jacobi's method: cyclic Jacobi rotations for `eigh`, and one-sided Jacobi for the SVD. `pinv`, `matrix_rank`, the matrix norms, `cond` and `lstsq` follow from the SVD. LAPACK uses other algorithms here, but the eigenvalues and singular values are unique, so they're compared directly. The vectors are unique only up to the sign of each column, so the check turns the model's columns to point the same way as libtorch's before comparing.

```
$ .lake/build/bin/aten-model-check 3000
…
linalg: 48 of 48 operations agree with libtorch
all operations agree
```

LAPACK blocks its factorisations and BLAS blocks its products, so most of these agree to rounding, not bit for bit; 8 of the 48 agree exactly. How far rounding can move an answer depends on the matrix, so the checks scale their tolerance by its condition: `n·max|A|·max|A⁻¹|` for solves and inverses, and `‖A‖/gap` for eigenvectors, where `gap` is the smallest distance between eigenvalues.

**Exact checks.** LU, the solves, `inv` and `det` are written over any scalar with field operations, so the same code also runs on exact rationals. There nothing rounds, and `Exact.lean` checks on every build that `P·L·U = A`, `A·A⁻¹ = I`, `A·X = B` and `det(A·B) = det A·det B` hold exactly, on square, wide, tall and singular matrices. These are checks on fixed matrices. Tier M9 ([section 14](#s14)) proves the same properties for every matrix.

Writing M4 against libtorch turned up these behaviours:

- **`addmv` with an empty matrix** returns `β·self` without expanding it, so the result has `self`'s shape. libtorch warns that it resized its output.
- **Matrix norms on empty axes.** For a positive order the final max over an empty axis gives 0. A negative order raises.
- **Vector norms on empty tensors.** The +∞ norm and every negative norm refuse an empty axis. M2's model only refused ±∞; it now follows ATen's rule.
- **`linalg.cond`** of an empty matrix is 0, whatever its shape and order. For orders ±1 and ±∞, a singular matrix gives +∞.
- **`linalg.vecdot`** on two 1-D tensors calls `vdot` and ignores `dim`.
- **`linalg.vander`** reads a 0-dim `x` as `[x]`.
- **LU.** `pivot=False` is refused on the CPU, but only for a non-empty input, and `lu_factor` (unlike `lu`) raises on an exactly zero pivot.
- **`lstsq` with `gelsy`** returns empty residuals even for a tall full-rank `A`, and rank 0 when any dimension is 0.
- **Triangles.** `cholesky`, `eigh`, `solve_triangular`, `cholesky_solve` and `cholesky_inverse` read only one triangle; the checks put random values in the other to confirm it.
- **The binding.** tch binds an optional string argument as a plain string, so torchproof's `linalg_svd` always passes a `driver`, which the CPU refuses. The checks use the older `torch.svd`.

The next tier, M5, checks PyTorch's decomposition table against the model.

## 10. Tier M5: PyTorch's decompositions {#s10}

PyTorch keeps a table of *decompositions*: Python functions, in `torch/_decomp/decompositions.py` and `torch/_refs`, that rewrite an operator in terms of Core ATen ones. `torch.compile` and `torch.export` run the decomposed graph, not eager's kernel. So if a decomposition computes something else, a compiled model computes something else.

`Decomp.lean` writes 58 of them again, statement by statement, over the model's Core ATen operations, keeping the Python's order of operations. `silu` is `self * sigmoid(self)`; `gelu` is `a * 0.5 * (1 + erf(a * M_SQRT1_2))`, which is `((a·0.5)·(1 + erf(a·k)))` in that order; `narrow` is an `as_strided` view starting `stride(dim)·start` into the storage. Each one cites the Python function and line it follows, at v2.15. The check runs each twice:

- **against eager libtorch**, which asks whether the decomposition computes what eager computes and raises where eager raises;
- **against the model's own operation** from M1 to M4, which asks whether the model already *is* the decomposition.

```
$ .lake/build/bin/aten-model-check 3000
…
decomp: 58 of 58 operations agree with libtorch
decomp≡model: 48 of 48 operations agree with libtorch
```

Against the model, 43 of 48 agree bit for bit: the model was written from ATen's kernels, and most kernels compute the decomposition's formula in the decomposition's order. Against libtorch, 23 of 58 agree bit for bit and the rest agree to rounding. `hardsigmoid` has two decompositions: the one in `_decomp`, `clamp(clamp(x + 3, min=0), max=6) / 6`, is bit for bit eager, and the one in `_refs`, `clamp(x / 6 + 0.5, 0, 1)`, is up to 7.3e-13 away.

The "58 of 58" holds outside ten input domains where a decomposition and eager libtorch really differ. The check knows each domain, counts the cases in it as known divergences, and fails on any other disagreement:

- **`logsumexp(x, dim=[])` without keepdim.** Eager raises; the decomposition returns the value in a `[1, …, 1]` tensor.
- **`var_mean` with ±∞.** Eager's Welford update makes the mean NaN when a group holds an infinity; the decomposition's mean is `sum / n`, ±∞, which is also what eager `mean` gives.
- **`addmv` with empty operands.** With an `m × 0` matrix eager returns `self` unbroadcast and the decomposition broadcasts it. With a `0 × k` matrix the decomposition returns `β·self` whatever its shape, where eager raises.
- **`baddbmm`** adds `self` by broadcasting, so a `self` that eager refuses gives a larger result; with `β = 0` it never looks at `self`.
- **`binary_cross_entropy`** doesn't check that the input is in `[0, 1]`, so it returns NaN where eager raises.
- **`margin_ranking_loss`'s reference** refuses a target of another rank, as Python's `F.margin_ranking_loss` does; aten broadcasts it.
- **`native_layer_norm` over an empty shape** saves mean NaN (`0/0`), where eager saves 0.
- **`roll`** checks its dims before returning an empty tensor; eager returns first.
- **`embedding`** with a 2-D or larger index uses `weight[indices]`, which wraps negative indices; eager raises.

**Proofs.** Views are where a decomposition can read the wrong entry, so the proofs are about strides. A contiguous tensor's own strides put every index at its row-major offset:

```lean
theorem offsetOf_strides : ∀ (s i : List Nat), i.length = s.length →
    offsetOf i (strides s) = (ravel s i : Int)
```

so `as_strided(shape, stride(), 0)` is the identity view. From that and `ravel_shift`, `narrow_reads_same` proves that the `as_strided` decomposition of `narrow` reads, for every output index, the entry the model's `narrow` reads. That two orders of floating-point operations round alike can't be proved in core Lean, where `Float` arithmetic is opaque, so for the arithmetic decompositions the check is the evidence.

## 11. Tier M6: the backward decompositions {#s11}

Training runs a backward graph, and a compiler lowers it with the same table: `tanh_backward`, `gelu_backward`, `native_layer_norm_backward` and the rest are Python functions in `torch/_decomp/decompositions.py`. `Backward.lean` writes 30 of them the way M5 wrote the forward ones: the activation backwards, the loss backwards, the view backwards (through `slice_scatter`, `select_scatter` and `diagonal_scatter`, which it adds to the vocabulary), `embedding_dense_backward`, the softmax backwards, and the layer-norm and batch-norm backwards with their weight and bias gradients.

Each runs against libtorch's eager backward. For 25 of them that is the ATen backward kernel itself, called through torchproof. tch doesn't bind the softmax and normalisation backwards, so those four go through libtorch's autograd: run the forward op on leaves, take `sum(y · g)`, call `backward()`. The derivative of that sum hands the op's backward exactly `g`, so autograd computes the same backward kernel on the same input.

```
$ .lake/build/bin/aten-model-check 3000
…
backward: 30 of 30 operations agree with libtorch
```

It found these:

- **`hardsigmoid_backward` uses a float32 constant.** libtorch's kernel multiplies by `1.0f / 6.0f`, single precision, even for doubles, so its gradients are off by 2.98e-8 relative. The decomposition multiplies by the double `1/6` and is the more accurate of the two.
- **NaN inputs.** Six backward decompositions are a `where` on a comparison, and any comparison with NaN is false, so they return the other branch. `elu_backward` (from the input or the result) and `hardswish_backward` give a finite gradient where eager gives NaN; `hardtanh_backward` gives `g` where eager gives 0; `logit_backward` with `eps` gives 0 where eager gives NaN; `smooth_l1_loss_backward` multiplies by `sign(NaN) = 0` where eager gives NaN.
- **Underflow times infinity.** `mish_backward` with an infinite gradient at `x ≈ −745` keeps a subnormal derivative and returns ±∞, where eager's rounds to 0 and gives NaN.

The check counts these seven as known divergences and fails on anything else. Outside them everything agrees to rounding; the largest is `native_batch_norm_backward` at 2.4e-8, where `x − mean` cancels.

## 12. Tier M7: the rest of the backward table {#s12}

`BackwardNN.lean` writes the backward decompositions M6 left out that a CPU training step on Core ATen can reach, 14 of them: the activations that carry state (`_prelu_kernel`, `rrelu_with_noise`, `native_dropout`), the losses (`soft_margin_loss`, `nll_loss`, `nll_loss2d`), group and RMS normalisation, `max_pool2d_with_indices_backward`, the reflection-pad backwards in one, two and three dimensions, `unfold_backward` and `col2im`. Each follows the Python statement by statement. The reflection-pad backward, for instance, adds the gradient's centre into the input and then walks every border region with `itertools.product`, as the Python does, rather than using a shortcut that would be easier to write and harder to compare.

Convolution and upsampling aren't here because there is nothing to port: their backwards have no Python decomposition. They are ATen kernels, and a compiler either calls them or differentiates the forward.

```
$ .lake/build/bin/aten-model-check 3000 backward
…
max_pool2d_with_indices_backward agree 2028, both raise 921, known divergence 51
```

It found these:

- **libtorch's max-pool backward writes outside its result.** With dilation, a pooling window can lie entirely in the padding. libtorch's forward then returns −∞ and an index past the end of the input plane: a 1×6 input with a 2×2 kernel, stride 2×1, padding 1 and dilation 2 gives indices 7, 6, 7, 8, 9, 10. The model's forward agrees bit for bit. Given those indices, the decomposition's `scatter_add` raises "index out of bounds". Eager `max_pool2d_with_indices_backward` doesn't check: it writes past its result and corrupts the heap, and the process later aborts or segfaults. The check counts this as a known divergence and never sends those indices to eager. It is reported upstream as [pytorch/pytorch#211042](https://github.com/pytorch/pytorch/issues/211042).
- **`nll_loss_backward` trusts its targets.** The forward rejects a target out of range, but the eager backward doesn't check again, and an out-of-range target aborted the process. The check draws valid targets only.
- **An infinite gradient in `nll_loss` and `nll_loss2d`.** The decomposition scatters −1 at each target and multiplies the whole tensor by `g`, so every other entry becomes `0·∞ = NaN`. Eager writes only at the targets.
- **`soft_margin_loss_backward` at `x·t < −709`.** Eager computes `z/(1+z)` with `z = ∞` and gets NaN. The decomposition gives the limit.
- **`unfold_backward` of an empty 0-dim input.** The decomposition's `squeeze` keeps the size-0 axis, so it returns shape `[0]` where eager returns a 0-dim tensor.

Outside these five, all 14 agree, nine of them bit for bit.

The convolution and upsampling backward kernels are checked in [section 13](#s13).

## 13. Tier M8: backward kernels, against the forward's derivative {#s13}

Convolution and upsampling have no backward decomposition. Their backwards are ATen kernels: `convolution_backward`, `upsample_nearest{1,2,3}d_backward`, and `upsample_linear1d_backward`, `upsample_bilinear2d_backward` and `upsample_trilinear3d_backward`. With no Python to follow, the reference has to come from the model itself.

Every one of these forwards is linear in each argument taken alone: convolution in its input (weight fixed), in its weight (input fixed) and in its bias, and upsampling in its input. The derivative of a linear map is the map, so column `k` of the Jacobian is the forward applied to the unit tensor `eₖ`, and the backward of an output gradient `g` is `grad[k] = ⟨g, f(eₖ)⟩`. `Kernel.vjp` computes exactly that from the model's forward and nothing else:

```lean
def vjp (f : T Float → Except String (T Float)) (s : List Nat) (g : T Float) :
    Except String (T Float) := do
  let mut d := Array.mkEmpty (numel s)
  for k in [0:numel s] do
    let col ← f (basis s k)
    d := d.push (dot col.data g.data)
  return ⟨s, d⟩
```

The input and weight gradients of convolution differentiate the bias-free convolution (the bias only shifts it), and the bias gradient differentiates `b ↦ convolution(0, 0, b)`. `Kernel.lean` also writes each backward directly, as the transpose of the forward's index rule: walk the outputs in row-major order and add `g[o]` times each coefficient the forward read into the entry it read it from. That is what the ATen kernels do, in their own order, and what a training step on the model would call.

The check holds both to the derivative. libtorch's convolution kernels go through autograd on `conv1d` to `conv3d` and `conv_transpose1d` to `conv_transpose3d`, with all three gradients, since tch doesn't bind `convolution_backward`; the upsampling kernels are called directly. The 3-d upsampling forwards, which M3 hadn't checked, join the forward cases.

```
$ .lake/build/bin/aten-model-check 1000 kernel
ok   kernel       conv1d backward            agree 991, both raise 9, max rel err 1.7e-13
ok   kernel       conv2d backward            agree 981, both raise 19, max rel err 1.3e-12
ok   kernel       conv3d backward            agree 966, both raise 34, max rel err 2.4e-12
ok   kernel       conv_transpose1d backward  agree 983, both raise 17, max rel err 3.9e-13
ok   kernel       conv_transpose2d backward  agree 972, both raise 28, max rel err 7.5e-13
ok   kernel       conv_transpose3d backward  agree 946, both raise 54, max rel err 1.3e-12
ok   kernel       upsample_nearest1d_backward agree 1000, both raise 0, max rel err 0
ok   kernel       upsample_nearest2d_backward agree 1000, both raise 0, max rel err 0
ok   kernel       upsample_nearest3d_backward agree 1000, both raise 0, max rel err 0
ok   kernel       upsample_linear1d_backward agree 1000, both raise 0, max rel err 9.7e-14
ok   kernel       upsample_bilinear2d_backward agree 1000, both raise 0, max rel err 4.1e-13
ok   kernel       upsample_trilinear3d_backward agree 1000, both raise 0, max rel err 1.2e-12
```

All twelve agree, and this tier found no bugs. Nearest upsampling is bit for bit: each input gradient is a sum of copies of `g`, added in the same order. Convolution and linear upsampling agree to rounding, since libtorch sums through a matrix multiply; the worst is 2.4e-12 relative, within the tolerance scaled by the size of the terms. The kernels also agree on what they reject: both sides raise on the same geometries (a kernel wider than the padded input, output padding not smaller than stride or dilation).

Two limits. Gradients are drawn finite: with ±∞ in `g`, the Jacobian's structural zeros become `0·∞ = NaN` on one side and not on the other, which says nothing about either kernel. And the check is only as strong as its tolerance, so it was tested against itself: perturbing one linear-interpolation weight by one part in 10⁷, or one term of `vjp`'s dot product, makes all twelve fail.

## 14. Tier M9: the linear algebra laws, proved {#s14}

M4's linear algebra is written over any scalar with field operations, and `Exact.lean` checks its laws exactly on fixed rational matrices. M9 proves them for every matrix. The proofs need matrix algebra, so they live in their own package, [`aten-model-proofs`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/aten-model-proofs), which requires Mathlib and compiles the model's `Linalg.lean` unchanged. The model itself stays core Lean.

The code is imperative: `luFactor` and the triangular solves are `for` loops over mutable arrays, as LAPACK's are. The first step is to turn each loop into a fold of one step function (`luFactor_eq`, `triSolveVec_eq`), and to say what one step does to each entry. Then:

- **`P·L·U = A`** (`luPLU_mul`), for every `m × n` matrix. The invariant after `k` steps: `L`'s first `k` columns times `U`'s first `k` rows, plus the untouched lower-right block, is `A` with its rows permuted by the swaps so far. A zero pivot leaves its column alone, which the invariant allows because the column below the diagonal is already zero.
- **`detMat` is the determinant** (`detMat_eq_det`). The swaps form a permutation whose sign is `luSign`, `L` has determinant 1, and `U`'s is the product of its diagonal. So `det(A·B) = det A·det B` and `det Aᵀ = det A` follow from Mathlib's.
- **The triangular solves solve** (`triSolveVec_lower`, `triSolveVec_upper`). Forward substitution: after `k` columns the first `k` equations hold, and the rest have had the first `k` unknowns moved to the right. Back substitution is the same from the bottom up.
- **`getrs` solves `A·X = B`** (`luSolve_mul`) for every invertible `A`: `A·X = P·L·(U·X) = P·(L·Y) = P·Pᵀ·B = B`.
- **The transposed `getrs` solves `Aᵀ·X = B`** (`luSolveT_mul`, tier M10). It solves `Uᵀ·Y = B` and `Lᵀ·Z = Y`, then applies the row swaps back to front, which undoes `P`: `Aᵀ·X = Uᵀ·Lᵀ·Pᵀ·P·Z = B`.
- **Cholesky** (`cholMat_lower`, `cholMat_isSome_iff`, tier M11). `potrf` needs a square root, so its code is now written over a scalar with one; on `Float` it computes exactly what it did, and the check against libtorch gives the same results. Over the reals, whenever it returns a factor `L` of a symmetric `A`, `L` is lower triangular with a positive diagonal and `L·Lᵀ = A` (and `Uᵀ·U = A` for the upper variant). It returns one exactly when `A` is positive definite. If a pivot `aⱼⱼ − Σ Lⱼₖ²` were not positive, the vector `x = (w, 1, 0, …)` with `Lⱼᵀ·w = −(row j of L)` would give `xᵀ·A·x = aⱼⱼ ≤ 0`.
- **Householder QR** (`qr_complete`, `qr_reduced`, tier M12). `geqrf` and `orgqr` are now written over the same scalar class, and on `Float` they compute exactly what they did. Over the reals, each `larfg` reflector `H = I − τ·v·vᵀ` satisfies `τ²·vᵀv = 2τ`, so `H` is symmetric with `H·H = I`, and it sends its column to `(…, β, 0, …, 0)` with `β = ∓‖x‖`. `geqrf` keeps `H₀⋯Hₜ₋₁·Tₜ = A`, where `Tₜ` is the working array with the stored reflectors read as zeros, and `orgqr` multiplies the reflectors out. So in both modes `Q·R = A`, `Qᵀ·Q = I` and `R` is upper triangular.
- **Jacobi `eigh` and `svd`** (`eighSweeps_spectral`, `hestenesSweeps_factor`, tier M13). The two Jacobi loops are now written over a scalar with an absolute value, comparisons and tolerances. On `Float` they compute exactly what they did. Over the reals, with tolerance 0, each step multiplies by a plane rotation `J` with `Jᵀ·J = I`. The `eigh` angle solves `t² + 2θt − 1 = 0`, and that equation is what makes the rotated `(p, q)` entry exactly zero. So after any number of sweeps, `Vᵀ·S·V = A` with `V` orthogonal. If the loop stops because a sweep rotated nothing, `A` is diagonal and `S = V·D·Vᵀ`. For `svd`, `G = A·V` with `V` orthogonal (so `A = G·Vᵀ`), and once it stops the columns of `G` are orthogonal. Neither loop is proved to converge within its 100 sweeps; the theorems say what holds when it does.
- **`inv` is the inverse** (`invMat_mul`, `invMat_eq_none_iff`). `info` records a zero on `U`'s diagonal, and `det A` is ± the diagonal's product, so `inv` returns `none` exactly when `det A = 0`, and otherwise an `X` with `A·X = X·A = I`.

The theorems hold for any field whose pivot comparison satisfies two conditions: only a nonzero entry can win, and a nonzero entry beats zero. The model's own `Fieldish Rat` instance is `ℚ`'s field structure with pivoting by `|a| > |b|`, which meets both, so each law is restated for it (`rat_luPLU_mul`, `rat_luSolve_mul`, `rat_invMat_mul` and the rest). What `Exact.lean` checks on a handful of matrices now holds for all of them. Over `Float` nothing is proved: there the check against libtorch stands.

The package's workflow builds it, fails if any proof uses `sorry`, and prints each theorem's axioms; all rest on Lean's three standard ones (`propext`, `Classical.choice`, `Quot.sound`).

