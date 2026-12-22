import LMProof.Ops
import LMProof.Mla

/-!
# Multi-head latent attention over any tensor backend (A4)

MLA in its absorbed form needs only a few operations beyond `Lower.Ops`:
column slices, column concatenation, transposition, RoPE from given tables,
and causal attention whose keys and values have their own widths and scale.
`MlaOps` names them, plus DeepSeek's MoE layer (`moeDs`). `forwardMla` is the
DeepSeek-V3 decoder written once against `Ops` and `MlaOps`.

**The absorbed form as multi-query attention.** Per head `h`, the query is
`[q̃ₕ, qrₕ]` with `q̃ₕ = qnₕ W_UKₕ` (`kvLora` wide), and every head shares one
key `[cⱼ, krⱼ]` and one value `cⱼ`. That is causal attention with one key/value
head, key width `kvLora + rope` and value width `kvLora`; each head's output,
the weighted latent, then goes through its own `W_UVₕ`. `headAbsorbed_eq`
(`LMProof.Mla`) proves this equals the decompressed attention, so a backend
needs no MLA-specific attention kernel: tileproof's `causalAttention`, libtorch's
matmul and softmax, XLA's `dot_general` all serve as they are.

`W_UKₕᵀ` and `W_UVₕ` are slices of `kv_b_proj`'s transpose, taken in the
program (`transpose`, `narrow`).

`reference` is the instance over `FloatArray`. `forwardMla` over it is not
bit for bit `Mla.logits` (the sums are in another order), and `lmproof-mla`
checks it to 1e-15; the backends are then checked against `Mla.logits`.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Mla

class MlaOps (m : Type → Type) (T : Type) where
  /-- Columns `c₀ … c₀ + k - 1` of a `rows × w` matrix. -/
  narrow (rows w c₀ k : Nat) (x : T) : m T
  /-- `[x, y]`: `rows × a` and `rows × b` side by side. -/
  concat (rows a b : Nat) (x y : T) : m T
  /-- The transpose of an `r × c` matrix. -/
  transpose (r c : Nat) (x : T) : m T
  /-- RoPE from tables `cos`, `sin` (`n × hd/2`, row `r` at position `r % n`) on
  `heads` heads of width `hd`; `interleave` takes pairs `(x₂ᵢ, x₂ᵢ₊₁)` and writes
  all first components, then all second (`Mla.rotateSlice`). -/
  ropeWith (rows n heads hd : Nat) (cos sin : FloatArray) (interleave : Bool) (x : T) : m T
  /-- Causal attention, `nh` query heads over `nkv` key/value heads, keys `dk`
  wide and values `dv` wide, scores times `scale`. -/
  attentionQK (batch n nh nkv dk dv : Nat) (scale : Float) (q k v : T) : m T
  /-- DeepSeek's MoE layer (`Mla.moe`): router `E × d`, correction `bias`,
  routed experts' `gate`, `up` (`f × d`), `down` (`d × f`), and the shared
  expert's (`fs` wide). Returns the output and the router logits. -/
  moeDs (c : Mla.Config) (rows : Nat) (h router bias : T) (gate up down : Array T)
    (sg su sd : T) : m (T × T)

variable [Monad m] [Ops m T] [MlaOps m T]

