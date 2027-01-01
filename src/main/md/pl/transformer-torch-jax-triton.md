# One Transformer Block, Three Ways: torch, JAX and Triton

*Dec 21, 2026 · Vishwas*

> The code is in three packages, each with its own README: [`proofformer-torch`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer-torch) on [torchproof](https://github.com/vwulf/ettuge/tree/master/src/main/lean/torchproof) (libtorch), [`jaxproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/jaxproof) (StableHLO on XLA) and [`tileproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tileproof) (Triton tile kernels). Each has a paper: [torchproof](torchproof-paper.pdf), [jaxproof](jaxproof-paper.pdf) and [tileproof](tileproof-paper.pdf) (PDFs, drafts). The earlier write-ups take one backend at a time: [ProofFormer on libtorch](torchproof-use-proofformer) and [GPU Kernels with tileproof](tileproof-use-examples). This one puts the same block on all three, side by side. Since it was written the block also runs on Apple's MLX, through the same `Backend` class as torch: see [`proofformer-mlx`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer-mlx) and the section on MLX in the [torchproof paper](torchproof-paper.pdf).

## Summary {#summary}

PyTorch, JAX and Triton are usually learned as three separate worlds. One runs operations eagerly, one traces a program and hands it to a compiler, and one has you write the kernels yourself. Here the same transformer block, ProofFormer's, runs on all three from Lean, so the differences can be read off one piece of code.

**The question.** What changes between the three, and what stays the same? And for each one, what is proved and what is only tested?

**The answer, in one line each.**

- **torch** runs each operation as it is reached. The block is fifteen libtorch calls, and each one makes a new tensor. Nothing about libtorch is proved. The output is tested against the proved block, and agrees to 4.4 × 10⁻¹⁶.
- **JAX** runs the same Lean code, but each operation builds a piece of a program instead of computing. The whole block becomes one StableHLO function of 27 operations, which XLA compiles once per shape. A theorem says the program means exactly the proved block. What XLA does with it is tested, and agrees to 6.5 × 10⁻¹⁶.
- **Triton** doesn't run that code at all. The block is rewritten as six kernel launches, with the attention fused so that the score matrix is never stored. Memory safety is proved for every kernel at every shape, and each kernel is proved to compute jaxproof's program for its piece. The six launches together are proved to compute ProofFormer's `Block.run` over exact arithmetic, and on `Float` they are tested and agree to 6.2 × 10⁻¹⁵.

The first two are the same function, `BlockT.run`, at two instances of one type class. The third is a different program, tied to the second operation by operation.

## 1. The block, written once {#s1}

ProofFormer's tensor block is written against a small interface, `Backend` ([`Tensor.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean)). Tensors are indexed by their shape, so a block that type checks has no shape errors on any backend:

```lean
class Backend (T : List Nat → Type) (α : outParam Type) where
  ofDense {s : List Nat} : Dense α s → T s
  toDense {s : List Nat} : T s → Dense α s
  linear {o i n : Nat} : T [o, i] → T [n, i] → T [n, o]      -- x Wᵀ, torch's F.linear
  scores {n m k : Nat} : T [n, k] → T [m, k] → T [n, m]      -- q kᵀ
  mix {n m d : Nat} : T [n, m] → T [m, d] → T [n, d]         -- a v
  softmaxRows {n m : Nat} : α → T [n, m] → T [n, m]
  add {s : List Nat} : T s → T s → T s
  addBias {n o : Nat} : T [n, o] → T [o] → T [n, o]
  relu {s : List Nat} : T s → T s
```

The block is attention with a residual connection, then a two-layer MLP with a residual connection:

```lean
def BlockT.run (blk : BlockT T d k h) (scale : α) (xs : T [n, d]) : T [n, d] :=
  let qs := linear blk.wq xs
  let ks := linear blk.wk xs
  let vs := linear blk.wv xs
  let att := mix (softmaxRows scale (scores qs ks)) vs
  let ys := add xs att
  add ys (blk.mlp ys)    -- mlp ys = addBias (linear w₂ (relu (addBias (linear w₁ ys) b₁))) b₂
```

`Dense`, nested Lean vectors, is the reference instance. `BlockT.run_dense` proves that on `Dense` this is exactly `Block.run`, ProofFormer's applicative block, for any scalar type. So the theorems about `Block.run` (permutation equivariance, agreement with Mathlib's matrices) are theorems about this function. Every backend below is measured against it.

## 2. The three instances, operation by operation {#s2}

