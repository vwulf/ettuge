# tileproof: a tile language for GPU kernels, printed as Triton

Roadmap phase **T7** on the Funcformer tensor path. Kernels are written in a
small Lean IR in the style of Triton (one program per point of a launch grid,
each working on blocks of a few matrices). A Lean interpreter gives the IR its
meaning, the bounds theorems hold for every kernel at every shape, and an
emitter prints the kernels as Triton Python, which CI runs under Triton's CPU
interpreter (`TRITON_INTERPRET=1`). A second emitter prints them as Triton IR
(TTIR), which Triton compiles to a cubin with no Python kernel source; CI
compiles every kernel that way and replays the cases on the IR Triton
optimised. Correctness never needs a GPU.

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
- `TileProof/Semantics.lean`: what the accesses do, for every shape.
  `loadFrom_get`: lane `(i, j)` of a loaded block is the matrix entry at
  `(r0 + i, c0 + j)` when that is inside the matrix and `0` when it is not.
  `storeInto_read_mem`, `storeInto_read_not_mem`: a store writes each in-bounds
  lane to its own entry and changes nothing outside its block. `range_covers`:
  `for j in range(lo, hi, step)` reaches each column in exactly one iteration.
  With `covered_once` these give the property a blocked kernel is written for:
  each output entry is written by one program, in one lane, with that lane's value.
- [`../tileproof-proofs`](../tileproof-proofs) (Mathlib, its own workflow): the
  online softmax of `attentionRes` and `softmaxLoop`, written over ℝ, computes
  softmax whatever shifts the blocks use, and with the running maximum never
  exponentiates a positive number.
- `TileProof/Interp.lean`: the interpreter. `Mat` carries the proof that its
  buffer holds `rows * cols` floats, and `Mat.read` and `Mat.write`, the only
  functions that touch a buffer, index it with `offset_lt`. So the type checker
  has accepted every memory access the interpreter can make. A masked-off lane
  reads `0` and writes nothing (`read_of_not_lt`, `write_of_not_lt`), as
  `tl.load(…, mask, other=0.0)` and `tl.store(…, mask)` do.
- `TileProof/Triton.lean`: the emitter. A block access prints the same address
  and mask as `Mat.read`; every other operation goes to its own line. Tiles are
  `tl.float64` and float scalars are annotated `tl.float64`.
- `TileProof/TTIR.lean`: the TTIR emitter, pinned to triton 3.9.0. Each
  kernel becomes an MLIR module with one `tt.func`: tiles are
  `tensor<R×C×f64>`, sizes `i32`, matrices `!tt.ptr<f64>`. A block access is
  the same address and mask as above (`tt.make_range`, `tt.expand_dims`,
  `arith.cmpi slt`, `tt.addptr`, then `tt.load`/`tt.store` with the mask and
  `other = 0`); `rowSum`/`rowMax` are `tt.reduce` with `arith.addf`/`maxnumf`;
  a `for` is an `scf.for` whose `iter_args` are the tiles the body updates.
  Float constants print as their 64 bits, so any literal is exact.
- `TileProof/Compile.lean`, `CompileMain.lean`: `tileproof-compile`, Triton's
  NVIDIA compiler driver in Lean (below), with `native/tileproof-llvm.cpp`.
- `TileProof/DSL.lean`: `tile_kernel`, a command in the spirit of MiniLean's
  `mini_def` (see below). Lean's parser reads the kernel, the elaborator checks
  every name and shape, and it defines the `Kernel`.
- `TileProof/DSLErrors.lean`: eleven kernels with one mistake each, and the
  error `tile_kernel` must report for each, pinned with `#guard_msgs`.
