# jaxproof: the ProofFormer block as StableHLO, run on XLA from Lean

The JAX counterpart of [torchproof](../torchproof). The paper is
[jaxproof](https://vwulf.github.io/ettuge/FP/jaxproof-paper.pdf) (PDF, draft;
source in [`src/main/tex/jaxproof-paper`](../../tex/jaxproof-paper)). torchproof runs the block on
libtorch's kernels; jaxproof traces it to **StableHLO**, the IR JAX lowers to,
and runs it on **XLA** through the **PJRT C API**, the plugin interface JAX
itself loads backends through. Lean prints the program, a small C shim hands it
to XLA's CPU client, and nothing in between is Python.

Core Lean only. Like [proofformer-torch](../proofformer-torch), it compiles the
ProofFormer modules it needs (the tensor `Backend` class, `Dense`, `Flat` and
the backend suite) straight from [`../proofformer`](../proofformer) and never
fetches Mathlib.

## How it fits together

- `JaxProof/Hlo.lean`: `Hlo α s`, a fragment of StableHLO typed by shape: the
  operations a block needs (`dot_general` in two forms, `transpose`, `reduce`
  with `add`, `broadcast_in_dim`, `add`, `divide`, `maximum`, `exponential`,
  arguments and scalar constants). `Hlo.eval` is its meaning over any scalar
  type, written with ProofFormer's own `Vec` operations. The `Backend (Hlo α) α`
  instance makes every backend operation a small program, so running
  `BlockT.run` on it does no arithmetic: it builds the block's program.
- `JaxProof/Faithful.lean`: **the traced block is the proved block.** Each
  operation's program means the `Dense` operation (`eval_linear`, `eval_mix`,
  `eval_softmaxRows`, …), so `eval_run` says the program `BlockT.run` builds
  means `BlockT.run` on `Dense`, and with ProofFormer's `BlockT.run_dense`:

  ```lean
  theorem eval_run_block (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α) (xs : Vec n (Vec d α)) :
      eval ((BlockT.ofBlock (T := Hlo α) blk).run scale (ofDense (T := Hlo α) (s := [n, d]) xs)) =
        blk.run (softmax scale) ProofFormer.relu xs
  ```

  for any scalar type, by rewriting (no `sorry`; the standard axioms only). So
  the theorems about `Block.run` (permutation equivariance, agreement with
  Mathlib's `Matrix.mulVec`) are about the traced program's meaning.
- `JaxProof/StableHLO.lean`: the printer, `Hlo.print`, to one `func.func
  @main`. Literals and the scalars of constants become function arguments, so a
  program traced again with other weights prints the same text and XLA
  compiles it once; equal operations are printed once (the tree `BlockT.run`
  builds repeats subtrees). A `#guard` pins the printed text of a row softmax.
- `JaxProof/Xla.lean` + `native/jaxproof-pjrt.c`: `run` prints a program and
  runs it on XLA's CPU client through the PJRT C API (load the plugin, create a
  client, compile the `mlir` text with one replica, copy the arguments in,
  execute, copy the result out; executables cached by text). `Xla` is the
  `Backend` whose `toDense` does that, so ProofFormer's backend suite runs on
  XLA unchanged.
- `JaxProof/Grad.lean`: **gradients as programs.** StableHLO has no autodiff,
  so the backward pass of ProofFormer's tape (`ProofFormer.Autodiff`) is
  written out once more as `Hlo` operations: `lossAndGrad` traces the forward
  block, the mean squared error and the gradient of every parameter
  (`wq wk wv w₁ b₁ w₂ b₂`, the same vector–Jacobian products the tape records,
  in reverse), as one program with nine results. `adamStep` adds a batch of
  sequences and an AdamW update, so a whole training step is one XLA program
  (loss, new weights, both moment estimates). This needed five more
  constructors (`multiply`, `subtract`, `sqrt`, ReLU's derivative as
  `compare` + `select`, a sum over the leading axis). Proved: the forward
  result of `lossAndGrad` is `BlockT.run`'s program, so `eval_run_block` covers
  it. The gradients are tested, against the tape.