The torch instance ([`Backend.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer-torch/ProofFormerTorch/Backend.lean)) calls libtorch. The JAX instance ([`Hlo.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Hlo.lean)) returns a term of `Hlo α s`, a shape-typed fragment of StableHLO:

```lean
-- torchproof: each line is a libtorch call, run when its value is needed
instance backend {p : Placement} : Backend (TorchOn p) Float where
  linear w x := lift (Tensor.linear x.tensor w.tensor)
  scores q k := lift do q.tensor.matmul (← k.tensor.t)
  mix a v := lift (a.tensor.matmul v.tensor)
  softmaxRows scale a := lift do Ops.softmax (← Ops.div_scalar a.tensor scale) (-1) p.kind.code
  add a b := lift (a.tensor.add b.tensor)
  addBias x b := lift (x.tensor.add b.tensor)
  relu a := lift a.tensor.relu
  ...

-- jaxproof: each line is a piece of a program; nothing is computed
instance backend : Backend (Hlo α) α where
  linear w x := .transpose (.dotNT w x)
  scores q k := .dotNT q k
  mix a v := .dotNN a v
  softmaxRows scale a := softmaxRowsHlo scale a     -- exp(a / scale) / bcastCol (rowSum ...)
  add a b := .add a b
  addBias x b := .add x (.bcastRow b)
  relu a := .max a (.splat _ 0)
  ...
```

tileproof has no instance. Its kernels are written in a tile language ([`Kernels.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Kernels.lean)), and the block is a list of launches ([`Block.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Block.lean)).

| `Backend` operation | torchproof (libtorch) | jaxproof (StableHLO) | tileproof (Triton) |
| --- | --- | --- | --- |
| `linear w x` = x Wᵀ | `at::linear(x, w)` | `dot_general w, x` contracting `[1] x [1]`, then `transpose` | `linear`: output in 16 × 16 tiles, loop over the inner dimension, `tl.dot(x, tl.trans(w))` |
| `scores q k` = q kᵀ | `matmul(q, k.t())` | `dot_general q, k` contracting `[1] x [1]` | fused into `attentionRes` |
| `softmaxRows` | `softmax(a / scale, -1)` | `divide`, `exponential`, `reduce add`, `broadcast_in_dim`, `divide` | fused: online softmax with a running maximum |
| `mix a v` = a v | `matmul(a, v)` | `dot_general` contracting `[1] x [0]` | fused into `attentionRes` |
| `add xs att` | `add` | `add` | fused into `attentionRes` as its residual |
| `addBias`, `relu` | `add` (broadcast), `relu` | `broadcast_in_dim` + `add`, `maximum` with 0 | fused into `linearBiasRelu` |
| last `addBias`, `add` | `add`, `add` | `add`, `add` | fused into `linearBiasRes` |
| **unit of work** | fifteen libtorch calls | one XLA program for the block | six kernel launches |

Two rows show the styles most clearly.

**`linear`.** torch has `F.linear`, which is exactly `x Wᵀ`. StableHLO has one general contraction, `dot_general`, and jaxproof writes `linear` as `(W xᵀ)ᵀ`: contract the inner dimension of `W` with that of `x`, then transpose. That is a choice in the instance, not something StableHLO asks for, and XLA's compiler is free to fold the transpose into the dot. The tile kernel is the textbook blocked matmul:

```lean
tile_kernel linear [BM BN BK] (x : [N, I]) (w : [O, I]) (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc
```

Here the grid, the block sizes and the loop over `k` are the programmer's to choose. In torch and XLA they are the library's.

**`softmaxRows`.** There are three different softmaxes:

- The reference and jaxproof compute `exp(x / scale) / Σ exp(x / scale)` with no shift, exactly as `ProofFormer.softmax` is written. That is the definition the theorems are about. For large scores it overflows, where a production softmax would not.
- libtorch's softmax subtracts each row's maximum first. That is the same function over the reals, and safer in floating point. It is one of the reasons torch and the reference differ in the last bits.
- tileproof's `attentionRes` streams the keys in blocks and keeps a running maximum `m_i` and denominator `l_i`, rescaling the output by `exp(m_old − m_new)` whenever the maximum grows. The full `N × M` score matrix is never stored. This is the algorithm FlashAttention uses, and it is the one place where the Triton version is a different algorithm and not just a different schedule:

```lean
  for j in range(0, M, BN) do
    let s := maskCols j M -∞ (dotT qb k[j +: BN, 0 +: BK] / scale)
    let m_new := max m_i (rowMax s)
    let p := exp (s - m_new)
    let alpha := exp (m_i - m_new)
    l_i := l_i * alpha + rowSum p
    acc := acc * alpha + dot p v[j +: BN, 0 +: BD]
    m_i := m_new
  let o := acc / l_i + res[pid 0 * BM +: BM, 0 +: BD]
```

## 3. What each one hands to the machine {#s3}

**torch: a sequence of calls.** Running `BlockT.run` on `Torch` performs each libtorch call when Lean needs its value. Each call allocates a new tensor. Nothing sees the block as a whole, so nothing fuses. The upside is that every intermediate is a real tensor you can print, and torch's autograd records the graph as it goes: `loss.backward` gives every weight's gradient, which agrees with ProofFormer's own tape to 6.7 × 10⁻¹⁶.

**JAX: one program.** Running the same `BlockT.run` on `Hlo` does no arithmetic. It builds a tree, which the printer writes as one MLIR function. The weights and scalars become arguments, so tracing again with other weights prints the same text and XLA compiles once per shape. This is the block at `d = 4, k = 3, h = 5, n = 6`, as CI printed it:

```mlir
func.func @main(%arg0: tensor<6x4xf64>, %arg1: tensor<3x4xf64>, %arg2: tensor<3x4xf64>, %arg3: tensor<f64>,
                %arg4: tensor<4x4xf64>, %arg5: tensor<4x5xf64>, %arg6: tensor<5x4xf64>, %arg7: tensor<5xf64>,
                %arg8: tensor<f64>, %arg9: tensor<4xf64>) -> tensor<6x4xf64> {
    %0 = stablehlo.dot_general %arg1, %arg0, contracting_dims = [1] x [1] : (tensor<3x4xf64>, tensor<6x4xf64>) -> tensor<3x6xf64>
    %1 = stablehlo.transpose %0, dims = [1, 0] : (tensor<3x6xf64>) -> tensor<6x3xf64>                     // qs
    %2 = stablehlo.dot_general %arg2, %arg0, contracting_dims = [1] x [1] : (tensor<3x4xf64>, tensor<6x4xf64>) -> tensor<3x6xf64>
    %3 = stablehlo.transpose %2, dims = [1, 0] : (tensor<3x6xf64>) -> tensor<6x3xf64>                     // ks
    %4 = stablehlo.dot_general %1, %3, contracting_dims = [1] x [1] : (tensor<6x3xf64>, tensor<6x3xf64>) -> tensor<6x6xf64>  // scores
    %5 = stablehlo.broadcast_in_dim %arg3, dims = [] : (tensor<f64>) -> tensor<6x6xf64>
    %6 = stablehlo.divide %4, %5 : tensor<6x6xf64>
    %7 = stablehlo.exponential %6 : tensor<6x6xf64>
    %8 = stablehlo.constant dense<0x0000000000000000> : tensor<f64>
    %9 = stablehlo.reduce(%7 init: %8) applies stablehlo.add across dimensions = [1] : (tensor<6x6xf64>, tensor<f64>) -> tensor<6xf64>
    %10 = stablehlo.broadcast_in_dim %9, dims = [0] : (tensor<6xf64>) -> tensor<6x6xf64>
    %11 = stablehlo.divide %7, %10 : tensor<6x6xf64>                                                        // softmax
    %12 = stablehlo.dot_general %arg4, %arg0, contracting_dims = [1] x [1] : (tensor<4x4xf64>, tensor<6x4xf64>) -> tensor<4x6xf64>
    %13 = stablehlo.transpose %12, dims = [1, 0] : (tensor<4x6xf64>) -> tensor<6x4xf64>                   // vs
    %14 = stablehlo.dot_general %11, %13, contracting_dims = [1] x [0] : (tensor<6x6xf64>, tensor<6x4xf64>) -> tensor<6x4xf64>  // mix
    %15 = stablehlo.add %arg0, %14 : tensor<6x4xf64>                                                        // ys
    %16 = stablehlo.dot_general %arg6, %15, contracting_dims = [1] x [1] : (tensor<5x4xf64>, tensor<6x4xf64>) -> tensor<5x6xf64>
    %17 = stablehlo.transpose %16, dims = [1, 0] : (tensor<5x6xf64>) -> tensor<6x5xf64>
    %18 = stablehlo.broadcast_in_dim %arg7, dims = [1] : (tensor<5xf64>) -> tensor<6x5xf64>
    %19 = stablehlo.add %17, %18 : tensor<6x5xf64>
    %20 = stablehlo.broadcast_in_dim %arg8, dims = [] : (tensor<f64>) -> tensor<6x5xf64>
    %21 = stablehlo.maximum %19, %20 : tensor<6x5xf64>                                                      // relu
    %22 = stablehlo.dot_general %arg5, %21, contracting_dims = [1] x [1] : (tensor<4x5xf64>, tensor<6x5xf64>) -> tensor<4x6xf64>
    %23 = stablehlo.transpose %22, dims = [1, 0] : (tensor<4x6xf64>) -> tensor<6x4xf64>
    %24 = stablehlo.broadcast_in_dim %arg9, dims = [1] : (tensor<4xf64>) -> tensor<6x4xf64>
    %25 = stablehlo.add %23, %24 : tensor<6x4xf64>
    %26 = stablehlo.add %15, %25 : tensor<6x4xf64>                                                          // out
    return %26 : tensor<6x4xf64>
}
```