/-- One MLA layer's attention, absorbed (see the module doc). -/
def mlaAttention (c : Mla.Config) (w : String → T) (p : String) (batch n : Nat) (h : T) : m T := do
  let rows := batch * n
  let d := c.dModel
  let H := c.nHeads
  let L := c.kvLora
  let R := c.rope
  let qk := c.qkDim
  let bw := c.nope + c.vDim
  let a := p ++ "self_attn."
  let q ← match c.qLora with
    | some r =>
      let qa ← Ops.rmsnorm c.eps rows r (← Ops.linear rows r d (w (a ++ "q_a_proj.weight")) h)
        (w (a ++ "q_a_layernorm.weight"))
      Ops.linear rows (H * qk) r (w (a ++ "q_b_proj.weight")) qa
    | none => Ops.linear rows (H * qk) d (w (a ++ "q_proj.weight")) h
  let ckv ← Ops.linear rows (L + R) d (w (a ++ "kv_a_proj_with_mqa.weight")) h
  let lat ← Ops.rmsnorm c.eps rows L (← MlaOps.narrow rows (L + R) 0 L ckv) (w (a ++ "kv_a_layernorm.weight"))
  let (cs, sn) := c.ropeTables n
  let kr ← MlaOps.ropeWith rows n 1 R cs sn c.interleave (← MlaOps.narrow rows (L + R) L R ckv)
  let kvbT ← MlaOps.transpose (H * bw) L (w (a ++ "kv_b_proj.weight"))
  -- Each head's absorbed query `[qnₕ W_UKₕ, rope(qrₕ)]`.
  let mut qs : Option T := none
  for hh in [0:H] do
    let qn ← MlaOps.narrow rows (H * qk) (hh * qk) c.nope q
    let qr ← MlaOps.ropeWith rows n 1 R cs sn c.interleave (← MlaOps.narrow rows (H * qk) (hh * qk + c.nope) R q)
    let wuk ← MlaOps.narrow L (H * bw) (hh * bw) c.nope kvbT
    let qh ← MlaOps.concat rows L R (← Ops.linear rows L c.nope wuk qn) qr
    qs ← match qs with
      | none => pure (some qh)
      | some acc => some <$> MlaOps.concat rows (hh * (L + R)) (L + R) acc qh
  let qcat := qs.getD h
  let k ← MlaOps.concat rows L R lat kr
  let att ← MlaOps.attentionQK batch n H 1 (L + R) L c.scale qcat k lat
  -- Each head's weighted latent through its `W_UVₕ`.
  let mut os : Option T := none
  for hh in [0:H] do
    let wuv ← MlaOps.transpose L c.vDim (← MlaOps.narrow L (H * bw) (hh * bw + c.nope) c.vDim kvbT)
    let oh ← Ops.linear rows c.vDim L wuv (← MlaOps.narrow rows (H * L) (hh * L) L att)
    os ← match os with
      | none => pure (some oh)
      | some acc => some <$> MlaOps.concat rows (hh * c.vDim) c.vDim acc oh
  Ops.linear rows d (H * c.vDim) (w (a ++ "o_proj.weight")) (os.getD h)

/-- The DeepSeek-V3 decoder (`Mla.logits`) with absorbed attention: the
`(batch · n) × vocab` logits and each MoE layer's router logits. -/
def forwardMla (c : Mla.Config) (w : String → T) (batch n : Nat) (ids : Array Nat) :
    m (T × Array T) := do
  let rows := batch * n
  let d := c.dModel
  let mut x ← Ops.embed d ids (w "model.embed_tokens.weight")
  let mut routers := #[]
  for i in [0:c.nLayers] do
    let p := Mla.layerPrefix i
    let h ← Ops.rmsnorm c.eps rows d x (w (p ++ "input_layernorm.weight"))
    x ← Ops.add x (← mlaAttention c w p batch n h)
    let h ← Ops.rmsnorm c.eps rows d x (w (p ++ "post_attention_layernorm.weight"))
    if i < c.firstDense then
      let g ← Ops.linear rows c.ffn d (w (p ++ "mlp.gate_proj.weight")) h
      let u ← Ops.linear rows c.ffn d (w (p ++ "mlp.up_proj.weight")) h
      x ← Ops.add x (← Ops.linear rows d c.ffn (w (p ++ "mlp.down_proj.weight")) (← Ops.swiglu g u))
    else
      let e := p ++ "mlp."
      let ex := fun nm => (Array.range c.experts).map fun j => w (e ++ s!"experts.{j}.{nm}_proj.weight")
      let (y, rl) ← MlaOps.moeDs c rows h (w (e ++ "gate.weight")) (w (e ++ "gate.e_score_correction_bias"))
        (ex "gate") (ex "up") (ex "down") (w (e ++ "shared_experts.gate_proj.weight"))
        (w (e ++ "shared_experts.up_proj.weight")) (w (e ++ "shared_experts.down_proj.weight"))
      routers := routers.push rl
      x ← Ops.add x y
  let y ← Ops.rmsnorm c.eps rows d x (w "model.norm.weight")
  return (← Ops.linear rows c.vocab d (w "lm_head.weight") y, routers)

/-! ## The reference instance -/