- `TileProof/Kernels.lean`, all written with `tile_kernel`:
  - `linear`, `linearBiasRelu`, `linearBiasRes`: `x Wᵀ`, then optionally
    `+ b`, `relu`, `+ res`, fused before the one store. Output tiled `BM × BN`,
    a loop over the inner dimension in steps of `BK`.
  - `attentionRes`: fused attention, `res + softmax(q kᵀ / scale) v`. One
    program per `BM` queries streams the keys and values in blocks of `BN` with
    the online softmax (running row maximum and denominator, the output
    rescaled when the maximum grows), so the score matrix is never stored. Keys
    past the end are masked to `-∞`.
- `TileProof/Examples.lean`, `TileProof/Farm.lean`: the example farm, fifteen
  small kernels, one idea each (vector add, a 2-D grid, broadcasting, transpose,
  shifted loads, matmul, row reductions, softmax in one block and across blocks,
  layer norm, …), each with a reference written as plain Lean loops and a
  generator of random shapes. [GALLERY.md](GALLERY.md) shows each kernel's
  source, the Triton it prints to and its results; it is generated, and CI
  checks it is current.
- `TileProof/Block.lean`: ProofFormer's tensor block (`BlockT.run`) as six
  launches: three `linear`s for `q`, `k`, `v`; `attentionRes`;
  `linearBiasRelu`; `linearBiasRes`. A launch binds the kernel's matrices and
  floats by name, and the sizes are read off the matrices' shapes
  (`Launch.resolve`), so no argument list is written by hand.
- `TileProof/Case.lean`: a test case (matrices, launches, outputs next to their
  references) and its JSON for the Triton harness.
- `TileProof/Check.lean`, `Main.lean`: `tileproof-check`, every suite.
- `scripts/triton-check.py`: replays the cases on the printed kernels.
- `scripts/ttir-check.py`: compiles each printed TTIR module to a cubin and
  replays the cases on it (see below).

## Writing a kernel

```lean
/-- `out = x wᵀ` for `x : N × I`, `w : O × I`. -/
tile_kernel linear [BM BN BK] (x : [N, I]) (w : [O, I]) (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc
```

This defines `linear : Nat → Nat → Nat → Kernel`; `linear 16 16 16` prints as
the Triton function `linear_16x16x16`.

- `[BM BN BK]` are block sizes. `(x : [N, I])` is a matrix; `N` and `I` become
  size arguments. `(scale : Float)` is a float argument.
- `m[r +: br, c +: bc]` is the `br × bc` block of `m` at `(r, c)`, masked by
  `m`'s shape: a load in an expression, a store left of `:=`.
- `let t := e` binds a tile; `t := e` updates it. `let r : index := pid 0 * BM`
  names an index expression.
- Tile operations: `+ - * /` (broadcasting), `max`, `min`, `exp`, `relu`,
  `sqrt`, `trans`, `dot`, `dotT` (`a bᵀ`), `rowMax`, `rowSum`, `zeros [r, c]`,
  `full [r, c] v`, `maskCols c0 lim fill a`. Floats: numbers, `∞`, `-∞`.
- It also defines `name.source`, the kernel's text, which the gallery prints.

The elaborator checks, at build time and at the offending syntax:

- every name is in scope and used as what it is (a matrix only through a block,
  a block size only where a size is expected, no program ids in the grid);
- every shape, symbolically in the block sizes: broadcasting, `dot`/`dotT`
  inner widths, a store's tile against its block, and an update against the
  shape the tile was bound with, so loop-carried values keep their shapes;
- `t := e` needs a `let t` first, and `let` doesn't rebind; tiles bound in a
  loop body don't escape it.

Launches used to pass sizes by position. Moving the kernels to `tile_kernel`
changed the size order to the order of first appearance (`N, I, O` for
`linear`), and the launches still passed `N, O, I`. The interpreter's shape check
caught it at once, and launches now bind by name and read the sizes off the
matrices, so the order can't be wrong.

## Running it

```
lake build                                   # theorems and build-time #guards
.lake/build/bin/tileproof-check 500 out 24   # every suite; writes out/
pip install triton==3.9.0 numpy
TRITON_INTERPRET=1 python scripts/triton-check.py out
python scripts/ttir-check.py out             # TTIR → cubin, and the cases on the TTIR
```