(The `//` comments are added here. The printer writes none.) Each line is one constructor of `Hlo`, so the program can be read against `BlockT.run` line by line. Every shape is in the types, so the printer never infers one. What happens after this text is XLA's business: it fuses the elementwise operations, picks a summation order and runs the result on the CPU through the PJRT C API, the plugin interface JAX itself uses. No Python is involved. StableHLO has no autodiff, so gradients are written out as `Hlo` programs too (`Grad.lean`). A whole AdamW training step is one XLA program, and 400 of them track the tape's run to 3.4 × 10⁻¹⁶ in the loss.

**Triton: six kernels.** tileproof's block is a list of launches, each binding the kernel's matrices by name. Sizes are read off the matrices' shapes, so they can't be passed in the wrong order:

```lean
def blockProgram (d k : Nat) (scale : Float) : List Launch :=
  [{ kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wq"), ("out", "qs")] },
   { kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wk"), ("out", "ks")] },
   { kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wv"), ("out", "vs")] },
   { kernel := attentionRes 16 16 (blockFor k) (blockFor d)
     mats := [("q", "qs"), ("k", "ks"), ("v", "vs"), ("res", "x"), ("out", "ys")]
     scalars := [("scale", scale)] },
   { kernel := linearBiasRelu 16 16 16,
     mats := [("x", "ys"), ("w", "w1"), ("b", "b1"), ("out", "hid")] },
   { kernel := linearBiasRes 16 16 16,
     mats := [("x", "hid"), ("w", "w2"), ("b", "b2"), ("res", "ys"), ("out", "out")] }]
```

Where JAX left fusion to XLA, here it is written by hand. The bias, ReLU and residual are applied to the accumulator before its one store, and attention is one kernel. Each kernel is printed as Triton Python, as Triton IR (TTIR) and as Metal. This is the start of `linearBiasRelu` as Triton:

```python
@triton.jit
def linearBiasRelu_16x16x16(x_ptr, w_ptr, b_ptr, out_ptr, N, I, O):
    _t0 = tl.full((16, 16), 0.0, tl.float64)
    acc = _t0
    for k in range(0, I, 16):
        _r1 = (tl.program_id(0) * 16) + tl.arange(0, 16)
        _c2 = k + tl.arange(0, 16)
        _t3 = tl.load(x_ptr + _r1[:, None] * I + _c2[None, :], mask=(_r1[:, None] < N) & (_c2[None, :] < I), other=0.0)
        ...
```

Every address and mask is computed explicitly. In torch and JAX, addresses never appear. In Triton they are the main source of bugs, and nothing in Triton checks them. In tileproof a kernel can't form an address: memory is reached only through a block masked by its matrix's own shape, and `offset_lt` proves every such access is in bounds, for every kernel at every shape.

## 4. What is proved and what is tested {#s4}

