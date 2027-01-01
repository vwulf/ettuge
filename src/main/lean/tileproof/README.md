# tileproof: a tile language for GPU kernels, printed as Triton and Metal

Roadmap phases **T7** and **T8** on the Funcformer tensor path. Kernels are written in a
small Lean IR in the style of Triton (one program per point of a launch grid,
each working on blocks of a few matrices). A Lean interpreter gives the IR its
meaning, the bounds theorems hold for every kernel at every shape, and an
emitter prints the kernels as Triton Python, which CI runs under Triton's CPU
interpreter (`TRITON_INTERPRET=1`). A second emitter prints them as Triton IR
(TTIR), which Triton compiles to a cubin with no Python kernel source; CI
compiles every kernel that way and replays the cases on the IR Triton
optimised. Correctness never needs a GPU. A third prints them as Metal
Shading Language, which `tileproof-metal` runs on an Apple GPU from Lean
([below](#metal-from-the-same-ir-t8)).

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
- `TileProof/Interp.lean`: the interpreter, total (loops run
  `cdiv (hi - lo) step` iterations, statements recurse structurally) and
  generic in the scalar type: anything with the operations the IR names
  (`Scalar`: `+ - * /`, a comparison, `exp`, `sqrt`, zero, float literals).
  `Float` is the instance every check runs (`Mat`, `Tile`, `Env`, `Mem`, `Arg`
  are its versions); the 500-seed checks, the gallery and all 384 printed
  cases came out bit for bit the same after the change. `MatOf` carries the
  proof that its buffer holds `rows * cols` entries, and `read` and `write`,
  the only functions that touch a buffer, index it with `offset_lt`. So the
  type checker has accepted every memory access the interpreter can make. A
  masked-off lane reads `0` and writes nothing (`read_of_not_lt`,
  `write_of_not_lt`), as `tl.load(…, mask, other=0.0)` and `tl.store(…, mask)` do.
- `TileProof/Exact.lean`, `TileProof/KernelsExact.lean`,
  `TileProof/AgainstHlo.lean`: **whole kernels, proved.** Over any scalar type
  with exact arithmetic (`Exact`: `+` associative and commutative with unit
  `0`, `*` commutative with `0` absorbing), `linear`, `linearBiasRelu` and
  `linearBiasRes` compute `x Wᵀ`, `relu(x Wᵀ + b)` and `res + (x Wᵀ + b)`
  at every entry, for every shape and every block size (`linear_run`, …):
  the inner loop leaves the blocked sum in the accumulator, the blocks past
  the inner dimension add the masked zeros, and every output entry is stored
  by its owner program with that value. `AgainstHlo` states the same results
  against [jaxproof](../jaxproof)'s `Hlo` programs for those operations, the
  ones it runs on XLA: `MatOf.dense out N O = Hlo.eval (linear w x)`, and so
  on (`linear_eq_hlo`, `linearBiasRelu_eq_hlo`, `linearBiasRes_eq_hlo`; the
  build pins their axioms with `#print axioms`). A `#guard` runs
  `linearBiasRes` on the integers at ragged shapes and compares with
  `Hlo.eval` exactly. On `Float` the kernel and XLA add in different orders,
  so there the agreement stays tested.
- `TileProof/AttentionExact.lean`, `TileProof/SoftmaxExact.lean`,
  `TileProof/AttentionHlo.lean`: **the fused attention kernel, proved.**
  `attentionRes_eq_hlo`: over any scalar type with exact arithmetic, an
  exponential and `-∞` (`ExactSoftmax`: an `fin` predicate for ordinary
  numbers, `exp (-∞ - a) = 0`, `exp (a - b) exp (b - c) = exp (a - c)`, and
  the field laws that cancel `exp (-m)`), for every shape and block size with
  `K ≤ BK`, `0 < D ≤ BD` and at least one key, `attentionRes` computes
  jaxproof's `add res (mix (softmaxRows scale (scores q k)) v)`, which
  exponentiates the scores with no shift and no mask. The proof is in two
  halves: the kernel's run is a per-row recurrence (`attentionRes_run`), and
  the recurrence, whatever maxima the blocks raise, is softmax
  (`row_inv`, `attOut_eq`), the core-Lean counterpart of
  [`../tileproof-proofs`](../tileproof-proofs)'s Mathlib theorem, stated about
  the kernel's own recurrence. Standard axioms only, pinned with
  `#print axioms`. With this, all four kernels of the block have whole-output
  theorems against jaxproof. `TileProof/SoftmaxModel.lean` shows the laws are
  consistent (so the theorem is not vacuous): the four-element field `𝔽₄`,
  with `{0, 1}` as the ordinary numbers and `ω` as `-∞`, is an
  `ExactSoftmax`. Its two `Float` literal facts need `native_decide`; no
  theorem uses that file.
- `TileProof/BlockExact.lean`: **the whole block, proved.**
  `blockProgram_eq_spec`: over any `ExactSoftmax` scalars, at every shape with
  at least one token and ordinary inputs, `runProgram` of `blockProgram` (the
  six launches, with arguments resolved by name and outputs written back) leaves
  under `out` exactly ProofFormer's `Block.run` with softmax and ReLU. The
  proof follows `runProgram` launch by launch (`step_linear`,
  `step_attention`, `step_relu`, `step_res`), gets jaxproof's trace of
  `BlockT.run` (`block_eq_hlo`, by `rfl` once each kernel's output is
  rewritten) and ends with jaxproof's `eval_run_block`. For this, the launch
  program (`LaunchOf`, `runProgram`) is generic in its scalars like the
  interpreter, the kernel theorems also give the output's shape, and
  `blockFor` is a bounded loop with `le_blockFor`.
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
- `TileProof/Metal.lean`, `TileProof/MetalFast.lean`: the Metal Shading
  Language emitters (T8, below), plain and fast.
  `TileProofMetal/Run.lean`, `native/tileproof-metal.m`, `MetalMain.lean`:
  `tileproof-metal`, which compiles the printed kernels and runs them on an
  Apple GPU from Lean.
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
- `TileProof/Decoder.lean`: the kernels a Llama-style decoder needs beyond
  `linear`: `rmsnorm` (a row per block), `rope` (the "rotate half" layout,
  a program per head, two loads at the head's halves), `causalAttention`
  (one head, the online softmax with a `0`/`-∞` mask matrix added to the
  scores, since the IR masks only by column), `swiglu`, `addMat`, `scaleMat`.
  They are in the farm, so CI prints and checks them like every other kernel,
  and [`../lmproof-tile`](../lmproof-tile) runs lmproof's whole decoder (A1,
  LoRA, SmolLM2-135M) as launches of them.
- `TileProof/Encoder.lean`: what a BERT encoder adds: `addRow` (a bias row)
  and `gelu`, the erf GELU with no `erf` and no select in the IR: the series
  and the continued fraction both run as loops on every entry, on clamped
  inputs, and are blended by 0/1 masks built from `relu` and `min`. In the
  farm too; `lmproof-tile` runs BERT with them, `Examples.layerNorm` and
  `causalAttention` with an all-zero mask.
- `TileProof/Ssm.lean`: what Mamba adds. `causalConv` (a loop over the taps),
  `silu`, and `softplus` with no `log`: `relu x + 2 artanh(e/(2 + e))`,
  `e = e^{−|x|}`, by 30 series terms, masked to `x` past the threshold.
  `ssmSteps` makes one state's steps; the recurrence `h_t = a_t h_{t−1} + b_t`
  is a chunked scan, the shape of lmproof's proved `Mamba.scanDC`:
  `scanChunk` scans each chunk of steps from zero and writes its total,
  `scanExcl` scans the totals in order, and `scanFix` composes the state
  before each chunk onto its prefixes. The farm's `scanFix` case runs all
  three against the step-by-step recurrence (8.9e-16, Triton the same).
  `addMulRow` and `mulCol` read the states out. `lmproof-tile` runs
  Mamba-130M with them.
- `TileProof/Delta.lean`: what Gated DeltaNet adds. `l2norm`, `sigmoidMul`,
  `deltaGates` (`g = −exp(A_log) · sp`, `β = σ(b)`), and the gated delta rule
  chunked, one head per program, the shape of lmproof's proved
  `DeltaNet.chunked`: `deltaChunk` runs each chunk of tokens from a zero
  state by rank-one updates and keeps its prefix maps, `deltaCarry` runs the
  chunk totals in order, and `deltaFix` applies the state before each chunk.
  Matrix-vector products are broadcasts and `rowSum`, so no `dot` has a
  dimension of 1. The farm's `deltaFix` case runs all three against the
  token-by-token recurrence (4.4e-16, Triton the same). `lmproof-tile` runs
  Qwen3.5-0.8B's first four layers with them.
- `TileProof/Dit.lean`: what the diffusion transformer adds. `modulate`
  (adaLN: a LayerNorm with no weights, then `· (1 + scale) + shift` from
  rows) and `geluTanh` (`tanh z = 1 − 2/(e^{2z} + 1)`, as the IR has `exp`).
  `lmproof-tile` runs Stable Diffusion 3's transformer with them.
- `TileProof/Egnn.lean`: what the equivariant graph network adds.
  `graphNorm` (`torch_geometric`'s graph-mode LayerNorm: the statistics of a
  whole array laid out as one row, in passes), `rowNorm` (each row's length)
  and `coors` (`CoorsNorm` times the position weight, with a floor on the
  length). `lmproof-tile` runs owkin's VN-EGNN with them.
- `TileProof/Evoformer.lean`: `mulMat`, the entrywise product, which the
  Evoformer's gates need. With `Decoder.causalAttention` (the pair bias as its
  mask), `Examples.matmul` (the triangle products) and `Examples.relu2d`,
  `lmproof-tile` runs ESMFold's first trunk block.
- `TileProof/Examples.lean`, `TileProof/Farm.lean`: the example farm, fifteen
  small kernels, one idea each (vector add, a 2-D grid, broadcasting, transpose,
  shifted loads, matmul, row reductions, softmax in one block and across blocks,
  layer norm, …) plus the six decoder kernels and the two encoder kernels, each with a reference written as plain Lean loops and a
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

`tileproof-compile DIR --list FILE …` compiles only the kernels `FILE` names,
each for the number of warps beside it, which is how `tileproof-cuda` (next)
asks for its kernels.

## On an NVIDIA GPU, from Lean

`tileproof-cuda` (`CudaMain.lean`) launches the compiled kernels from Lean with
no Python, through a small C shim (`native/tileproof-cuda.c`) over NVIDIA's
driver, which it loads when it runs. It needs no CUDA toolkit. The cubins are
for `sm_80`, so the GPU is an A100; another `sm_8x` runs them too, an H100
(`sm_90`) does not.

```
scripts/build-cuda-shim.sh && lake build tileproof-cuda
.lake/build/bin/tileproof-cuda print out/cuda      # no GPU: the kernels to compile
python scripts/cuda-cubins.py out/cuda             # no GPU: ours and the hand-written ones
.lake/build/bin/tileproof-cuda check out/cuda      # every suite, f64 and f32, against the interpreter
.lake/build/bin/tileproof-cuda bench out/cuda      # timed against Triton written by hand
```

`scripts/gpu-session.sh OUT` does all of it on an empty machine, then
[jaxproof](../jaxproof)'s checks and the same block through XLA.
`MOCK=1 scripts/gpu-session.sh OUT` rehearses it with no GPU.

**What is compared.** `scripts/cuda_hand.py` has the seven timed kernels as one
would write them in Triton Python, with and without edge masks. Both sides go
through the same compiler, the same launcher, and the same choice of block sizes
and warps, and each is reported at its fastest. The time is the GPU's own, from
events around the launches. Every timed output is checked. The gate proposed for T7
is 1.2 times the hand-written kernel with masks.

**What made it unfair before.** Comparing the PTX showed two things that Triton's
Python front end does and our printed IR did not, and `TTIR.Variant` now has both:

- *Alignment.* Triton's launcher notices that pointers and sizes are multiples of
  16 and compiles a version that uses wide loads. Ours used narrow ones. The
  `aligned` variant makes the same promise, and the launcher refuses sizes that
  break it.
- *TF32.* `tl.dot` on `f32` rounds its inputs to 10 bits of mantissa by default,
  to use the A100's matrix hardware. Ours were exact and used scalar
  multiply-adds. Both sides are now timed both ways, against tolerances to match
  (`1e-4` exact, `2e-3` TF32).

**`f32`.** The same kernel with its types and constants narrowed
(`Kernel.ttirAs`). `gelu` and `softplus` build 0/1 masks with a scalar of
`1e300`, which in `f32` is infinity and gave `NaN`; the launcher now keeps a
finite scalar finite. `ttir-check.py out 1e-5 --f32 out/cuda` replays every case
on the `f32` IR.

**With no GPU.** `native/mock-cuda.c` stands in for the driver
(`TILEPROOF_CUDA=.lake/cuda/libmockcuda.so`). It checks that each kernel is in
its cubin and takes the parameters it is given, then computes the seven timed
kernels as plain C loops, so it tests the launcher, the arguments and the
comparison. It does not run the cubins, and its times mean nothing.

### Results on an A100

One session on Dec 31 2026 (A100-SXM4-80GB, driver 595.112, CUDA 13.2).

**Every kernel is right.** All 45 suites agree with the interpreter and the
references, 24 seeds each in `f64` and in `f32` (2160 cases). The worst difference
is 3.2e-15 in `f64` and 1.7e-6 in `f32`.

**They are as fast as Triton written by hand.** Microseconds a launch, each at its
fastest blocks and warps, from the first of two runs; the last column is ours
(aligned) over by hand, in both runs. It stays between 0.84 and 1.07, inside the
proposed gate of 1.2.

| Kernel | Shape | Type | Ours | Ours, aligned | By hand | By hand, no masks | Ratio |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `vadd` | N = 2²⁴ | f64 | 226 | 226 | 226 | 226 | 1.00, 1.00 |
| `vadd` | N = 2²⁴ | f32 | 118 | 116 | 116 | 116 | 1.00, 1.00 |
| `matmul` | 2048³ | f64 | 1090 | 947 | 966 | 955 | 0.98, 0.98 |
| `matmul` | 2048³ | f32 | 1130 | 992 | 994 | 982 | 1.00, 1.00 |
| `matmul` | 2048³ | f32, TF32 | 369 | 208 | 214 | 202 | 0.97, 0.84 |
| `softmaxLoop` | 4096 × 4096 | f64 | 406 | 303 | 307 | 305 | 0.99, 0.99 |
| `softmaxLoop` | 4096 × 4096 | f32 | 157 | 134 | 134 | 133 | 1.00, 1.00 |
| `linear` | 4096 × 64 → 64 | f64 | 9.9 | 9.3 | 9.5 | 9.5 | 0.98, 0.98 |
| `linear` | 4096 × 64 → 64 | f32 | 18 | 15 | 15 | 15 | 0.98, 0.99 |
| `linear` | 4096 × 64 → 64 | f32, TF32 | 7.3 | 5.9 | 5.9 | 5.7 | 1.00, 1.02 |
| `attentionRes` | 4096 tokens, d = 64 | f64 | 689 | 650 | 720 | 746 | 0.90, 0.91 |
| `attentionRes` | 4096 tokens, d = 64 | f32 | 1151 | 1063 | 1077 | 1073 | 0.99, 0.99 |
| `attentionRes` | 4096 tokens, d = 64 | f32, TF32 | 183 | 114 | 123 | 119 | 0.93, 0.93 |
| `linearBiasRelu` | 4096 × 64 → 256 | f64 | 19 | 18 | 18 | 23 | 0.96, 0.96 |
| `linearBiasRelu` | 4096 × 64 → 256 | f32 | 31 | 28 | 26 | 27 | 1.07, 1.07 |
| `linearBiasRelu` | 4096 × 64 → 256 | f32, TF32 | 13 | 10 | 11 | 10 | 0.97, 0.97 |
| `linearBiasRes` | 4096 × 256 → 64 | f64 | 22 | 16 | 17 | 16 | 0.97, 0.98 |
| `linearBiasRes` | 4096 × 256 → 64 | f32 | 47 | 37 | 38 | 36 | 0.98, 0.98 |
| `linearBiasRes` | 4096 × 256 → 64 | f32, TF32 | 11 | 10 | 9.7 | 9.3 | 1.06, 1.06 |
| **one block, six launches** | 4096 tokens, d = 64 | f64 | 760 | 711 | 782 | 815 | 0.91, 0.92 |
| **one block, six launches** | 4096 tokens, d = 64 | f32 | 1283 | 1173 | 1186 | 1181 | 0.99, 0.99 |
| **one block, six launches** | 4096 tokens, d = 64 | f32, TF32 | 228 | 152 | 162 | 156 | 0.95, 0.95 |

- At the *same* blocks and warps, over the 100 pairs that take 100 µs or more, the
  median ratio is 0.99 in both runs. The worst pair is 1.23.
- The alignment promise matters: without it the same kernels take 1.26 to 1.29 times
  as long in the median, and `matmul` in TF32 1.8 times at its fastest.
- Exact `f32` products are slower than `f64` ones here. The A100's matrix hardware
  takes `f64` and TF32 but not full `f32`, which runs on the ordinary units.

**Against XLA.** The same block through [jaxproof](../jaxproof), compiled by XLA
from one whole-array program, checked against the same reference:

| Type | Ours, six launches | XLA |
| --- | --- | --- |
| f64 | 711 µs | 822 µs |
| f32, exact products | 1173 µs | **680 µs** |
| f32, TF32 products | **152 µs** | 355 µs |

The two are not timed alike: ours adds up the GPU's own time for each launch,
with no gaps between them, and XLA's is one run seen from the CPU, which
includes starting it. At these sizes that is a small part of the difference but not
nothing. XLA is faster at exact `f32`, so our attention kernel, which is nearly all
of that time, has room there.

The first try stopped halfway: one hand-written kernel without masks was given a
block wider than its output, wrote past the end and took the GPU's context down.
The masked kernels cannot do that (`offset_lt`). The timings now skip such blocks.
Every run is in [`results/a100-2026-12-31`](results/a100-2026-12-31), in whole
microseconds (the timings now keep nanoseconds).

## Metal, from the same IR (T8)

Triton has no Metal backend, so tileproof prints Metal Shading Language itself:
`TileProof/Metal.lean` reads the same tile IR as the Triton and TTIR printers,
one printer per target.

- **One threadgroup per program.** A launch of grid `(g0, g1)` dispatches
  `g0 × g1` threadgroups; `pid 0`, `pid 1` are the threadgroup's position. The
  threads of a group share every tile operation: each is one loop over the
  lanes of its result (thread `tid` takes lanes `tid, tid + nt, …`) followed by
  a threadgroup barrier. So the result doesn't depend on the group's size, and
  with one thread it is the interpreter's order exactly.
- **Tiles in threadgroup memory**, an array per bound tile, with the `k`-th
  temporary of every statement sharing one array. The printer adds them up and
  refuses a kernel over 32 KiB (every Apple GPU from the M1 on has that much);
  the largest here, `layerNorm` at `16 × 64`, needs 29 KiB.
- A block access prints the address and the mask of `Mat.read`, as the other
  printers do, so `offset_lt` covers it; a store writes only where the mask
  holds and is followed by a device-memory barrier.
- Everything else is written as the interpreter evaluates it: sums from the
  first index up, `max` as `a < b ? b : a`, `relu` as `x < 0 ? 0 : x`, `exp`
  and `sqrt` from `metal::precise`, compiled in Metal's safe math mode, so the
  masked `-∞` padding behaves the same.
- **Float32.** Metal has no 64-bit floats, so the matrices go to the GPU
  rounded to `float` and come back widened; the check is
  `|gpu - x| / max(1, |x|) ≤ 1e-5` against both the interpreter and the
  reference.

`tileproof-metal` compiles each printed kernel with Metal's runtime compiler
(`newLibraryWithSource`, so only the Command Line Tools are needed, not Xcode)
through a small Objective-C shim, `native/tileproof-metal.m`, called from Lean
over the FFI. It replays every case's launches on the GPU, the same launches
(`Launch.resolve`) the interpreter and Triton get:

```
scripts/build-metal-shim.sh                  # .lake/metal/libtileproofmetal.dylib
lake build tileproof-metal
.lake/build/bin/tileproof-metal 500 out      # SEEDS DIR [THREADS]; writes out/kernels{,-fast}.metal
```

### Two printers

`TileProof/Metal.lean` is the plain printer: every operation its own pass over
threadgroup memory with a barrier, sums in the interpreter's order, easy to read
against the interpreter. `TileProof/MetalFast.lean` reads the same IR, keeps the
same memory model and block masks, and does much less work:

- **Fusion.** Loads, arithmetic, `exp`, `relu`, `sqrt`, `maskCols`, transposes,
  constants and scalars aren't materialised: each is an expression of the lane
  it's read at, so a whole tree is one loop, written straight into its block or
  its tile. `out[…] := exp (x[…] - m) / l` is one pass with no temporary. Only
  `dot`, `dotT` and the row reductions materialise their results.
- **The matrix hardware.** A product whose dimensions are multiples of 8 runs
  on `simdgroup_float8x8` with `simdgroup_multiply_accumulate`, each SIMD group
  taking some of the 8 × 8 blocks of the result; `dotT` loads its right operand
  transposed. Other shapes use a scalar loop.
- **Accumulators in registers.** A tile that a loop updates only by
  `x := x + dot a b` stays in SIMD-group registers for the whole loop: loaded
  once before it, stored once after (`matmul`, the three `linear`s).
- **Unmasked blocks straight from device memory.** A product's operand that is
  a block of a matrix is loaded into the matrix hardware directly when the
  block lies wholly inside the matrix (a uniform branch per program), and
  staged through threadgroup memory with its mask only at the edges.
- **Row reductions over SIMD groups**: one SIMD group per row, 32 lanes over
  the columns, then `simd_sum` or `simd_max`.

A fast kernel is printed for a number of SIMD groups and launched with exactly
32 times that many threads. Its sums run in another order from the
interpreter's (blocks of 8, 32 partial sums), so it differs from it by
rounding, which the checks measure like the plain printer's.

### Results

On an M1 (8-core GPU), 500 seeds of every suite, 256 threads per threadgroup,
both printers; the fast one also over 100 seeds at 32, 64, 128, 512 and 1024
threads, and the plain one at 1 and 32, with every comparison within `1e-5`:

| Suite | plain vs interpreter | plain vs reference | fast vs interpreter | fast vs reference |
| --- | --- | --- | --- | --- |
| ProofFormer block | 1.3e-6 | 1.3e-6 | 1.5e-6 | 1.5e-6 |
| vadd, axpy, relu2d, clamp, outer, transpose, diff | ≤ 1.4e-7 | ≤ 1.4e-7 | ≤ 1.1e-7 | ≤ 1.1e-7 |
| matmul | 1.2e-6 | 1.2e-6 | 1.7e-6 | 1.7e-6 |
| rowStats | 2.1e-7 | 2.1e-7 | 1.8e-7 | 1.8e-7 |
| rowSoftmax, softmaxLoop | ≤ 7.2e-8 | ≤ 7.2e-8 | ≤ 7.2e-8 | ≤ 7.2e-8 |
| layerNorm | 7.0e-7 | 7.0e-7 | 7.1e-7 | 7.1e-7 |
| sqErr | 2.7e-7 | 2.7e-7 | 2.2e-7 | 2.2e-7 |
| linearBiasRelu | 1.1e-6 | 1.1e-6 | 1.7e-6 | 1.7e-6 |
| attentionRes | 1.5e-7 | 1.5e-7 | 1.5e-7 | 1.5e-7 |

These are Float32 rounding (2⁻²⁴ ≈ 6e-8 a step). Mutation checks over 24
seeds, each caught:

| Mutation | Printer | Failed comparisons | Worst |
| --- | --- | --- | --- |
| key mask lets 16 more columns through | plain | 155 | 1.9 |
| no threadgroup barriers (a race) | plain | 296 | ∞ |
| key mask lets 16 more columns through | fast | 155 | 1.9 |
| no threadgroup barriers | fast | 162 | ∞ |
| "wholly inside the matrix" always true | fast | 117 | 8.6e9 |
| `dotT`'s operand not transposed | fast | 116 | 9.3 |
| register accumulators never stored back | fast | 120 | 2.7 |

### Timings

One dispatch on the GPU (the best of five runs of 20, so the clock has ramped
up) against the same computation as plain Lean loops over `FloatArray` on one
CPU core (Float64). Plain kernels at 256 threads; the fast ones at the best of
64 to 1024 threads, every run checked against the reference (`1e-4` here: the
sums are 512 and 2048 terms long). Where the plain printer has no time, its
kernel at those block sizes needs more than 32 KiB of threadgroup memory.

| Kernel | Shape | CPU | GPU, plain | GPU, fast (threads) | Fast vs plain | Fast vs CPU |
| --- | --- | --- | --- | --- | --- | --- |
| vadd | N = 2²⁰ | 4.2 ms | 0.27 ms | 0.20 ms (256) | 1.4× | 21× |
| matmul, 16³ blocks | 512³ | 480 ms | 1.8 ms | 0.32 ms (64) | 5.8× | 1,500× |
| matmul, 32³ blocks | 512³ | 510 ms | 1.8 ms | 0.23 ms (128) | 7.7× | 2,200× |
| matmul, 64 × 64 × 16 blocks | 512³ | 510 ms | — | 0.28 ms (256) | — | 1,800× |
| MPSMatrixMultiplication (Apple's) | 512³ | | | 0.22–0.28 ms | | |
| softmaxLoop, 16 × 16 blocks | 512 × 2048 | 46 ms | 0.78 ms | 0.59 ms (512) | 1.3× | 78× |
| softmaxLoop, 4 × 128 blocks | 512 × 2048 | 41 ms | 0.80 ms | 0.29 ms (128) | 2.8× | 140× |
| attentionRes, 16-row blocks | N = M = 1024, K = D = 32 | 260 ms | 2.5 ms | 0.91 ms (256) | 2.7× | 280× |
| attentionRes, 32-row blocks | N = M = 1024, K = D = 32 | 270 ms | — | 0.57 ms (512) | — | 480× |

The fast `matmul` at 32³ blocks runs at about 1.2 TFLOP/s, level with Apple's
own `MPSMatrixMultiplication` on the same 512³ product, which the shim times on
the same buffers. `vadd` moves 12 MB in 0.2 ms, about 60 GB/s, near the M1's
memory bandwidth. The 16 × 16 `softmaxLoop` launches only 32 programs for
eight GPU cores; with 4-row blocks it has 128 and runs twice as fast. Launching
the kernels with their copies (rounding to `float`, the shared buffers, the copy
back) takes 2–5 ms on top, which a caller keeping its data on the GPU wouldn't
pay.

What is checked where: on a Mac, `tileproof-metal` (compile, run, compare,
time, for both printers). In CI (Linux, no GPU), `tileproof-check` prints every
kernel with both printers to `out/kernels.metal` and `out/kernels-fast.metal`,
within the threadgroup-memory limit, and build-time `#guard`s print two kernels
with each (the fast one for one SIMD group and for sixteen, with `linear`'s
accumulator in registers); nothing in CI compiles or runs the MSL.

## Not yet

- **Speed on an NVIDIA GPU.** Level with Triton written by hand
  ([above](#results-on-an-a100)), on an A100 only. XLA beats us at exact `f32`
  attention. Loading the kernels as a torch custom op is not started.
- **Index widths.** Addresses are computed in Triton's default `int32`, so
  matrices are limited to 2³¹ entries.
- **Proofs about values.** The theorems are about memory (in bounds, covered
  once, loads and stores), the four block kernels' whole outputs and the
  six-launch block over exact arithmetic (against jaxproof's `Hlo` and
  ProofFormer's `Block.run`), and, over ℝ, the online softmax
  algorithm. Nothing yet connects a `Float` result to a real-number
  specification with a rounding bound, and the farm's kernels have no
  whole-output theorems; that is what the farm's checks measure.
- **Faster Metal still.** The fast printer's block sizes and thread counts are
  tuned by hand in the timings; an autotuner over both, choosing per kernel
  and shape as Triton's does, is next. Half-precision tiles
  (`simdgroup_half8x8`) and keeping tiles other than accumulators in registers
  would go further.
- **Metal in CI.** `tileproof-metal` runs only by hand on a Mac; CI checks that
  every kernel prints. GitHub's `macos-15` runners do have a GPU now (a
  virtual M1's, on which `lmproof-experts` is checked), so it could run there.
