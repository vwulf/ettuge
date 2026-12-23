import LMProof.MambaLower
import LMProof.VitLower
import LMProof.Qwen35

/-!
# Qwen3.5 (Gated DeltaNet) over any tensor backend (A9)

`forwardQwen35` is `Qwen35.logits` written once against `Ops`, `MlaOps`
(`narrow`, `concat`, `ropeWith`), `VitOps.view`, `MambaOps` (`conv`, `silu`) and three more
operations, `DeltaOps`:

* `l2norm`: each row times `1 / √(Σ x² + 10⁻⁶)`;
* `sigmoidMul x g`: `x ⊙ σ(g)`, the attention layers' output gate;
* `delta`: the gated delta rule on every value head, rates and gates
  included (`Qwen35.deltaHeads`).

`VitOps.view` marks where the rows are regrouped (a `rows × (heads · hd)`
matrix read as `(rows · heads) × hd`), for backends whose tensors carry a shape.

A backend is free to run the rule in any grouping of its steps. libtorch and
XLA run a log-depth doubling scan over the steps as affine maps
`S ↦ A S + B` (`A = e^g (I − β k kᵀ)`, `B = β k vᵀ`), composing each with the
one `s` back, `s = 1, 2, 4, …`; tileproof runs it in chunks (each chunk's
states from its own steps, then a carry of the chunk totals), the shape of
`DeltaNet.chunked`. On `Float` the regrouping changes the rounding only:
over any lawful action it is exact (`DeltaNet.chunked_eq`; the doubling scan
regroups by the same associativity, `DeltaNet.comb_assoc`).

The gated attention's queries and gates are interleaved per head, so
`narrow` on the `(n · heads) × 2hd` view separates them; RoPE on the first
`rot` entries of each head is `ropeWith` on the `(n · heads) × rot` slice with
tables repeated per head (`Qwen35.ropeTables`), then `concat` with the rest.

`qwenWeights` prepares the weights on the host: RMSNorm weights `1 + w` where
the model uses them, the convolution weight read as `convDim × K`, and a zero
convolution bias. `referenceQwen` (`FloatArray`, the rule token by token) is
bit for bit `Qwen35.logits`.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Qwen35

class DeltaOps (m : Type → Type) (T : Type) where
  /-- Each of `rows` rows of width `d` times `1 / √(Σ x² + 10⁻⁶)`. -/
  l2norm (rows d : Nat) (x : T) : m T
  /-- `x ⊙ σ(g)`, entrywise. -/
  sigmoidMul (x g : T) : m T
  /-- The gated delta rule from a zero state on every value head (`Qwen35.deltaHeads`):
  `q`, `k` are `n × (kHeads · dk)`, `v` `n × (vHeads · dv)`, `a`, `b` `n × vHeads`,
  `aLog`, `dtBias` `vHeads`. Returns the outputs, `n × (vHeads · dv)`. -/
  delta (n kHeads vHeads dk dv : Nat) (q k v a b aLog dtBias : T) : m T