| | torchproof | jaxproof | tileproof |
| --- | --- | --- | --- |
| **Proved** | nothing about libtorch; the `Backend` code is `BlockT.run`, which `run_dense` ties to `Block.run` on `Dense` | `eval_run_block`: the traced program's meaning is `Block.run`, for any scalar type | every memory access in bounds; each output entry written once, by one program; `linear`, `linearBiasRelu`, `linearBiasRes` and `attentionRes` each compute jaxproof's program for their piece (`linear_eq_hlo`, …, `attentionRes_eq_hlo`), over any exact scalar type, every shape and block size (for attention, when the head widths fit one block); and `blockProgram_eq_spec`: the six launches, run as the program runs them, leave `Block.run` |
| **Trusted** | libtorch's kernels and the tch C shim | the printer (one line per constructor) and XLA | the Triton printer and Triton's compiler |
| **Tested** | 200 seeds against `Dense`: 4.4 × 10⁻¹⁶ | 500 blocks at random widths: 6.5 × 10⁻¹⁶; a printer with ReLU printed as `minimum` fails 24 of 24 seeds | 500 seeds in the interpreter against `Flat`: 6.2 × 10⁻¹⁵; the printed Triton under `TRITON_INTERPRET=1` and the optimised TTIR, 2.7 × 10⁻¹⁵ |
| **Gradients** | torch autograd, against the tape: 6.7 × 10⁻¹⁶ | written as programs (`Grad.lean`), against the tape: 7.8 × 10⁻¹⁶ | none yet |
| **Float32 / Apple GPU** | MPS: block vs Float32 CPU 1.5 × 10⁻⁷ | Apple's Metal PJRT plugin: 2.4 × 10⁻⁷ | Metal Shading Language printed from the same IR: 1.5 × 10⁻⁶ |
| **NVIDIA A100** (31 December 2026) | not run | JAX's CUDA plugin: 5.6 × 10⁻¹⁶ in Float64, 2.6 × 10⁻⁷ in Float32 | compiled by Triton, launched from Lean: 2.1 × 10⁻¹⁵ in Float64, 1.0 × 10⁻⁶ in Float32 |

The numbers are the worst differences seen in the last master runs of `proofformer-torch-check`, `jaxproof-check` and `tileproof-check`. They are all Float64 on the CPU unless the row says otherwise. None of them is zero, and none should be, because each backend adds in its own order and floating-point addition isn't associative. That is also why every theorem above is stated over an arbitrary or exact scalar type and not over `Float`.

The A100 also gives a first comparison of speed. For one block of 4096 tokens (d = k = 64, h = 256), in microseconds:

| | jaxproof, one XLA program | tileproof, six launches |
| --- | --- | --- |
| Float64 | 822 | 711 |
| Float32, exact products | 680 | 1173 |
| Float32, inputs rounded to TF32 | 355 | 152 |

The two are not timed alike. tileproof's figure adds up the GPU's own time for each launch, and XLA's is one run seen from the CPU. The [tileproof paper](tileproof-paper.pdf) (section 14) also sets the kernels beside Triton written by hand, where they take between 0.84 and 1.07 times as long.

The proofs chain in one direction. `Block.run` is the specification. `run_dense` says the tensor block on `Dense` is that specification. `eval_run_block` says jaxproof's program means the same thing. tileproof's kernel theorems say each kernel computes jaxproof's program for its operation. So jaxproof is the hub: it is both a backend that runs and the specification the kernels are proved against. `blockProgram_eq_spec` closes the chain for tileproof: it follows the six launches through the shared buffers (arguments resolved by name, sizes read off shapes, outputs written back) and ends at `Block.run` through `eval_run_block`.

## 5. Similar, and different {#s5}

**What is the same in all three.**

- The block's mathematics: the same weights, shapes and steps, checked against one reference.
- Shapes in the types. A ProofFormer block that type checks can't have a shape error on any backend. torch checks shapes at run time, JAX when tracing and Triton not at all. Here Lean's type checker does it, before anything runs.
- The weights. `BlockT.ofBlock` loads one `Block` into any backend, and tileproof reads the same `Flat` tensors.
- No Python in the computation. Lean calls libtorch through the tch C shim, XLA through PJRT, and Triton's compiler passes through `triton-opt` and a small LLVM driver. Python appears only in tileproof's checks, which replay the cases under Triton's CPU interpreter and on the optimised TTIR.

**What is different.**

- **When the work happens.** torch computes at each call. JAX builds the whole program first and computes once. Triton's kernels are compiled ahead of time and launched.
- **Who decides fusion and tiling.** In torch, nobody: each call is separate. In JAX, the compiler. In Triton, the person writing the kernel, which is why only the Triton version can fuse attention with the online softmax and never store the scores.
- **What the code is about.** torch and JAX code is about whole tensors. Triton code is about one program's tile of them: program ids, block sizes, masks.
- **Where the proofs reach.** The torch backend can only be tested, because libtorch is a black box. The JAX backend is proved down to the program text. The Triton kernels are proved down to every load and store, which is the deepest of the three, and they have to be, because that is where Triton's bugs live.

To read further, the papers go into each backend in depth, and the READMEs list every file. [lmproof](lmproof-paper.pdf) (PDF, draft) takes the comparison past one block: a Llama-style decoder and eleven other architectures, each written once and run on all three. The quickest way to see all three in one place is the files linked in section 2, read side by side.