`tileproof-check SEEDS DIR N` runs seeds `0 … SEEDS - 1` of every suite: the
ProofFormer block and the fifteen examples. For the block, seed 0 is the block
of ProofFormer's own suite (`d = 4`, `k = 3`, `h = 5`, `n = 6`) and the others
draw `d, k ≤ 40` and `h, n ≤ 48`; it compares three stages with ProofFormer's
`Flat` backend (`qs`, `ys = x + attention`, the block's output). For the
examples, seed 0 is the 1 × 1 case and the others draw sizes up to 70 (300 for
vectors, 150 for the looped softmax), so blocks are partial in both directions
and loops take several steps. It writes the printed kernels, the first `N`
cases of every suite (every float as its 64 bits) and `GALLERY.md`.

The harness needs no torch: Triton's interpreter reads arguments through
`data_ptr()` and a few storage methods, which `Buffer` in the script provides
over a numpy array.

Results on the cloud container's CPU: every suite over 500 seeds in the Lean
interpreter, and the first 24 cases of each (384 in all) under Triton's CPU
interpreter.

| Suite | Lean interpreter vs reference | Triton vs Lean interpreter | Triton vs reference |
| --- | --- | --- | --- |
| ProofFormer block (output) | 6.2e-15 | 2.7e-15 | 2.7e-15 |
| vadd, axpy, relu2d, clamp, outer, transpose, diff | 0 | 0 | 0 |
| matmul | 8.0e-15 | 3.6e-15 | 5.3e-15 |
| rowStats (sums; maxima exact) | 1.1e-13 | 5.7e-14 | 8.5e-14 |
| rowSoftmax | 2.2e-16 | 1.1e-16 | 1.7e-16 |
| softmaxLoop | 2.2e-16 | 1.1e-16 | 2.2e-16 |
| layerNorm | 2.7e-15 | 8.9e-16 | 1.6e-15 |
| sqErr | 5.7e-14 | 1.4e-14 | 5.7e-14 |
| linearBiasRelu | 7.1e-15 | 2.7e-15 | 5.3e-15 |
| attentionRes | 4.4e-16 | 4.4e-16 | 4.4e-16 |

The elementwise kernels are exact. The rest differ by rounding: blocked sums
add in a different order from the references' plain loops, and the fused
kernels subtract a running maximum where the references don't.

Mutation checks: letting the attention kernel's key mask through 16 more
columns makes 372 of the comparisons fail, up to 3.9 off. Dropping `maskCols`
from `rowStats` (so zero padding can win the maximum of a negative row) fails
the build, at the farm's build-time `#guard`.

## Triton IR without Python

`tileproof-check … out` also writes `out/ttir/NAME.ttir`, each kernel printed
straight to Triton IR. `scripts/ttir-check.py out` then, for every kernel:

1. parses and verifies it with Triton's MLIR and runs Triton's TTIR pass
   pipeline over it (`make_ttir`: canonicalise, combine, CSE, …), into
   `out/ttir-opt/`. `triton.compile` skips that stage for a `.ttir` file, so a
   kernel written in Python would otherwise get passes this one doesn't;
2. compiles the result with `triton.compile(path, target=GPUTarget("cuda", 80,
   32))` to PTX and a cubin (`out/cubin/`). This needs no GPU: the wheel ships
   `ptxas`;
3. replays every case of `cases.json` on the optimised TTIR with a small numpy
   interpreter for the operations it contains, and compares each stage with
   the Lean interpreter and the reference.

So a cubin is produced from Lean's output with no Python kernel source, and
what is checked numerically is the IR Triton itself parsed and optimised (for
example `acc + dot a b` has become one `tt.dot` with an accumulator). All 24
kernels compile; the 384 cases agree as closely as under `TRITON_INTERPRET`:
0 for the elementwise kernels, at most 8.5e-14 (rowStats sums) elsewhere.
Letting `maskCols` keep one column too many fails 310 comparisons, up to 0.68
off.

Here the driver is Python (`triton.compile`), because the pip wheel has no
`triton-opt` binary; the next section is the other option. The IR is Triton's internal format, so it is pinned to
3.9.0; a Triton upgrade may need the printer updated, which this check will
show. A cubin entry point takes two hidden scratch pointers after the
kernel's own arguments, which a launcher would pass.

## Compiling with no Python: the Lean driver

Triton's compiler is C++: MLIR pass pipelines from Triton IR through TritonGPU
IR to the LLVM dialect, then LLVM's O3 pipeline and NVPTX code generator, then
NVIDIA's `ptxas`. Its Python driver (`backends/nvidia/compiler.py`) decides
which passes run, in what order and with which options, and calls the C++
through bindings. `TileProof/Compile.lean` is that driver in Lean, for 3.9.0
and sm_8x, and `tileproof-compile` runs it on every printed kernel:

- the `make_ttir`, `make_ttgir` and `make_llir` pass pipelines, written out as
  textual MLIR pipelines exactly as Triton's own pass managers print them, run
  by `triton-opt` (Triton's tool, built from source) with locations kept, so
  line info points at the `.ttir` file;
- the LLVM steps (translate to LLVM IR, data layout, libdevice, O3 with
  Triton's struct-phi pass, NVPTX assembly) run in `tileproof-llvm`
  (`native/tileproof-llvm.cpp`). In Triton these are C++ functions behind the
  Python bindings, using passes stock `opt` and `llc` don't have, so this is
  that C++ with the bindings taken off;
- `make_ptx`'s post-processing, `make_cubin`'s `ptxas` command line and the
  launch metadata (name, warps, shared memory, scratch) are in Lean.

```
scripts/build-triton-tools.sh WORK [LLVM_PREFIX]     # triton-opt, tileproof-llvm
.lake/build/bin/tileproof-compile out --triton-opt WORK/bin/triton-opt \
  --tileproof-llvm WORK/bin/tileproof-llvm --ptxas PTXAS --libdevice libdevice.10.bc
```

`scripts/compile-compare.py` then compiles every kernel again with Triton's
Python driver and checks that the three pipelines are the same strings and
that each kernel's PTX, cubin and metadata are identical; the
`tileproof-compile` workflow does both in CI.

Result: all 24 kernels compile, and for every one the PTX, the cubin and the
launch metadata are byte for byte what Triton's Python driver produces; the
three pipelines are the same strings. Compiling all 24 takes about 7 s.

Where Python still appears: Triton's CMake runs its `build_helpers.py` at
configure time, and CI installs the wheel only to get `ptxas` and
`libdevice.10.bc` (and for the comparison). Building the tools takes about 35
minutes on a GitHub runner with Triton's prebuilt LLVM, then is cached; with
LLVM built from source (`LLVM_PREFIX`, commit `b010a18d`, NVPTX and AMDGPU
targets, lld, since `triton-opt` registers the AMD passes too) it takes about
three hours on 4 cores.

## Not yet

- **Speed.** Compiling ahead of time, loading the kernels as a torch custom op
  and coming within a stated factor of a hand-written Triton kernel needs an
  NVIDIA GPU. `tl.dot` on `float64` needs sm80 or newer; a `float32` path would
  also need the TF32 setting pinned.
- **Index widths.** Addresses are computed in Triton's default `int32`, so
  matrices are limited to 2³¹ entries.
- **Proofs about values.** The theorems are about memory (in bounds, covered
  once, loads and stores) and, over ℝ, the online softmax algorithm. Nothing
  connects a whole kernel's Float result to a real-number specification; that is
  what the farm's checks measure.
- **Launching the cubins.** A CUDA driver shim (`cuModuleLoadData`,
  `cuLaunchKernel`) to run them from Lean needs an NVIDIA GPU to test.
- **T8**, Metal from the same IR, needs the Mac.
