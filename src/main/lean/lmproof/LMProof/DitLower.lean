import LMProof.MambaLower
import LMProof.VitLower
import LMProof.Dit

/-!
# Stable Diffusion 3's transformer over any tensor backend (A10)

`forwardDit` is `Dit.forward` written once against `Ops` (`embed`, `linear`,
`add`), `EncOps` (`bias`, `attentionBi`), `MlaOps` (`narrow`, `transpose`),
`VitOps` (`catRows`, `view`), `MambaOps.silu`, and three more operations,
`DitOps`:

* `modulate`: LayerNorm with no weights (`eps = 1e-6`), then `· (1 + scale) + shift`,
  the adaLN of every block;
* `gated`: `x + g ⊙ y`, `g` a row broadcast down, the gated residual;
* `geluTanh`: the tanh GELU of the feed-forward layers.

The patches are gathers and views: the latent `C × H × W` is read as the
`(C·H·Gw) × p` matrix of its rows of `p` pixels (as ViT's lowering reads an
image), and the output goes back to a latent by a view, a transpose, a gather
of rows of `p` and a view. The conditioning's `6D`-wide vectors are cut by
`narrow`, the joint attention's two halves by gathers.

The sinusoidal timestep embedding (`1 × 256`) is made on the host and passed
in, as the latent and the text are. The sampler stays on the host too:
`Dit.sampleM` with the backend's velocity is `Dit.sample` itself in `Id`
(`sampleM_pure`).

The reference instance is `Dit.forward` bit for bit (`lmproof-dit`).
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Dit

class DitOps (m : Type → Type) (T : Type) where
  /-- LayerNorm of `rows` rows of width `d` with no weights (`eps = 1e-6`), then
  `· (1 + scale) + shift`, `scale` and `shift` each `1 × d`. -/
  modulate (rows d : Nat) (x scale shift : T) : m T
  /-- `x + g ⊙ y` on `rows × d`, `g` (`1 × d`) broadcast down. -/
  gated (rows d : Nat) (x g y : T) : m T
  /-- PyTorch's `gelu(approximate="tanh")`, entrywise. -/
  geluTanh (x : T) : m T

/-- The weights `forwardDit` reads, in the shapes it reads them. -/
def ditSpecs (c : Dit.Config) : Array (String × List Nat) :=
  c.specs.map fun (nm, s) =>
    if nm == "pos_embed.proj.weight" then (nm, [c.dim, c.inC * c.patch * c.patch])
    else if nm == "pos_embed.pos_embed" then (nm, [c.posMax * c.posMax, c.dim])
    else (nm, s)

/-- The rows of the position table for each token: the centre crop. -/
def posRows (c : Dit.Config) (Gh Gw : Nat) : Array Nat := Id.run do
  let top := (c.posMax - Gh) / 2
  let left := (c.posMax - Gw) / 2
  let mut ids := #[]
  for r in [0:Gh] do
    for q in [0:Gw] do ids := ids.push ((top + r) * c.posMax + (left + q))
  return ids

/-- The rows of `p` outputs, in the order `(channel, gy, ky, gx)`, of the
`(C·N·p) × p` matrix whose rows are `(channel, token, ky)`: the latent. -/
def unpatchRows (C Gh Gw p : Nat) : Array Nat := Id.run do
  let mut ids := #[]
  for ch in [0:C] do
    for gy in [0:Gh] do
      for ky in [0:p] do
        for gx in [0:Gw] do ids := ids.push ((ch * (Gh * Gw) + gy * Gw + gx) * p + ky)
  return ids

variable [Monad m] [Ops m T] [EncOps m T] [MlaOps m T] [VitOps m T] [MambaOps m T] [DitOps m T]

/-- `x Wᵀ + b`, the weights named `nm.weight`, `nm.bias`. -/
def ditLin (w : String → T) (nm : String) (rows o i : Nat) (x : T) : m T := do
  EncOps.bias rows o (← Ops.linear rows o i (w (nm ++ ".weight")) x) (w (nm ++ ".bias"))