/-- Columns `c₀ … c₀ + k - 1` of a `rows × w` array. -/
def narrowArr (rows w c₀ k : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * k)
  for r in [0:rows] do
    for j in [0:k] do out := out.push x[r * w + c₀ + j]!
  return out

def concatArr (rows a b : Nat) (x y : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * (a + b))
  for r in [0:rows] do
    for j in [0:a] do out := out.push x[r * a + j]!
    for j in [0:b] do out := out.push y[r * b + j]!
  return out

def transposeArr (r c : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (r * c)
  for j in [0:c] do
    for i in [0:r] do out := out.push x[i * c + j]!
  return out

/-- RoPE from tables, every head of every row (`Mla.rotateSlice`'s layouts). -/
def ropeArr (rows n heads hd : Nat) (cs sn : FloatArray) (interleave : Bool) (x : FloatArray) :
    FloatArray := Id.run do
  let half := hd / 2
  let mut out := FloatArray.emptyWithCapacity x.size
  for r in [0:rows] do
    let p := r % n
    for hh in [0:heads] do
      let off := (r * heads + hh) * hd
      let mut snd := FloatArray.emptyWithCapacity half
      for i in [0:half] do
        let co := cs[p * half + i]!
        let si := sn[p * half + i]!
        let (a, b) := if interleave then (x[off + 2 * i]!, x[off + 2 * i + 1]!) else (x[off + i]!, x[off + half + i]!)
        out := out.push (a * co - b * si)
        snd := snd.push (b * co + a * si)
      for v in snd do out := out.push v
  return out

/-- Causal attention with key width `dk`, value width `dv` and scale `scale`. -/
def attentionQKArr (batch n nh nkv dk dv : Nat) (scale : Float) (q k v : FloatArray) : FloatArray := Id.run do
  let group := nh / nkv
  let mut out := zeros (batch * n * nh * dv)
  for b in [0:batch] do
    for hh in [0:nh] do
      let kh := hh / group
      for i in [0:n] do
        let qi := (b * n + i) * nh * dk + hh * dk
        let mut s := FloatArray.emptyWithCapacity (i + 1)
        for j in [0:i + 1] do
          let kj := (b * n + j) * nkv * dk + kh * dk
          let mut acc := 0.0
          for l in [0:dk] do acc := acc + q[qi + l]! * k[kj + l]!
          s := s.push (acc * scale)
        let p := Mla.softmaxN s
        let o := ((b * n + i) * nh + hh) * dv
        for j in [0:i + 1] do
          let vj := (b * n + j) * nkv * dv + kh * dv
          for l in [0:dv] do out := out.set! (o + l) (out[o + l]! + p[j]! * v[vj + l]!)
  return out

/-- DeepSeek's MoE on arrays: `Mla.routeDs`, `Moe.dispatch`, the shared expert. -/
def moeDsArr (c : Mla.Config) (rows : Nat) (h router bias : FloatArray) (gate up down : Array FloatArray)
    (sg su sd : FloatArray) : FloatArray × FloatArray :=
  let d := c.dModel
  let logits := matNT rows c.experts d h router
  let sel := (Array.range rows).map (routeDs c bias logits)
  let x := Moe.rowsOf d rows h
  let routed := Moe.dispatch Moe.addRow Moe.scaleRow c.experts sel
    (fun j rs => Moe.expertRows d c.moeFfn (gate.getD j .empty) (up.getD j .empty) (down.getD j .empty) x rs)
    (Array.replicate rows (zeros d))
  let shared := Mla.mlp rows d (c.moeFfn * c.nShared) sg su sd h
  (ProofFormer.AD.addArr (Moe.ofRows routed) shared, logits)

instance referenceMla : MlaOps Id FloatArray where
  narrow rows w c₀ k x := narrowArr rows w c₀ k x
  concat rows a b x y := concatArr rows a b x y
  transpose r c x := transposeArr r c x
  ropeWith rows n heads hd cs sn il x := ropeArr rows n heads hd cs sn il x
  attentionQK batch n nh nkv dk dv scale q k v := attentionQKArr batch n nh nkv dk dv scale q k v
  moeDs c rows h router bias gate up down sg su sd := moeDsArr c rows h router bias gate up down sg su sd

end LMProof.Lower
