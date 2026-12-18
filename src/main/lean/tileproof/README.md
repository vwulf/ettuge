# tileproof: a tile language for GPU kernels, printed as Triton

Roadmap phase **T7** on the Funcformer tensor path. Kernels are written in a
small Lean IR in the style of Triton (one program per point of a launch grid,
each working on blocks of a few matrices). A Lean interpreter gives the IR its
meaning, the bounds theorems hold for every kernel at every shape, and an
emitter prints the kernels as Triton Python, which CI runs under Triton's CPU
interpreter (`TRITON_INTERPRET=1`). Correctness never needs a GPU.

Core Lean only. Like [proofformer-torch](../proofformer-torch), it compiles the
ProofFormer modules it needs (the reference block and the `Flat` backend)
straight from [`../proofformer`](../proofformer) and never fetches Mathlib.

## Layout

- `TileProof/IR.lean`: integer expressions (program ids, launch sizes, loop
  counters), tile expressions (masked block loads, broadcasting arithmetic,
  `exp`, `relu`, `dot`, `dotT` for `a bᵀ`, row max and sum, column masks) and
  statements (assignment, masked block stores, `for` over a range). Memory is
  touched only through a `Block`: a matrix argument, a corner and a block size,
  masked by the matrix's own `rows × cols`. No kernel can form a raw address.
- `TileProof/Bounds.lean`: the theorems, over `Nat` alone so they hold for every
  matrix size, block size and grid.
  - `offset_lt`: when the mask `r < R ∧ c < C` holds, the address
    `r * C + c` is inside the `R × C` buffer. `offset_inj`: distinct entries
    have distinct addresses.
  - `covered_once` (from `owner_lt`, `mem_owner`, `owner_unique`): a grid of
    `cdiv R b` programs gives every row `r < R` to exactly one program,
    `r / b`. The same lemmas cover `for j in range(0, M, b)`. So each output
    entry is stored once and programs never write the same place, which is what
    lets Triton run them in any order.
- `TileProof/Interp.lean`: the interpreter. `Mat` carries the proof that its
  buffer holds `rows * cols` floats, and `Mat.read` and `Mat.write`, the only
  functions that touch a buffer, index it with `offset_lt`. So the type checker
  has accepted every memory access the interpreter can make. A masked-off lane
  reads `0` and writes nothing (`read_of_not_lt`, `write_of_not_lt`), as
  `tl.load(…, mask, other=0.0)` and `tl.store(…, mask)` do.
- `TileProof/Triton.lean`: the emitter. A block access prints the same address
  and mask as `Mat.read`; every other operation goes to its own line. Tiles are
  `tl.float64` and float scalars are annotated `tl.float64`.
- `TileProof/Kernels.lean`:
  - `linear`: `x Wᵀ`, optionally `+ b`, `relu`, `+ res`, fused before the one
    store. Output tiled `bm × bn`, a loop over the inner dimension in steps of
    `bk`.
  - `attention`: fused attention, `softmax(q kᵀ / scale) v`, optionally
    `+ res`. One program per `bm` queries streams the keys and values in blocks
    of `bn` with the online softmax (running row maximum and denominator, the
    output rescaled when the maximum grows), so the score matrix is never
    stored. Keys past the end are masked to `-inf`.
- `TileProof/Block.lean`: ProofFormer's tensor block (`BlockT.run`) as six
  launches: three `linear`s for `q`, `k`, `v`; `attention` with the residual;
  `linear` with bias and `relu`; `linear` with bias and the residual.
- `TileProof/Check.lean`, `Main.lean`: `tileproof-check`.
- `scripts/triton-check.py`: replays the cases on the printed kernels.

## Running it

```
lake build                                   # theorems and build-time #guards
.lake/build/bin/tileproof-check 500 out 100  # interpreter vs Flat; writes out/
pip install triton==3.9.0 numpy
TRITON_INTERPRET=1 python scripts/triton-check.py out
```

`tileproof-check SEEDS DIR N` runs seeds `0 … SEEDS - 1`. Seed 0 is the block
of ProofFormer's own suite (`d = 4`, `k = 3`, `h = 5`, `n = 6`); the others draw
`d, k ≤ 40` and `h, n ≤ 48`, so there are several blocks per axis and several
loop steps, and partial blocks everywhere. It compares three stages with
ProofFormer's `Flat` backend (`qs`, `ys = x + attention`, the block's output),
and writes the printed kernels and the first `N` cases, every float as its 64
bits.

The harness needs no torch: Triton's interpreter reads arguments through
`data_ptr()` and a few storage methods, which `Buffer` in the script provides
over a numpy array.

Results on the cloud container's CPU:

| Check | Cases | Worst difference |
| --- | --- | --- |
| Lean interpreter vs Flat, `qs` | 500 | 1.8e-15 |
| Lean interpreter vs Flat, `ys` (attention) | 500 | 2.4e-15 |
| Lean interpreter vs Flat, block output | 500 | 6.2e-15 |
| Triton (interpreted) vs Lean interpreter, block output | 100 | 3.6e-15 |
| Triton (interpreted) vs Flat, block output | 100 | 5.3e-15 |

The differences are rounding: `Flat`'s softmax is `exp(x / scale) / Σ`, while
the fused kernel subtracts a running maximum and rescales.

A mutation check: letting the attention kernel's key mask through 16 more
columns makes 372 of the comparisons fail, up to 3.9 off.

## Not yet

- **Speed.** Compiling ahead of time, loading the kernels as a torch custom op
  and coming within a stated factor of a hand-written Triton kernel needs an
  NVIDIA GPU. `tl.dot` on `float64` needs sm80 or newer; a `float32` path would
  also need the TF32 setting pinned.
- **Index widths.** Addresses are computed in Triton's default `int32`, so
  matrices are limited to 2³¹ entries.
- **Proofs about values.** The theorems are about memory: in bounds, covered
  once. That the online softmax equals the softmax is not proved (it would be
  over ℝ, with Mathlib); the checks above are where that is tested.
- **T8**, Metal from the same IR, needs the Mac.
