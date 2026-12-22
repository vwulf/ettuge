import LMProof.MambaLower
import LMProof.Fno

/-!
# The Fourier neural operator over any tensor backend (A11)

`forwardFno` is `Fno.forward` written once against `Ops` (`linear`, `add`),
`EncOps` (`bias`, `gelu`), `MlaOps.transpose`, and one more operation,
`FnoOps.spectral`, the spectral convolution. Activations are `points ×
channels` (row `n · M + m` is grid point `(n, m)`), so every 1 × 1
convolution is a `linear`. `fnoWeights` prepares the weights on the host:
each 1 × 1 convolution's weight as a matrix and each block's spectral bias as
its own row.

A backend computes the spectral convolution as it likes. libtorch runs
`rfftn` and `irfftn`; XLA and tileproof multiply by the DFT's matrices for
the kept modes (cosines and sines made on the host). The reference instance
is `Fno.forward` bit for bit (`lmproof-fno`).
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Fno

class FnoOps (m : Type → Type) (T : Type) where
  /-- neuraloperator's spectral convolution without its bias, on `(N·M) × Ci`
  input: `(N·M) × Co`. `w` is `in × out × m₁ × kc × 2` (real, imaginary). -/
  spectral (Ci Co N M m1 kc : Nat) (w x : T) : m T

/-- The weights `forwardFno` reads: a 1 × 1 convolution's `o × i × 1 × 1`
weight as `o × i`, and `fno_blocks.convs.bias` split by block. -/
def fnoWeights (c : Fno.Config) (w : String → FloatArray) : Array (String × List Nat × FloatArray) := Id.run do
  let mut out := #[]
  for (nm, s) in c.specs do
    if nm == "fno_blocks.convs.bias" then
      let b := w nm
      for l in [0:c.layers] do
        out := out.push (s!"fno_blocks.convs.bias.{l}", [c.width], ⟨b.data.extract (l * c.width) ((l + 1) * c.width)⟩)
    else
      match s with
      | [o, i, 1, 1] => out := out.push (nm, [o, i], w nm)
      | _ => out := out.push (nm, s, w nm)
  return out

variable [Monad m] [Ops m T] [EncOps m T] [MlaOps m T] [FnoOps m T]

/-- The FNO on a `inC × N × M` grid given as `(N·M) × inC`: `outC × (N·M)`. -/
def forwardFno (c : Fno.Config) (w : String → T) (N M : Nat) (x : T) : m T := do
  let P := N * M
  let lin (nm : String) (o i : Nat) (h : T) : m T := do
    EncOps.bias P o (← Ops.linear P o i (w (nm ++ ".weight")) h) (w (nm ++ ".bias"))
  let mlp (nm : String) (i hd o : Nat) (h : T) : m T := do
    lin s!"{nm}.fcs.1" o hd (← EncOps.gelu (← lin s!"{nm}.fcs.0" hd i h))
  let W := c.width
  let mut h ← mlp "lifting" c.inC c.liftC W x
  for l in [0:c.layers] do
    let sk ← Ops.linear P W W (w s!"fno_blocks.fno_skips.{l}.weight") h
    let sp ← FnoOps.spectral W W N M c.m1 c.cols (w s!"fno_blocks.convs.weight.{l}.tensor") h
    let y ← Ops.add (← EncOps.bias P W sp (w s!"fno_blocks.convs.bias.{l}")) sk
    h ← if l + 1 < c.layers then EncOps.gelu y else pure y
  MlaOps.transpose P c.outC (← mlp "projection" W c.projC c.outC h)

/-- The DFT's matrices for the kept modes of an `N × M` grid, as a backend
that multiplies matrices needs them (`kc ≤ M/2`):

* `cosC`, `sinC` (`M × kc`): `cos`, `sin` of `2π b m / M`;
* `cosR`, `sinR` (`N × m₁`): of `2π f(r) n / N`, `f` = `Fno.rowFreq`;
* `invC`, `invS` (`kc × M`): `cos`, `sin` of `2π b m / M`, doubled for `b ≥ 1`
  and the sine zero for `b = 0` (the real inverse). -/
structure DftTables where
  cosC : FloatArray
  sinC : FloatArray
  cosR : FloatArray
  sinR : FloatArray
  invC : FloatArray
  invS : FloatArray

def dftTables (N M m1 kc : Nat) : DftTables := Id.run do
  let mut cosC := #[]
  let mut sinC := #[]
  for mm in [0:M] do
    for b in [0:kc] do
      let (co, s) := twiddle b mm M
      cosC := cosC.push co
      sinC := sinC.push s
  let mut cosR := #[]
  let mut sinR := #[]
  for n in [0:N] do
    for r in [0:m1] do
      let (co, s) := twiddle (rowFreq m1 N r) n N
      cosR := cosR.push co
      sinR := sinR.push s
  let mut invC := #[]
  let mut invS := #[]
  for b in [0:kc] do
    for mm in [0:M] do
      let (co, s) := twiddle b mm M
      invC := invC.push (if b == 0 then co else 2 * co)
      invS := invS.push (if b == 0 then 0 else 2 * s)
  return ⟨⟨cosC⟩, ⟨sinC⟩, ⟨cosR⟩, ⟨sinR⟩, ⟨invC⟩, ⟨invS⟩⟩

instance referenceFno : FnoOps Id FloatArray where
  spectral Ci Co N M m1 kc w x :=
    transposeArr Co (N * M) (spectralConv Ci Co N M m1 kc w (transposeArr (N * M) Ci x))

/-- `Fno.forward` through the lowering on arrays (the reference instances). -/
def referenceFnoForward (c : Fno.Config) (w : String → FloatArray) (N M : Nat) (x : FloatArray) : FloatArray :=
  let pw := fnoWeights c w
  let get := fun nm => ((pw.find? (·.1 == nm)).map (·.2.2)).getD .empty
  forwardFno (m := Id) c get N M (transposeArr (c.inC) (N * M) x)

end LMProof.Lower