/-- One joint block (`Dit.block`); `sc = SiLU(c)`. -/
def ditBlock (c : Dit.Config) (w : String → T) (i n mt : Nat) (last : Bool) (sc x e : T) : m (T × T) := do
  let D := c.dim
  let p := s!"transformer_blocks.{i}."
  let mo ← ditLin w (p ++ "norm1.linear") 1 (6 * D) D sc
  let ch (k : Nat) : m T := MlaOps.narrow 1 (6 * D) (k * D) D mo
  let nx ← DitOps.modulate n D x (← ch 1) (← ch 0)
  let wc := if last then 2 * D else 6 * D
  let mc ← ditLin w (p ++ "norm1_context.linear") 1 wc D sc
  let cc (k : Nat) : m T := MlaOps.narrow 1 wc (k * D) D mc
  let ne ← if last then DitOps.modulate mt D e (← cc 0) (← cc 1)
    else DitOps.modulate mt D e (← cc 1) (← cc 0)
  let a := p ++ "attn."
  let both (img txt : String) : m T := do
    VitOps.catRows n mt D (← ditLin w (a ++ img) n D D nx) (← ditLin w (a ++ txt) mt D D ne)
  let q ← both "to_q" "add_q_proj"
  let k ← both "to_k" "add_k_proj"
  let v ← both "to_v" "add_v_proj"
  let att ← EncOps.attentionBi 1 (n + mt) c.nHeads c.headDim q k v
  let ax ← ditLin w (a ++ "to_out.0") n D D (← Ops.embed D (Array.range n) att)
  let x ← DitOps.gated n D x (← ch 2) ax
  let ff (nm : String) (rows : Nat) (h : T) : m T := do
    ditLin w (nm ++ ".net.2") rows D (4 * D)
      (← DitOps.geluTanh (← ditLin w (nm ++ ".net.0.proj") rows (4 * D) D h))
  let x ← DitOps.gated n D x (← ch 5) (← ff (p ++ "ff") n (← DitOps.modulate n D x (← ch 4) (← ch 3)))
  if last then return (x, e)
  let ae ← ditLin w (a ++ "to_add_out") mt D D (← Ops.embed D ((Array.range mt).map (n + ·)) att)
  let e ← DitOps.gated mt D e (← cc 2) ae
  let e ← DitOps.gated mt D e (← cc 5) (← ff (p ++ "ff_context") mt (← DitOps.modulate mt D e (← cc 4) (← cc 3)))
  return (x, e)

/-- The velocity (`(outC·H) × W`) for the latent `x` (read as `(inC·H·W/p) × p`),
the timestep's embedding `temb` (`1 × 256`, `Dit.timestepEmb`), `mt` rows of text
`ctx` (`mt × jointDim`) and the pooled text `pooled` (`1 × pooledDim`): `Dit.forward`. -/
def forwardDit (c : Dit.Config) (w : String → T) (H W mt : Nat) (x temb ctx pooled : T) : m T := do
  let D := c.dim
  let p := c.patch
  let g : Vit.Grid := { C := c.inC, Gh := H / p, Gw := W / p, p := p }
  let n := g.N
  let te := "time_text_embed.timestep_embedder."
  let tx := "time_text_embed.text_embedder."
  let ta ← ditLin w (te ++ "linear_2") 1 D D (← MambaOps.silu (← ditLin w (te ++ "linear_1") 1 D 256 temb))
  let tb ← ditLin w (tx ++ "linear_2") 1 D D
    (← MambaOps.silu (← ditLin w (tx ++ "linear_1") 1 D c.pooledDim pooled))
  let cond ← Ops.add ta tb
  let sc ← MambaOps.silu cond
  let toks ← VitOps.view n g.F (← Ops.embed p (patchRows g 1) x)
  let mut h ← Ops.add (← ditLin w "pos_embed.proj" n D g.F toks)
    (← Ops.embed D (posRows c g.Gh g.Gw) (w "pos_embed.pos_embed"))
  let mut e ← ditLin w "context_embedder" mt D c.jointDim ctx
  for i in [0:c.nLayers] do
    let (h', e') ← ditBlock c w i n mt (i + 1 == c.nLayers) sc h e
    h := h'
    e := e'
  let mo ← ditLin w "norm_out.linear" 1 (2 * D) D sc
  let y ← ditLin w "proj_out" n (p * p * c.outC) D
    (← DitOps.modulate n D h (← MlaOps.narrow 1 (2 * D) 0 D mo) (← MlaOps.narrow 1 (2 * D) D D mo))
  let yt ← MlaOps.transpose (n * p * p) c.outC (← VitOps.view (n * p * p) c.outC y)
  let rows ← Ops.embed p (unpatchRows c.outC g.Gh g.Gw p) (← VitOps.view (c.outC * n * p) p yt)
  VitOps.view (c.outC * H) W rows

/-- Classifier-free guidance, `v_u + g (v_c − v_u)` (`Dit.guided`). -/
def guidedDit (c : Dit.Config) (w : String → T) (H W mt : Nat) (g : Float) (x temb ctxU pooledU ctxC pooledC : T) :
    m T := do
  let vu ← forwardDit c w H W mt x temb ctxU pooledU
  let vc ← forwardDit c w H W mt x temb ctxC pooledC
  Ops.add vu (← Ops.scale g (← Ops.add vc (← Ops.scale (-1) vu)))

instance referenceDit : DitOps Id FloatArray where
  modulate rows d x s sh := Dit.modulate rows d x s sh
  gated rows d x g y := Dit.gated rows d x g y
  geluTanh x := Bert.mapArr Dit.geluTanh x

/-- `Dit.forward` through the lowering on arrays (the reference instances). -/
def referenceDitForward (c : Dit.Config) (w : String → FloatArray) (H W : Nat) (x : FloatArray) (t : Float)
    (ctx pooled : FloatArray) : FloatArray :=
  forwardDit (m := Id) c w H W (ctx.size / c.jointDim) x (timestepEmb t) ctx pooled

end LMProof.Lower
