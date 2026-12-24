import LMProof.BertLower
import LMProof.MlaLower
import LMProof.Mamba

/-!
# Mamba over any tensor backend (A8)

`forwardMamba` is `Mamba.logits` written once against `Ops`, `EncOps.bias`,
`MlaOps.narrow` and four more operations, `MambaOps`:

* `conv`: the causal depthwise convolution with its bias (`Mamba.causalConv`);
* `silu` and `softplus` (threshold 20), entrywise;
* `scan`: the selective scan, `y + D ⊙ u` (`Mamba.selectiveScan`).

The gate is `Ops.swiglu z y`, `SiLU(z) ⊙ y`. A backend is free to compute the
scan in any order: libtorch and XLA use a log-depth doubling scan over the
whole `n × di × N` state, tileproof a chunked scan (local scans, a scan of the
chunk totals, a fix-up), the shape of `Mamba.scanDC`. On `Float` these change
the rounding only; over a commutative semiring the regrouping is exact
(`Mamba.scanDC_states`).

The convolution weight is read as `di × K` (Hugging Face stores `di × 1 × K`),
`lowerSpecs`. `referenceMamba` (`FloatArray`) is bit for bit `Mamba.logits`
with the sequential scan.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Mamba LMProof.Compose

class MambaOps (m : Type → Type) (T : Type) where
  /-- `out[t, c] = b[c] + Σ_k w[c, k] · x[t + k + 1 − K, c]` on `n × di` input `x`,
  `w` `di × K`; rows before the first are zero. -/
  conv (n di K : Nat) (x w b : T) : m T
  /-- `x · σ(x)`, entrywise. -/
  silu (x : T) : m T
  /-- `log(1 + eˣ)`, and `x` itself above 20, entrywise. -/
  softplus (x : T) : m T
  /-- For every channel `c` and state `s`, `h_t = exp(dt[t,c] · A[c,s]) h_{t−1} + dt[t,c] B[t,s] u[t,c]`
  from zero, `A = −exp(aLog)`; returns `y[t,c] = Σ_s C[t,s] h_t[c,s] + D[c] u[t,c]`.
  `u`, `dt` are `n × di`, `aLog` `di × N`, `B`, `C` `n × N`, `D` `di`. -/
  scan (n di N : Nat) (u dt aLog B C D : T) : m T

/-- The weights `forwardMamba` reads, in the shapes it reads them. -/
def mambaSpecs (c : Mamba.Config) : Array (String × List Nat) :=
  c.specs.map fun (nm, s) =>
    if nm.endsWith "conv1d.weight" then (nm, [c.dInner, c.convK]) else (nm, s)

variable [Monad m] [Ops m T] [EncOps m T] [MlaOps m T] [MambaOps m T]

/-- Mamba's logits, `n × vocab`, for the tokens `ids`. -/
def forwardMamba (c : Mamba.Config) (w : String → T) (ids : Array Nat) : m T := do
  let n := ids.size
  let d := c.dModel
  let di := c.dInner
  let N := c.nState
  let R := c.dtRank
  let mut x ← Ops.embed d ids (w "backbone.embeddings.weight")
  for i in [0:c.nLayers] do
    let p := s!"backbone.layers.{i}."
    let q := p ++ "mixer."
    let h ← Ops.rmsnorm c.eps n d x (w (p ++ "norm.weight"))
    let xz ← Ops.linear n (2 * di) d (w (q ++ "in_proj.weight")) h
    let u ← MambaOps.silu (← MambaOps.conv n di c.convK (← MlaOps.narrow n (2 * di) 0 di xz)
      (w (q ++ "conv1d.weight")) (w (q ++ "conv1d.bias")))
    let dbc ← Ops.linear n (R + 2 * N) di (w (q ++ "x_proj.weight")) u
    let dt ← MambaOps.softplus (← EncOps.bias n di
      (← Ops.linear n di R (w (q ++ "dt_proj.weight")) (← MlaOps.narrow n (R + 2 * N) 0 R dbc))
      (w (q ++ "dt_proj.bias")))
    let y ← MambaOps.scan n di N u dt (w (q ++ "A_log")) (← MlaOps.narrow n (R + 2 * N) R N dbc)
      (← MlaOps.narrow n (R + 2 * N) (R + N) N dbc) (w (q ++ "D"))
    let g ← Ops.swiglu (← MlaOps.narrow n (2 * di) di di xz) y
    x ← Ops.add x (← Ops.linear n d di (w (q ++ "out_proj.weight")) g)
  let y ← Ops.rmsnorm c.eps n d x (w "backbone.norm_f.weight")
  Ops.linear n c.vocab d (w "backbone.embeddings.weight") y

instance referenceMamba : MambaOps Id FloatArray where
  conv n di K x w b := causalConv n di K x w b
  silu x := ⟨x.data.map Model.silu⟩
  softplus x := ⟨x.data.map Mamba.softplus⟩
  scan n di N u dt aLog B C D := selectiveScan .seq n di N u dt aLog B C D

end LMProof.Lower