- `JaxProof/Check.lean`: the gradient and training checks run by `Main`.

What is proved and what is tested: the meaning of the traced program is
proved. That XLA computes that meaning is tested: XLA sums in its own order
(and `Float` is not associative), and the printer is trusted to print each
constructor as its StableHLO operation.

## The PJRT plugin

`scripts/fetch-pjrt.sh` downloads OpenXLA's CPU plugin, the `xla-cpu-pjrt`
0.0.1 wheel on PyPI (built by `openxla/xla`'s `build_tools/pjrt_wheels`),
checks its sha256, and unzips `xla_cpu_pjrt.so` and `pjrt_c_api.h` into
`.lake/pjrt`. The plugin is a C API with no Python symbols. The wheel is
manylinux x86_64 and aarch64 only; on a Mac the plugin would have to be built
from XLA's source (`//xla/pjrt/c:pjrt_c_api_cpu_plugin.so`). The script then
builds the shim, `.lake/pjrt/libjaxproofpjrt.so`. `jaxlib`'s own library does
not export `GetPjrtApi`, so it can't stand in.

## On a Mac: Apple's Metal plugin

On macOS (Apple silicon), `scripts/fetch-pjrt.sh` fetches Apple's PJRT plugin
instead, `pjrt_plugin_metal_14.dylib` from the `jax-metal` 0.1.1 wheel on PyPI
(MIT licence, pinned by sha256; the PJRT header comes from the CPU wheel), and
builds the shim as a `.dylib`. Metal has no f64, so with a Metal plugin the
printed program is rewritten to `f32` (`Printed.toF32`: types and the zero
constants; the operations are unchanged), and the shim rounds the `Float`
arguments to f32 on the way in and widens the results on the way out.
`jaxproof-check` then uses f32 tolerances: 1e-5 relative on the forward
checks, 1e-4 on gradients, the round trip within 2⁻²⁴, and for training only
that the loss falls tenfold and ends within 5% of the tape's.

Results on an M1 MacBook Air (macOS 15.4.1, 7-core GPU), `jaxproof-check 200`,
PJRT C API 0.47, platform `METAL`: every check passes, and the plugin rejected
no operation (`compare`/`select`, both `reduce`s, `dot_general` included).

| Check, f32 on Metal (200 seeds) | Worst |
| --- | --- |
| round trip | 3.0e-8 |
| softmax rows sum to 1 | 1.3e-7 |
| vs `Block.run`, the proved code | 2.4e-7 |
| permutation equivariance | 2.4e-7 |
| random widths vs `Hlo.eval` and vs `Flat` | 3.1e-7 |
| gradients vs the tape (200 blocks) | 2.1e-7 |
| printer mutant caught (forward, gradients) | 24/24, 24/24 |
| training loss vs the tape, 400 steps | 4.8e-7 |
| … final weights | 1.3e-4 |

The training run's loss falls from 2.22 to 0.0205, as on the tape; the final
weights differ by 1.3e-4 because 400 f32 AdamW steps compound. A step takes
about 160 ms (64 s for 400). Warm, a block of d=32 k=16 h=64 on 64 tokens takes
about 6 ms on Metal against 3.3 ms on `Flat` (`jaxproof-check timing`); at
that size tracing, printing and dispatch dominate, so this is not a benchmark.
The first process after fetching spends about a minute loading the 160 MB
plugin and warming Metal's shader cache. The plugin prints an absl warning
that JAX's Apple GPU support is experimental.

`JAXPROOF_DTYPE=f32` runs the same f32 path on any plugin; CI runs it on the
CPU client, so the f32 printer and shim are checked on Linux too:

| Check, f32 on XLA's CPU client (cloud, 20 seeds) | Worst |
| --- | --- |
| round trip | 3.0e-8 |
| vs `Block.run` | 2.4e-7 |
| random widths vs `Hlo.eval` | 3.4e-7 |
| gradients vs the tape | 6.0e-7 |
| training loss vs the tape, 400 steps | 5.7e-7 |
| … final weights | 1.3e-4 |

## Running

```
scripts/fetch-pjrt.sh
lake build
.lake/build/bin/jaxproof-check 500 out     # SEEDS [DIR]; DIR/block.mlir is the printed block
```

Results (cloud container, x86_64, 500 seeds):

| Check | Worst |
| --- | --- |
| Backend suite on XLA (d=4 k=3 h=5 n=6): round trip | 0 |
| … rows of the softmax sum to 1 | 4.4e-16 |
| … vs `Block.run`, the proved code | 4.4e-16 |
| … permutation equivariance | 4.4e-16 |
| Random widths (d, k ≤ 40, h, n ≤ 48): XLA vs `Hlo.eval` | 6.5e-16 |
| … XLA vs ProofFormer's `Flat` backend | 6.5e-16 |
| Gradients, 200 blocks (d, k ≤ 24, h, n ≤ 32): output, loss and all 7 parameter gradients on XLA vs the tape | 7.8e-16 |
| Training, `proofformer-train`'s run (16 sequences, d=4 k=3 h=8, AdamW lr 0.01, 400 steps): loss on XLA vs the tape | 3.4e-16 |
| … final weights | 8.0e-14 |

Differences are relative to the largest entry (at least 1). A wrong printer
that still type checks (`maximum` printed as `minimum`, so ReLU is wrong) fails
24 of 24 seeds, on the forward checks and on the gradient checks. The training
run's loss falls from 2.22 to 0.0205 on both; on XLA each step (trace, print,
run, read back) takes about 160 ms. A block of d=32 k=16 h=64 on 64 tokens, traced, printed, run
and read back, takes about 4 ms on XLA (2 ms of it printing) against 4–5 ms on
`Flat`; this is not a benchmark.

