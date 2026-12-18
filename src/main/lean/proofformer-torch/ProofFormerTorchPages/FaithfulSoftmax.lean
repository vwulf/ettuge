import ProofFormerTorch.Faithful
import ProofFormerTorch.Fmt

/-!
# A faithful softmax for the continuous block

*The ProofFormer paper's exercise 8, on libtorch.*

The continuous Funcformer keeps a function on `[-1, 1]` as its first `n`
Chebyshev coefficients. Attention there should be

  `A(x, y) = exp(S(x, y)/s) / ∫ exp(S(x, y')/s) dy'`,  `out(x) = ∫ A(x, y) v(y) dy`,

with the score kernel `S(x, y) = Σ_c q_c(x) k_c(y)`. Laakkonen's post, and
`CSeq.attention`, apply the softmax to the *coefficients* of each row of `S`
instead, which the post calls "a slightly less faithful implementation". The
exercise: sample the score kernel on the node grid, apply the softmax along `y`
with quadrature weights, interpolate back, and compare the two on the demo.

Everything below runs on libtorch (`ProofFormerTorch.Faithful`).
-/

namespace ProofFormerTorchPages.FaithfulSoftmax

open ProofFormer ProofFormer.TorchBackend ProofFormer.TorchBackend.Faithful ProofFormer.TorchBackend.Fmt
open TorchProof

/-!
## 1. Quadrature on the Chebyshev nodes

The faithful softmax divides by an integral over `y`. On the `n` Chebyshev nodes
the natural weights are Fejér's: `w_a = Σ_k (∫ T_k) I k a`, which integrate the
degree-`< n` interpolant through the samples exactly. On 8 nodes:
-/

def w₈ : List Float := run (do return (← (← fejer 8).toFloatArray).toList)

/-! ## Checkpoint: Fejér's weights integrate polynomials of degree below n exactly
What to look at: eight positive weights, symmetric about the middle. They sum
to `2 = ∫ 1`, and against `x²` and `x⁶` they give `2/3` and `2/7`. -/

#eval w₈.map sig

def nodes₈ : List Float := (List.range 8).map fun j => Float.cos (pi * (j.toFloat + 0.5) / 8)

def quad (f : Float → Float) : Float := (w₈.zip nodes₈).foldl (fun s (w, x) => s + w * f x) 0

#eval (sig (quad fun _ => 1), sig (quad fun x => x * x), sig (quad fun x => x ^ 6))
#guard Float.abs (quad (fun _ => 1) - 2) < 1e-14
#guard Float.abs (quad (fun x => x * x) - 2 / 3) < 1e-14
#guard Float.abs (quad (fun x => x ^ 6) - 2 / 7) < 1e-14

/-!
## 2. The two attentions, and the specification

`coeffAttention` is the post's: a row softmax of `S`'s coefficient matrix, then
`A W v`. First, it is the same computation as ProofFormer's own
`CSeq.attention`, on the demo's weights and input (`sin 3x` and `x²`, eight
coefficients):
-/

def demoScale : Float := Float.sqrt 2

def u₈ : CSeq 8 2 := Vec.ofFn fun c => CFun.ofFn (demoInput c)

/-- `CSeq.attention`, the pure ProofFormer code, as an `[8, 2]` coefficient table. -/
def pureAtt : Vec 8 (Vec 2 Float) :=
  CSeq.toDense (CSeq.attention demoScale (CSeq.mapLinear demoBlk.wq u₈) (CSeq.mapLinear demoBlk.wk u₈)
    (CSeq.mapLinear demoBlk.wv u₈))

def torchAtt : Dense Float [8, 2] :=
  Dense.ofList 0 [8, 2] <| run do
    let t ← coeffAttention 8 (← qkv demoBlk u₈) demoScale
    return (← t.toFloatArray).toList

/-! ## Checkpoint: The torch coefficient-wise attention is CSeq.attention
What to look at: the largest difference over the 16 coefficients, at rounding
level. -/

#eval order (TensorSuite.maxDiff [8, 2] pureAtt torchAtt)
#guard TensorSuite.maxDiff [8, 2] pureAtt torchAtt < 1e-13

/-!
`faithfulAttention` samples `S` at the `n × n` nodes (`E S Eᵀ`), applies the
softmax along `y` with the Fejér weights, interpolates back to an `n × n`
coefficient kernel (`I A Iᵀ`) and applies it as before. `reference` is the
specification itself on 400 nodes, with no interpolation: values of `q`, `k`, `v`
there, a weighted softmax, a weighted sum. Both attentions get the same `q`, `k`,
`v` as the reference (polynomials of degree `< n`), so the comparison isolates the
softmax.

## 3. Does each attention integrate to one?

A softmax along `y` should make `∫ A(x, y) dy = 1` for every `x`. The
coefficient-wise one makes the *coefficients* of each row sum to one, which is
a different thing. Here is the largest deviation of `∫ A(x, y) dy` from one over
400 points `x`, for each kernel, on the demo with `n = 8`:
-/

def rowInt : Float × Float := run do
  let p ← qkv demoBlk u₈
  let Ac ← Ops.softmax (← Ops.div_scalar p.S demoScale) (-1) (-1)
  let Af ← faithfulKernel 8 p demoScale
  return (← rowIntegralError Ac 400, ← rowIntegralError Af 400)

/-! ## Checkpoint: The faithful kernel integrates to one and the coefficient-wise one does not
What to look at: the coefficient-wise kernel's rows integrate to as much as
about 2.2 instead of 1; the faithful kernel's integrate to 1 up to rounding
(Fejér's rule is exact on the degree-`< 8` interpolant). -/

#eval (sig rowInt.1, order rowInt.2)
#guard rowInt.1 > 0.5
#guard rowInt.2 < 1e-12

/-!
## 4. Against the specification, as `n` grows

For `n` from 4 to 32, the largest error of each attention against the 400-node
reference, over the 400 points and both channels:
-/

def table : List (Nat × Float × Float) := run do
  [4, 6, 8, 12, 16, 24, 32].mapM fun n => do
    let (c, f) ← compare demoBlk demoScale n 400 demoInput
    return (n, c, f)

/-! ## Checkpoint: The faithful softmax converges to the specification and the coefficient-wise one does not
What to look at: the coefficient-wise error stays near 0.4 however many
coefficients are kept: it computes a different function. The faithful error falls
by about an order of magnitude every few coefficients (the kernel is smooth, so
its interpolant converges spectrally) and reaches rounding level by `n = 32`.
Errors below `1e-9` are shown by their order of magnitude only. -/

#eval table.map fun (n, c, f) => (n, sig c 3, if f < 1e-9 then order f else sig f 2)
#guard table.all fun (_, c, _) => c > 0.3
#guard table.all fun (n, _, f) => n < 16 || f < 1e-6
#guard (table.map (·.2.2)).getLast! < 1e-12

/-!
## What this shows

On the demo the coefficient-wise softmax is not a small perturbation of the
specified attention: its rows do not integrate to one, and its output is about
0.4 away from the specification at every resolution. The faithful version costs
two more `n × n` products on each side of the softmax (`E S Eᵀ`, `I A Iᵀ`) and a
weight vector, all plain tensor operations, and converges spectrally. Swapping it
into `CSeq.blockT` would make the continuous block a discretisation of the
continuous transformer rather than a different model.

Not covered by a theorem: the convergence. What *is* exact here, and checked,
is the quadrature (section 1) and the row integrals of the faithful kernel
(section 3).
-/

end ProofFormerTorchPages.FaithfulSoftmax