/-- Is this RMSNorm weight used as `1 + w`? (All but the DeltaNet heads' norm.) -/
def shifted (name : String) : Bool :=
  name.endsWith "layernorm.weight" || name.endsWith "q_norm.weight" || name.endsWith "k_norm.weight" ||
    name == "model.language_model.norm.weight"

/-- The weights `forwardQwen35` reads, with their shapes and values, from the
checkpoint's `w`: `1 + w` for the shifted norms, the convolution weight as
`convDim × K`, and a zero bias for it (`….conv1d.bias`). -/
def qwenWeights (c : Qwen35.Config) (w : String → FloatArray) : Array (String × List Nat × FloatArray) := Id.run do
  let mut out := #[]
  for (nm, s) in c.specs do
    if nm.endsWith "conv1d.weight" then
      out := out.push (nm, [c.convDim, c.convK], w nm)
      out := out.push ((nm.replace "conv1d.weight" "conv1d.bias"), [c.convDim], ⟨Array.replicate c.convDim 0⟩)
    else if shifted nm then out := out.push (nm, s, mapArr (1 + ·) (w nm))
    else out := out.push (nm, s, w nm)
  return out

variable [Monad m] [Ops m T] [MlaOps m T] [VitOps m T] [MambaOps m T] [DeltaOps m T]

/-- RoPE on the first `rot` entries of each `hd`-wide head of `n × (heads · hd)`. -/
def partialRopeL (c : Qwen35.Config) (n heads : Nat) (x : T) : m T := do
  let hd := c.headDim
  let rot := c.rotary
  let r := n * heads
  let (cs, sn) := ropeTables c n heads
  let y ← MlaOps.ropeWith r r 1 rot cs sn false (← MlaOps.narrow r hd 0 rot x)
  if rot == hd then return y
  MlaOps.concat r rot (hd - rot) y (← MlaOps.narrow r hd rot (hd - rot) x)

/-- A gated attention layer's mixer (`Qwen35.attnMixer`). `w` gives prepared weights. -/
def attnMixerL (c : Qwen35.Config) (w : String → T) (p : String) (n : Nat) (x : T) : m T := do
  let d := c.dModel
  let hd := c.headDim
  let H := c.nHeads
  let qg ← VitOps.view (n * H) (2 * hd) (← Ops.linear n (H * 2 * hd) d (w (p ++ "q_proj.weight")) x)
  let q ← MlaOps.narrow (n * H) (2 * hd) 0 hd qg
  let gate ← MlaOps.narrow (n * H) (2 * hd) hd hd qg
  let q ← partialRopeL c n H (← Ops.rmsnorm c.eps (n * H) hd q (w (p ++ "q_norm.weight")))
  let k ← VitOps.view (n * c.nKv) hd (← Ops.linear n (c.nKv * hd) d (w (p ++ "k_proj.weight")) x)
  let k ← partialRopeL c n c.nKv (← Ops.rmsnorm c.eps (n * c.nKv) hd k (w (p ++ "k_norm.weight")))
  let v ← Ops.linear n (c.nKv * hd) d (w (p ++ "v_proj.weight")) x
  let att ← Ops.attention 1 n H c.nKv hd q k v
  Ops.linear n d (H * hd) (w (p ++ "o_proj.weight")) (← DeltaOps.sigmoidMul att (← VitOps.view n (H * hd) gate))

/-- A Gated DeltaNet layer's mixer (`Qwen35.deltaMixer`). -/
def deltaMixerL (c : Qwen35.Config) (w : String → T) (p : String) (n : Nat) (x : T) : m T := do
  let d := c.dModel
  let kd := c.keyDim
  let vd := c.valueDim
  let cd := c.convDim
  let qkv ← Ops.linear n cd d (w (p ++ "in_proj_qkv.weight")) x
  let u ← MambaOps.silu (← MambaOps.conv n cd c.convK qkv (w (p ++ "conv1d.weight")) (w (p ++ "conv1d.bias")))
  let q ← Ops.scale (1 / Float.sqrt c.dk.toFloat) (← DeltaOps.l2norm (n * c.kHeads) c.dk (← VitOps.view (n * c.kHeads) c.dk (← MlaOps.narrow n cd 0 kd u)))
  let k ← DeltaOps.l2norm (n * c.kHeads) c.dk (← VitOps.view (n * c.kHeads) c.dk (← MlaOps.narrow n cd kd kd u))
  let v ← MlaOps.narrow n cd (2 * kd) vd u
  let z ← Ops.linear n vd d (w (p ++ "in_proj_z.weight")) x
  let b ← Ops.linear n c.vHeads d (w (p ++ "in_proj_b.weight")) x
  let a ← Ops.linear n c.vHeads d (w (p ++ "in_proj_a.weight")) x
  let o ← DeltaOps.delta n c.kHeads c.vHeads c.dk c.dv q k v a b (w (p ++ "A_log")) (w (p ++ "dt_bias"))
  let normed ← Ops.rmsnorm c.eps (n * c.vHeads) c.dv (← VitOps.view (n * c.vHeads) c.dv o) (w (p ++ "norm.weight"))
  Ops.linear n d vd (w (p ++ "out_proj.weight")) (← Ops.swiglu z (← VitOps.view n vd normed))

/-- Qwen3.5's logits, `n × vocab`, for the tokens `ids`, from prepared weights
(`qwenWeights`). -/
def forwardQwen35 (c : Qwen35.Config) (w : String → T) (ids : Array Nat) : m T := do
  let n := ids.size
  let d := c.dModel
  let emb := w "model.language_model.embed_tokens.weight"
  let mut x ← Ops.embed d ids emb
  for i in [0:c.nLayers] do
    let p := pre i
    let h ← Ops.rmsnorm c.eps n d x (w (p ++ "input_layernorm.weight"))
    let mx ← if c.full[i]! then attnMixerL c w (p ++ "self_attn.") n h
      else deltaMixerL c w (p ++ "linear_attn.") n h
    x ← Ops.add x mx
    let h ← Ops.rmsnorm c.eps n d x (w (p ++ "post_attention_layernorm.weight"))
    let g ← Ops.linear n c.ffn d (w (p ++ "mlp.gate_proj.weight")) h
    let u ← Ops.linear n c.ffn d (w (p ++ "mlp.up_proj.weight")) h
    x ← Ops.add x (← Ops.linear n d c.ffn (w (p ++ "mlp.down_proj.weight")) (← Ops.swiglu g u))
  let y ← Ops.rmsnorm c.eps n d x (w "model.language_model.norm.weight")
  Ops.linear n c.vocab d emb y

instance referenceQwen : DeltaOps Id FloatArray where
  l2norm rows d x := l2normRows rows d x
  sigmoidMul x g := zipArr (fun y gg => y * sigmoid gg) x g
  delta n kH vH dk dv q k v a b aLog dtB := deltaHeads .seq n kH vH dk dv q k v a b aLog dtB

end LMProof.Lower
