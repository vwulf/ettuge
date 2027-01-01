# torchproof, Step by Step: libtorch from Lean, Checked against Proofs

*Started Dec 16, 2026 · Vishwas*

> The code is in [`src/main/lean/torchproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/torchproof) (the binding) and [`src/main/lean/proofformer-torch`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer-torch) (the ProofFormer backend on it). Every output on this page comes from an executable that CI runs on each change, `torchproof-smoke`, `torchproof-ops` and `proofformer-torch-check`, and each fails the build if its check fails. The paper version is [torchproof: libtorch from Lean, Checked against Proofs](torchproof-paper.pdf) (PDF, 5 pages). The pure-Lean half of the tensor path, from the backend class to the gradient tape, has its own literate tour: [ProofFormer on tensors, compiled](https://vwulf.github.io/ettuge/FP/proofformer-literate/).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. A tensor is a Lean object](#s1)
- [2. Every op, generated](#s2)
- [3. Checkpoint: one op per argument kind](#s3)
- [4. A ProofFormer backend on libtorch](#s4)
- [5. Checkpoint: the chain to the theorems](#s5)
- [6. What is proved and what is checked](#s6)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

[ProofFormer](proofformer-paper.pdf) proves things about a transformer block written in Lean. To train it, the block has to run on a real tensor library. torchproof binds libtorch to Lean the way [tch-rs](https://github.com/LaurentMazare/tch-rs) binds it to Rust. It is thin and unverified, and it covers all 2,666 operations. A small part of it, the seven operations a block uses, is then tied to the proved code by checks that run in CI.

This page walks through it in order. Each section ends at a **checkpoint**, the output of a check that CI reruns. A person can stop at any checkpoint, run that executable, and compare.

## 1. A tensor is a Lean object {#s1}

libtorch is C++. tch's `torch-sys` crate ships `libtch`, a C shim generated from PyTorch's operator list. Each op is a C function `atg_<name>`, a tensor is an opaque pointer, and a C++ exception is caught and kept as a message. torchproof compiles that shim, pinned to one tch commit and the libtorch release it targets (2.15.0).

On the Lean side a tensor is an opaque type:

```lean
private opaque TensorImpl : NonemptyType
def Tensor : Type := TensorImpl.type
```

At run time it is a Lean *external object*, whose finalizer calls `at_free`. Lean frees an object when its reference count drops to zero, so a tensor is released as soon as nothing holds it. After every call, the glue reads the shim's pending error and turns it into an ordinary `IO` error.

`torchproof-smoke` checks exactly that:

```
ok   round trip
ok   shape
ok   matmul
ok   linear
ok   softmax
ok   C++ exception as IO error (mm: mat1 and mat2 shapes cannot be multiplied (2x3 and 2x3)
…)
ok   backward
ok   20000 tensors allocated and freed
ok   no leak: RSS grew 3 MB over 2000 × 800 kB tensors
MPS available: false
```

## 2. Every op, generated {#s2}

Twenty hand-written ops are enough for a block, and the rest are generated. `lake exe torchproof-gen` is a Lean program. It reads the shim's `torch_api_generated.cpp` and writes one Lean declaration and one C++ glue function per op.

It reads the C++ bodies, not just the header, because only the bodies show certain things. A tensor is optional when the body tests it. An int is a `Bool` when the body casts it with `(bool)`. And the number of outputs is the number of `out__[k] = new` lines. For `max` along a dimension, the shim has

```c
void atg_max_dim(tensor *out__, tensor self, int64_t dim, int keepdim)
```

and the generator writes, on the Lean side,

```lean
@[extern "tp_max_dim"] opaque max_dim (self : @& Tensor) (dim : Int64) (keepdim : Bool) : IO (Tensor × Tensor)
```

and, in C++,

```c
lean_obj_res tp_max_dim(b_lean_obj_arg a_self, uint64_t a_dim, uint8_t a_keepdim) {
  tensor out__[16] = {nullptr};
  atg_max_dim(out__, un(a_self), (int64_t)a_dim, (int)a_keepdim);
  lean_obj_res res_ = ok_tensors(out__, 2);
  return res_;
}
```

All 2,666 ops map, and none is skipped:

| C parameters | Lean |
| --- | --- |
| `tensor x` | `Tensor`, or `Option Tensor` when optional |
| `int64_t *x_data, int x_len` | `Array Int64`, or `Option (Array Int64)` |
| `double *x_data, int x_len` | `FloatArray` |
| `tensor *x_data, int x_len` | `Array Tensor`, or `Array (Option Tensor)` for indexing |
| `char *x_ptr, int x_len` | `String` |
| `int64_t x_v, uint8_t x_null` | `Option Int64` (and `Option Float`) |
| `scalar x` | `Float` |
| `int x` used as `(bool)x` | `Bool` |
| `int x`, a dtype or device | `Int32` |
| several outputs, or a list | a tuple, or `Array Tensor` |

Both generated files are committed. CI regenerates them from the pinned shim and fails if anything differs.

## 3. Checkpoint: one op per argument kind {#s3}

`torchproof-ops` calls one op for each row of the table and checks the result by hand:

```
ok   split: 3 columns
ok   cat undoes split
ok   sum over an optional dim list
ok   empty dim list
ok   max_dim gives values and indices
ok   div with rounding_mode floor
ok   div with rounding_mode trunc
ok   full
ok   clamp with scalar bounds
ok   max_pool2d
ok   index with an Option Tensor list
ok   scaled_dot_product_attention with scale = some 0.5
ok   scaled_dot_product_attention with scale = none (1/√d)
ok   batch_norm with no weights centres each column
ok   is_nonzero
ok   from_file error as IO error (unable to open file </nonexistent/torchproof> in r…)
ok   cat shape error as IO error (Sizes of tensors must match except in dimension 1.…)
ok   add_ works in place
ok   backward through pow and sum: d/dx Σ x³ = 3x²
```

Ops whose names end in `_` change their first argument, as in torch. Use them only on tensors nothing else holds.

## 4. A ProofFormer backend on libtorch {#s4}

ProofFormer's tensor block is written once, against a class of seven operations over tensors whose shape is in their type (see [§1 of the ProofFormer tour](https://vwulf.github.io/ettuge/FP/proofformer-literate/)). The libtorch instance maps each operation to one libtorch call:

```lean
instance backend : Backend Torch Float where
  ofDense x := run (ofDenseIO x)
  toDense x := run (toDenseIO x)
  linear w x := lift (Tensor.linear x.tensor w.tensor)
  scores q k := lift do q.tensor.matmul (← k.tensor.t)
  mix a v := lift (a.tensor.matmul v.tensor)
  softmaxRows scale a := lift do Ops.softmax (← Ops.div_scalar a.tensor scale) (-1) f64
  add a b := lift (a.tensor.add b.tensor)
  addBias x b := lift (x.tensor.add b.tensor)
  relu a := lift a.tensor.relu
```

The class's operations are pure, but libtorch is called in `IO`. `run` performs the call where its value is needed. It is sound here because each of these operations makes a new tensor and changes nothing. `run` is `opaque`, so Lean's logic can't see inside it. That means nothing about this backend can be proved, only checked.

The package does not require ProofFormer, because ProofFormer requires Mathlib. Instead it compiles ProofFormer's core modules from source, so libtorch work never fetches Mathlib.

## 5. Checkpoint: the chain to the theorems {#s5}

`proofformer-torch-check` runs the same suite as the CPU backends, then compares gradients:

```
Torch backend suite: 200 seeds, tolerance 1.000000e-12
  round trip                      max diff 0
  softmax rows sum to one         max diff 3.330000e-16
  against Block.run (proved code) max diff 4.440000e-16
  permutation equivariance        max diff 4.440000e-16
  ok

Gradients, torch autograd against the tape: 50 seeds, relative tolerance 1.000000e-10
  loss, output and all seven parameter gradients  max rel diff 7.720000e-16
  ok

One block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:
  Flat  22 ms
  Torch 4 ms
```

"Against Block.run" means against the applicative block, the definition the paper's theorems are about. The remaining differences are libtorch adding in a different order.

## 6. What is proved and what is checked {#s6}

| Link | Kind |
| --- | --- |
| `Block.run` over ℝ is lawful and permutation-equivariant | theorem (Mathlib) |
| `BlockT.run` on `Dense` *is* `Block.run`, for any scalar type | theorem (`BlockT.run_dense`, core Lean) |
| `Flat` agrees with `Dense` | check, exact (0 difference) |
| `Torch` agrees with `Block.run` | check, 4.4e-16 over 200 seeds |
| tape gradients are the derivatives of the loss, over ℝ | theorem (`lossAndGrad_hasFDerivAt`, Mathlib) |
| tape gradients agree with finite differences | check, 1.8e-7 relative |
| torch autograd agrees with the tape | check, 7.7e-16 relative over 50 seeds |

The algebra is proved, and so is the claim that the tensor program is that algebra. libtorch is trusted only to compute matrix products and softmaxes to rounding, and that trust is retested on every CI run against code whose meaning is proved. A wrong transpose in the backend, a bug in the binding, or a change in a libtorch release shows up as a failed check, not as a model quietly training on the wrong function.

The same backend now also runs on Apple's GPU (MPS) in `Float32`; [One Block, Three Ways](transformer-torch-jax-triton) has the numbers. The tile language that emits Triton is written too: see [GPU Kernels with tileproof](tileproof-use-examples), where the same ProofFormer block runs as six Triton kernels, checked against this reference. The [roadmap](../Essays/lean-stack) has the rest.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean code and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs; the prose around them is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

## References {#references}

- [torchproof: libtorch from Lean, Checked against Proofs](torchproof-paper.pdf), the paper.
- [The Proofs behind torchproof, in Mathematical Notation](torchproof-proofs.pdf), its companion: every theorem the paper relies on, stated and proved on paper, with links to the Lean.
- [ProofFormer: Funcformer in Lean](proofformer-paper.pdf), the proofs.
- [ProofFormer on tensors, compiled](https://vwulf.github.io/ettuge/FP/proofformer-literate/), the literate tour of the pure-Lean tensor path.
- [ProofFormer on libtorch](https://vwulf.github.io/ettuge/FP/proofformer-torch-literate/), literate pages whose numbers libtorch computes at build time: every lowering run on torch, training with torch's autograd, and the ProofFormer paper's exercises 8 (a faithful softmax) and 9 (rounding error of the Chebyshev inner product).
- Write-ups of the two use cases: [ProofFormer on libtorch](torchproof-use-proofformer) and [Coursework on libtorch](torchproof-use-coursework).
- The next layer down, kernels: [GPU Kernels with tileproof](tileproof-use-examples) and its paper, [tileproof](tileproof-paper.pdf) (PDF, draft).
- The JAX counterpart: [jaxproof](jaxproof-paper.pdf) (PDF, draft), the same block traced to StableHLO and run on XLA through PJRT.
- The counterpart for Apple's MLX: [mlxproof](https://github.com/vwulf/ettuge/tree/master/src/main/lean/mlxproof), with a section in the [torchproof paper](torchproof-paper.pdf).
- The models built on it: [lmproof](lmproof-paper.pdf) (PDF, draft), a language-model pipeline whose decoder and eleven other architectures run on libtorch through torchproof.
- [Coursework on libtorch](https://vwulf.github.io/ettuge/FP/torchproof-course-literate/), Coursera's Mathematics for Machine Learning and NLP assignments redone with torchproof tensors: linear systems, eigenvectors, autodiff, regression, a two-layer network, logistic regression with cross-validation and CBOW word vectors, each checked against the course grader's own values.
- [tch-rs](https://github.com/LaurentMazare/tch-rs), whose C shim torchproof binds.
- [TorchLean](https://github.com/lean-dojo/TorchLean), the verified alternative: shape-indexed tensors and autograd with proved gradients.
- Laakkonen, [Generalized Transformers from Applicative Functors](https://cybercat.institute/2025/02/12/transformers-applicative-functors/) (2025).