## On an NVIDIA GPU: JAX's CUDA plugin

`scripts/fetch-pjrt.sh cuda` (Linux x86_64) also fetches the plugin JAX uses
(`jax-cuda12-pjrt` 0.12.2) and the NVIDIA libraries it loads, at pinned versions
(4.5 GB unpacked). Then:

```
source .lake/pjrt/cuda/env.sh
.lake/build/bin/jaxproof-check 40                       # f64
JAXPROOF_DTYPE=f32 .lake/build/bin/jaxproof-check 40    # f32
```

The shim and the printed program are the ones the CPU runs. Every check passes on an
A100 (Dec 31 2026, 40 seeds):

| Check on the A100 | f64 | f32 |
| --- | --- | --- |
| Random widths, vs the program's meaning | 7.8e-16 | 3.2e-7 |
| Output, loss and every gradient, vs the tape | 1.0e-15 | 3.2e-7 |
| 400 training steps: losses, vs the tape | 4.1e-16 | 5.7e-7 |
| 400 training steps: final weights | 8.0e-14 | 1.3e-4 |

By default XLA rounds the inputs of an `f32` product to TF32 on such a GPU, so the
program asks for `HIGHEST` precision; `JAXPROOF_TF32=1` leaves the default. For a
block of 4096 tokens (`d = k = 64`, `h = 256`; `jaxproof-check block 4096`) the
fastest of 100 runs took 822 µs in `f64`, 680 µs in exact `f32` and 355 µs in
TF32, where the output is off by 5.9e-4 and not 8.9e-7.
[tileproof](../tileproof#results-on-an-a100) compares its own kernels with these.
Small blocks do not gain from a GPU: 50 blocks of 64 tokens, printed and run one at
a time, take 1.6 s against 0.2 s on `Flat`.

## Not yet

- **Other PJRT plugins.** The same shim and printer should drive a TPU's
  (`libtpu`). The CPU plugin, Apple's Metal plugin and JAX's CUDA plugin have run.
- **Proved gradients.** ProofFormer's tape is proved to give the derivative of the
  loss over ℝ (`lossAndGrad_hasFDerivAt`). These programs are a second reverse
  pass, written by hand, and are only tested against that tape.
- **tileproof kernels.** Printing tileproof's tile IR as StableHLO (a loop over
  programs with dynamic slices) is possible but is not how XLA wants to see a
  computation; the whole-array trace here is.
