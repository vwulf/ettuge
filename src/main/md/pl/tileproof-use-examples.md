# Use Case: Writing GPU Kernels with tileproof

*Dec 19, 2026 · Vishwas*

> The code is in [`src/main/lean/tileproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tileproof), and every example below, with the Triton it prints to and its results, is in the generated [gallery](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/GALLERY.md). The paper is [tileproof: a Tile Language in Lean, Printed as Triton and Metal](tileproof-paper.pdf) (PDF, draft), and its proofs are written out in mathematical notation in [a companion](tileproof-proofs.pdf) (PDF, draft). The two earlier use cases ran on libtorch's kernels: [ProofFormer on libtorch](torchproof-use-proofformer) and [Coursework on libtorch](torchproof-use-coursework). This one writes the kernels.

## Summary {#summary}

torchproof runs a model on libtorch's kernels. The next step on the path to Triton is writing kernels, and a Triton kernel computes every address by hand and guards it with a mask that nothing checks.

**The problem** has three parts:

- Can a kernel be written in Lean about as easily as in Triton?
- Can its memory safety be proved once, for every kernel and every shape, instead of per kernel?
- Do the kernels compute the right numbers, in Lean and as printed Triton?

**The approach.** tileproof is a small tile language in core Lean. Its one restriction is that memory is reached only through a *block*: a matrix, a corner and a block size, masked by the matrix's own shape. A kernel can't form an address, so the theorems about blocks cover every kernel. Kernels are written with `tile_kernel`, which checks names and shapes when Lean builds them. Fifteen small examples, each showing one idea, are run against plain Lean loops on random shapes. Their printed Triton runs on the CPU under Triton's interpreter.

**The result.** All sixteen suites agree: the fifteen examples and a ProofFormer block run as six launches. The elementwise kernels are exact and the rest agree to rounding, 1.1 × 10⁻¹³ at worst. The memory properties are proved. So is the one piece of algebra in the kernels, the online softmax, over ℝ with Mathlib.

## 1. Writing a kernel {#s1}

```lean
/-- `out = x + y` on vectors stored as `1 × N` rows. -/
tile_kernel vadd [B] (x : [1, N]) (y : [1, N]) (out : [1, N]) where
  grid (cdiv N B, 1)
  let c : index := pid 0 * B
  out[0 +: 1, c +: B] := x[0 +: 1, c +: B] + y[0 +: 1, c +: B]
```

`[B]` is a block size, so `vadd 32` is a kernel. `x[0 +: 1, c +: B]` is the `1 × B` block of `x` at `(0, c)`. In an expression it is a load. Left of `:=` it is a store. Either way the mask comes from `x`'s declared shape `[1, N]`, and the printed Triton carries it:

```python
_t2 = tl.load(x_ptr + _r0[:, None] * N + _c1[None, :],
              mask=(_r0[:, None] < 1) & (_c1[None, :] < N), other=0.0)
```

The last program's block runs past `N`. Its extra lanes read 0 and store nothing. That is proved: `loadFrom_get` says a lane reads the matrix entry or 0, and `storeInto_read_not_mem` says a store changes nothing outside its block.

## 2. Checkpoint: what the build refuses {#s2}

`tile_kernel` tracks every tile's shape symbolically in the block sizes. The build fails, at the offending piece of syntax, on mistakes such as these:

```lean
out[pid 0 * B +: B, 0 +: 1] := t              -- t is a B × B block
-- error: store into the block: expected B × 1, got B × B

acc := rowSum (acc + x[0 +: B, k +: B])     -- acc was bound as zeros [B, B]
-- error: updating acc: expected B × B, got B × 1

out[0 +: B, 0 +: B] := x
-- error: x is a matrix; load a block of it, x[r +: br, c +: bc]
```

Eleven of these errors are pinned with `#guard_msgs` in `DSLErrors.lean`. If a check goes missing or its message changes, the build breaks.

## 3. The farm: one idea per kernel {#s3}

| Kernel | Shows | Worst vs reference |
| --- | --- | --- |
| `vadd`, `axpy`, `relu2d`, `clamp`, `outer`, `transpose`, `diff` | 1-D and 2-D grids, broadcasting a scalar, a column against a row, swapped and shifted blocks | 0 |
| `matmul` | `dot` in a loop over the inner dimension | 8.0e-15 |
| `rowStats` | two reductions in one loop; `maskCols` so padding can't win a max | 1.1e-13 |
| `rowSoftmax` | a whole row in one block | 2.2e-16 |
| `softmaxLoop` | rows wider than a block: online statistics, then a second pass | 2.2e-16 |
| `layerNorm` | masked mean and variance, `sqrt`, scale and shift | 2.7e-15 |
| `sqErr` | a reduction of a difference to one number per row | 5.7e-14 |
| `linearBiasRelu` | ProofFormer's MLP, `x wᵀ + b` and `relu` fused | 7.1e-15 |
| `attentionRes` | fused attention; the score matrix is never stored | 4.4e-16 |

Each example has a reference written as plain Lean loops over indices, with no blocks, and a generator of random shapes. `tileproof-check 500` runs 500 seeds of each in Lean's interpreter. Seed 0 is the 1 × 1 case, and sizes go up to 70 (300 for vectors), so blocks are partial in both directions and loops take several steps. The first 24 cases of every suite, 384 in all, are replayed on the printed Triton under `TRITON_INTERPRET=1`. That needs no GPU and no torch: a 40-line numpy `Buffer` class stands in for a tensor. CI regenerates the gallery and fails if it changed.

## 4. Checkpoint: do the checks catch mistakes? {#s4}

Two mutations were tried:

- **Letting the attention kernel's key mask through 16 more columns.** 372 comparisons fail, by up to 3.9.
- **Dropping `maskCols` from `rowStats`.** Zero padding can then win the maximum of a negative row. The build fails at a `#guard` on one fixed case.

The second mutation is a bug the proofs allow. The padded load is in bounds and reads 0, exactly as proved, but 0 is the wrong padding for a maximum. That is why both halves are needed: proofs for memory, checks for values.

## 5. The online softmax, proved {#s5}

```lean
tile_kernel softmaxLoop [BM BN] (x : [N, M]) (out : [N, M]) where
  grid (cdiv N BM, 1)
  let r : index := pid 0 * BM
  let m := full [BM, 1] -∞
  let l := zeros [BM, 1]
  for j in range(0, M, BN) do
    let s := maskCols j M -∞ x[r +: BM, j +: BN]
    let m_new := max m (rowMax s)
    l := l * exp (m - m_new) + rowSum (exp (s - m_new))
    m := m_new
  for j in range(0, M, BN) do
    out[r +: BM, j +: BN] := exp (x[r +: BM, j +: BN] - m) / l
```

The first loop never sees a whole row. When a block raises the maximum, the sum so far is rescaled by `exp(m − m_new)`. `attentionRes` does the same, and also rescales its weighted sum of values. Whether that is right is algebra, not indexing, so it is proved over ℝ in [`tileproof-proofs`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tileproof-proofs):

- **The running sums stay right.** After any sequence of blocks, with *any* shifts, `l = Σ exp(s − m)` and `acc = Σ exp(s − m)·v` (`run_inv`).
- **The result is softmax.** `l⁻¹·acc` is the softmax average of the values. The second pass's `exp(s − m)/l` is the softmax weight (`result_eq_softmax`, `normalized_shift_free`).
- **The maximum only prevents overflow.** Correctness holds for any shifts. With the running maximum, every factor the kernel exponentiates is at most 1 (`factors_le_one`).

## 6. Carrying the earlier use case down to kernels {#s6}

The first torchproof use case ran ProofFormer's block on libtorch. Here the same block runs as six tileproof launches:

1. three `linear`s for the queries, keys and values;
2. `attentionRes`;
3. `linearBiasRelu`;
4. `linearBiasRes`.

Each launch binds matrices by name, and the sizes are read off the matrices. Binding by name came from a bug the checks caught. Moving the kernels to `tile_kernel` changed their size order, and the hand-written launches still used the old one, so the interpreter's shape check failed on the first case.

Over 500 seeds, the block's output agrees with ProofFormer's `Flat` backend to 6.2e-15 in Lean and to 2.7e-15 as Triton. torchproof's chain already ties `Flat` to the proved block.

## 7. What is proved and what is checked {#s7}

| Property | How it is known |
| --- | --- |
| Every access is in bounds, for every kernel and shape | proved (`offset_lt`); the interpreter indexes with that proof |
| Distinct lanes write distinct entries; grids and loops cover each index once | proved (`offset_inj`, `covered_once`, `range_covers`) |
| Loads read the entry or 0; stores write only their block | proved (`Semantics.lean`) |
| The online softmax computes softmax | proved over ℝ (`tileproof-proofs`) |
| Names and shapes | checked when Lean builds the kernel |
| Each kernel's numbers | checked, 500 seeds, against plain Lean |
| The printed Triton | checked, 384 cases, CPU interpreter |
| The printed Triton IR, compiled from Lean | 384 cases replayed on the optimised IR; cubins byte-identical to Triton's own driver |
| The printed Metal | checked on an Apple M1 GPU, 500 seeds of every suite, Float32, worst 1.7e-6 |
| The compiled kernels on an NVIDIA GPU | checked on an A100, all 45 suites, 2,160 cases, worst 3.2e-15 in Float64 and 1.7e-6 in Float32 |
| Speed on NVIDIA | level with Triton written by hand on an A100: 0.84 to 1.07 times its time over seven kernels ([results](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tileproof#results-on-an-a100)) |

The same IR now also prints Triton IR, which a Lean driver compiles to cubins with no Python, and Metal, which runs on a Mac's GPU from Lean; the [paper](tileproof-paper.pdf) has both (sections 6 and 7), and the run on an NVIDIA A100 (section 14). Since this page was written, tileproof has gained 29 kernels for the layers of [lmproof](lmproof-paper.pdf)'s models, checked on random shapes and on public checkpoints; the paper covers those too. Next on the path: faster exact Float32 attention, where XLA is still ahead, and calling the kernels from torch. The [roadmap](../Essays/lean-stack) has the rest.
