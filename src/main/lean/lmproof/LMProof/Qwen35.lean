import LMProof.DeltaNet
import LMProof.Hf

/-!
# Qwen3.5's text model: Gated DeltaNet and gated attention (A9)

Qwen3.5 (and Qwen3-Next before it) is a hybrid: three of every four layers are
linear attention by the gated delta rule (`LMProof.DeltaNet`), the fourth is
full softmax attention. As Hugging Face's `Qwen3_5ForCausalLM` computes the
text model:

* every layer is `x + mixer(norm x)`, then `x + mlp(norm x)` (SwiGLU); the
  norms are RMSNorm with weight `1 + w`;
* a **Gated DeltaNet** layer projects `x` to queries, keys and values (`qkv`),
  runs a causal depthwise convolution and SiLU over them, L2-normalises each
  query and key head and scales the queries by `1/√dk`; the rate is
  `β = σ(b)`, the gate `g = −exp(A_log) · softplus(a + dt_bias)`; then the
  rule, per value head (a key head serves `hv / hk` value heads), and an
  RMSNorm of each head's output gated by `SiLU(z)`;
* a **gated attention** layer has RMSNorm on each query and key head, RoPE on
  the first quarter of each head (`rotate_half` pairs, base 10⁷), grouped
  queries, and multiplies the output by `σ(gate)`, a second half of `q_proj`;
* the head is the embedding (tied).

Text only: the vision tower and the multi-token-prediction layer are not read.
For text, Qwen3.5's three-axis RoPE has the same position on every axis, which
is the one-axis RoPE here.
-/

namespace LMProof.Qwen35

open LMProof.Model LMProof.DeltaNet

structure Config where
  vocab : Nat
  dModel : Nat
  nLayers : Nat
  ffn : Nat
  /-- `true` for full attention, `false` for Gated DeltaNet. -/
  full : Array Bool
  nHeads : Nat
  nKv : Nat
  headDim : Nat
  rotary : Nat
  theta : Float
  kHeads : Nat
  vHeads : Nat
  dk : Nat
  dv : Nat
  convK : Nat
  eps : Float
  deriving Repr

def Config.keyDim (c : Config) : Nat := c.kHeads * c.dk
def Config.valueDim (c : Config) : Nat := c.vHeads * c.dv
def Config.convDim (c : Config) : Nat := 2 * c.keyDim + c.valueDim

def pre (i : Nat) : String := s!"model.language_model.layers.{i}."

/-- Columns `c₀ … c₀ + k − 1` of a `rows × w` matrix. -/
def cols (rows w c₀ k : Nat) (x : FloatArray) : FloatArray := Mamba.cols rows w c₀ k x

def mapArr (f : Float → Float) (x : FloatArray) : FloatArray := ⟨x.data.map f⟩

def zipArr (f : Float → Float → Float) (x y : FloatArray) : FloatArray :=
  ⟨(Array.range x.size).map fun i => f x[i]! y[i]!⟩

/-- RMSNorm with weight `1 + w`, on rows of width `d`. -/
def norm1 (eps : Float) (rows d : Nat) (x w : FloatArray) : FloatArray :=
  (rmsnormRows eps rows d x (mapArr (1 + ·) w)).1

/-- Each row of width `d` times `1 / √(Σ x² + eps)`. -/
def l2normRows (rows d : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    let mut ss := 0.0
    for c in [0:d] do ss := ss + x[r * d + c]! * x[r * d + c]!
    let k := 1 / Float.sqrt (ss + 1e-6)
    for c in [0:d] do out := out.push (x[r * d + c]! * k)
  return out

/-- RoPE's tables for `n` positions from `pos0`, each row repeated for
`heads` heads: `cos` and `sin` of `pos / θ^(2i/rot)` at row `t · heads + h`,
entry `i < rot/2` (row-major, `(n · heads) × rot/2`). -/
def ropeTables (c : Config) (n heads : Nat) (pos0 : Nat := 0) : FloatArray × FloatArray := Id.run do
  let half := c.rotary / 2
  let mut cs := FloatArray.emptyWithCapacity (n * heads * half)
  let mut sn := FloatArray.emptyWithCapacity (n * heads * half)
  for t in [0:n] do
    for _ in [0:heads] do
      for i in [0:half] do
        let ang := (pos0 + t).toFloat / Float.pow c.theta ((2 * i).toFloat / c.rotary.toFloat)
        cs := cs.push (Float.cos ang)
        sn := sn.push (Float.sin ang)
  return (cs, sn)

/-- RoPE on the first `rot` entries of each `hd`-wide head (`rotate_half`
pairs `(x_i, x_{i + rot/2})`), position = `pos0` + row. -/
def partialRope (c : Config) (n heads : Nat) (x : FloatArray) (pos0 : Nat := 0) : FloatArray := Id.run do
  let hd := c.headDim
  let half := c.rotary / 2
  let (cs, sn) := ropeTables c n heads pos0
  let mut y := x
  for r in [0:n * heads] do
    for i in [0:half] do
      let co := cs[r * half + i]!
      let si := sn[r * half + i]!
      let x1 := x[r * hd + i]!
      let x2 := x[r * hd + i + half]!
      y := y.set! (r * hd + i) (x1 * co - x2 * si)
      y := y.set! (r * hd + i + half) (x2 * co + x1 * si)
  return y

/-- The gated delta rule on every value head (a key head serves
`vHeads / kHeads` of them): queries and keys `n × (kHeads · dk)`, values
`n × (vHeads · dv)`; per head the rate `β = σ(b)` and the gate
`g = −exp(A_log) · softplus(a + dt_bias)` from `a`, `b` (`n × vHeads`).
Returns `n × (vHeads · dv)`. -/
def deltaHeads (rule : Rule) (n kHeads vHeads dk dv : Nat) (q k v a b aLog dtB : FloatArray) :
    FloatArray := Id.run do
  let kd := kHeads * dk
  let vd := vHeads * dv
  let rep := vHeads / kHeads
  let mut o : FloatArray := ⟨Array.replicate (n * vd) 0⟩
  for h in [0:vHeads] do
    let kh := h / rep
    let qh := cols n kd (kh * dk) dk q
    let khd := cols n kd (kh * dk) dk k
    let vh := cols n vd (h * dv) dv v
    let g : FloatArray := ⟨(Array.range n).map fun t =>
      -Float.exp aLog[h]! * Mamba.softplus (a[t * vHeads + h]! + dtB[h]!)⟩
    let beta : FloatArray := ⟨(Array.range n).map fun t => sigmoid b[t * vHeads + h]!⟩
    let oh := headOut rule n dk dv qh khd vh g beta
    for t in [0:n] do
      for j in [0:dv] do o := o.set! (t * vd + h * dv + j) oh[t * dv + j]!
  return o

/-- A Gated DeltaNet layer's mixer on `n` normalised tokens. -/
def deltaMixer (c : Config) (w : String → FloatArray) (p : String) (n : Nat) (x : FloatArray) (rule : Rule) :
    FloatArray := Id.run do
  let d := c.dModel
  let kd := c.keyDim
  let vd := c.valueDim
  let cd := c.convDim
  let qkv := matNT n cd d x (w (p ++ "in_proj_qkv.weight"))
  let u := mapArr Mamba.silu (Mamba.causalConv n cd c.convK qkv (w (p ++ "conv1d.weight")) ⟨Array.replicate cd 0⟩)
  let q := mapArr (· * (1 / Float.sqrt c.dk.toFloat)) (l2normRows (n * c.kHeads) c.dk (cols n cd 0 kd u))
  let k := l2normRows (n * c.kHeads) c.dk (cols n cd kd kd u)
  let v := cols n cd (2 * kd) vd u
  let z := matNT n vd d x (w (p ++ "in_proj_z.weight"))
  let b := matNT n c.vHeads d x (w (p ++ "in_proj_b.weight"))
  let a := matNT n c.vHeads d x (w (p ++ "in_proj_a.weight"))
  let o := deltaHeads rule n c.kHeads c.vHeads c.dk c.dv q k v a b (w (p ++ "A_log")) (w (p ++ "dt_bias"))
  -- RMSNorm of each head (weight `w`, not `1 + w`), gated by SiLU(z).
  let normed := (rmsnormRows c.eps (n * c.vHeads) c.dv o (w (p ++ "norm.weight"))).1
  let gated := zipArr (fun y zz => y * Mamba.silu zz) normed z
  return matNT n d vd gated (w (p ++ "out_proj.weight"))

/-- A gated attention layer's mixer on `n` normalised tokens. -/
def attnMixer (c : Config) (w : String → FloatArray) (p : String) (n : Nat) (x : FloatArray) : FloatArray :=
  let d := c.dModel
  let hd := c.headDim
  let qg := matNT n (c.nHeads * 2 * hd) d x (w (p ++ "q_proj.weight"))
  -- Per head: `hd` query entries, then `hd` gate entries.
  let q : FloatArray := ⟨(Array.range (n * c.nHeads * hd)).map fun i =>
    qg[(i / hd) * (2 * hd) + i % hd]!⟩
  let gate : FloatArray := ⟨(Array.range (n * c.nHeads * hd)).map fun i =>
    qg[(i / hd) * (2 * hd) + hd + i % hd]!⟩
  let q := partialRope c n c.nHeads (norm1 c.eps (n * c.nHeads) hd q (w (p ++ "q_norm.weight")))
  let k := partialRope c n c.nKv (norm1 c.eps (n * c.nKv) hd (matNT n (c.nKv * hd) d x (w (p ++ "k_proj.weight")))
    (w (p ++ "k_norm.weight")))
  let v := matNT n (c.nKv * hd) d x (w (p ++ "v_proj.weight"))
  let att := (attentionRows 1 n c.nHeads c.nKv hd q k v).1
  matNT n d (c.nHeads * hd) (zipArr (fun y gg => y * sigmoid gg) att gate) (w (p ++ "o_proj.weight"))

/-- The last hidden states (after the final norm), `n × d`. -/
def hidden (c : Config) (w : String → FloatArray) (ids : Array Nat) (rule : Rule := .seq) : FloatArray := Id.run do
  let n := ids.size
  let d := c.dModel
  let mut x := embedRows d ids (w "model.language_model.embed_tokens.weight")
  for i in [0:c.nLayers] do
    let p := pre i
    let h := norm1 c.eps n d x (w (p ++ "input_layernorm.weight"))
    let m := if c.full[i]! then attnMixer c w (p ++ "self_attn.") n h
      else deltaMixer c w (p ++ "linear_attn.") n h rule
    x := ProofFormer.AD.addArr x m
    let h := norm1 c.eps n d x (w (p ++ "post_attention_layernorm.weight"))
    let mlp := matNT n d c.ffn
      (swigluArr (matNT n c.ffn d h (w (p ++ "mlp.gate_proj.weight"))) (matNT n c.ffn d h (w (p ++ "mlp.up_proj.weight"))))
      (w (p ++ "mlp.down_proj.weight"))
    x := ProofFormer.AD.addArr x mlp
  return norm1 c.eps n d x (w "model.language_model.norm.weight")

/-- Logits, `n × vocab` (the head is the embedding). -/
def logits (c : Config) (w : String → FloatArray) (ids : Array Nat) (rule : Rule := .seq) : FloatArray :=
  matNT ids.size c.vocab c.dModel (hidden c w ids rule) (w "model.language_model.embed_tokens.weight")

/-! ## Decoding token by token

A Gated DeltaNet layer keeps a constant-size state: the last `K − 1`
inputs of its convolution and one `dk × dv` matrix per value head. An
attention layer keeps its keys and values (a KV cache, which grows). -/

structure State where
  conv : Array FloatArray
  S : Array (Array FloatArray)
  keys : Array FloatArray
  vals : Array FloatArray
  pos : Nat

def State.init (c : Config) : State :=
  { conv := Array.replicate c.nLayers ⟨Array.replicate ((c.convK - 1) * c.convDim) 0⟩,
    S := Array.replicate c.nLayers (Array.replicate c.vHeads ⟨Array.replicate (c.dk * c.dv) 0⟩),
    keys := Array.replicate c.nLayers .empty, vals := Array.replicate c.nLayers .empty, pos := 0 }

/-- One token through a Gated DeltaNet mixer, updating its convolution window
and states. -/
def deltaMixerStep (c : Config) (w : String → FloatArray) (p : String) (x conv : FloatArray)
    (S : Array FloatArray) : FloatArray × FloatArray × Array FloatArray := Id.run do
  let d := c.dModel
  let kd := c.keyDim
  let vd := c.valueDim
  let cd := c.convDim
  let K := c.convK
  let qkv := matNT 1 cd d x (w (p ++ "in_proj_qkv.weight"))
  let cw := w (p ++ "conv1d.weight")
  let win := fun (k ch : Nat) => if k + 1 == K then qkv[ch]! else conv[k * cd + ch]!
  let mut u := FloatArray.emptyWithCapacity cd
  for ch in [0:cd] do
    let mut acc := 0.0
    for k in [0:K] do acc := acc + cw[ch * K + k]! * win k ch
    u := u.push (Mamba.silu acc)
  let mut conv' := FloatArray.emptyWithCapacity ((K - 1) * cd)
  for k in [1:K] do
    for ch in [0:cd] do conv' := conv'.push (win k ch)
  let q := mapArr (· * (1 / Float.sqrt c.dk.toFloat)) (l2normRows c.kHeads c.dk (cols 1 cd 0 kd u))
  let k := l2normRows c.kHeads c.dk (cols 1 cd kd kd u)
  let v := cols 1 cd (2 * kd) vd u
  let z := matNT 1 vd d x (w (p ++ "in_proj_z.weight"))
  let b := matNT 1 c.vHeads d x (w (p ++ "in_proj_b.weight"))
  let a := matNT 1 c.vHeads d x (w (p ++ "in_proj_a.weight"))
  let aLog := w (p ++ "A_log")
  let dtB := w (p ++ "dt_bias")
  let rep := c.vHeads / c.kHeads
  let mut S := S
  let mut o := FloatArray.emptyWithCapacity vd
  for h in [0:c.vHeads] do
    let kh := h / rep
    let g := -Float.exp aLog[h]! * Mamba.softplus (a[h]! + dtB[h]!)
    let (S', oh) := deltaStep c.dk c.dv S[h]! (seg q (kh * c.dk) ((kh + 1) * c.dk))
      (seg k (kh * c.dk) ((kh + 1) * c.dk)) (seg v (h * c.dv) ((h + 1) * c.dv)) g (sigmoid b[h]!)
    S := S.set! h S'
    o := ⟨o.data ++ oh.data⟩
  let normed := (rmsnormRows c.eps c.vHeads c.dv o (w (p ++ "norm.weight"))).1
  let gated := zipArr (fun y zz => y * Mamba.silu zz) normed z
  return (matNT 1 d vd gated (w (p ++ "out_proj.weight")), conv', S)

/-- One token through a gated attention mixer at position `pos`, appending to
its keys and values (`pos × nKv·hd`). -/
def attnMixerStep (c : Config) (w : String → FloatArray) (p : String) (pos : Nat) (x keys vals : FloatArray) :
    FloatArray × FloatArray × FloatArray := Id.run do
  let d := c.dModel
  let hd := c.headDim
  let kvw := c.nKv * hd
  let qg := matNT 1 (c.nHeads * 2 * hd) d x (w (p ++ "q_proj.weight"))
  let q : FloatArray := ⟨(Array.range (c.nHeads * hd)).map fun i => qg[(i / hd) * (2 * hd) + i % hd]!⟩
  let gate : FloatArray := ⟨(Array.range (c.nHeads * hd)).map fun i => qg[(i / hd) * (2 * hd) + hd + i % hd]!⟩
  let q := partialRope c 1 c.nHeads (norm1 c.eps c.nHeads hd q (w (p ++ "q_norm.weight"))) pos
  let k := partialRope c 1 c.nKv (norm1 c.eps c.nKv hd (matNT 1 kvw d x (w (p ++ "k_proj.weight")))
    (w (p ++ "k_norm.weight"))) pos
  let v := matNT 1 kvw d x (w (p ++ "v_proj.weight"))
  let keys : FloatArray := ⟨keys.data ++ k.data⟩
  let vals : FloatArray := ⟨vals.data ++ v.data⟩
  let n := pos + 1
  let scale := 1 / Float.sqrt hd.toFloat
  let mut att := FloatArray.emptyWithCapacity (c.nHeads * hd)
  for h in [0:c.nHeads] do
    let kv := h / (c.nHeads / c.nKv)
    let mut sc := FloatArray.emptyWithCapacity n
    for j in [0:n] do
      let mut s := 0.0
      for i in [0:hd] do s := s + q[h * hd + i]! * keys[j * kvw + kv * hd + i]!
      sc := sc.push (s * scale)
    let mut mx := -1e300
    for s in sc do mx := max mx s
    let mut z := 0.0
    for s in sc do z := z + Float.exp (s - mx)
    for i in [0:hd] do
      let mut o := 0.0
      for j in [0:n] do o := o + Float.exp (sc[j]! - mx) / z * vals[j * kvw + kv * hd + i]!
      att := att.push o
  return (matNT 1 d (c.nHeads * hd) (zipArr (fun y gg => y * sigmoid gg) att gate) (w (p ++ "o_proj.weight")),
    keys, vals)

/-- One token's logits, and the state after it. -/
def step (c : Config) (w : String → FloatArray) (st : State) (id : Nat) : FloatArray × State := Id.run do
  let d := c.dModel
  let mut x := embedRows d #[id] (w "model.language_model.embed_tokens.weight")
  let mut st := st
  for i in [0:c.nLayers] do
    let p := pre i
    let h := norm1 c.eps 1 d x (w (p ++ "input_layernorm.weight"))
    if c.full[i]! then
      let (m, ks, vs) := attnMixerStep c w (p ++ "self_attn.") st.pos h st.keys[i]! st.vals[i]!
      x := ProofFormer.AD.addArr x m
      st := { st with keys := st.keys.set! i ks, vals := st.vals.set! i vs }
    else
      let (m, cv, S) := deltaMixerStep c w (p ++ "linear_attn.") h st.conv[i]! st.S[i]!
      x := ProofFormer.AD.addArr x m
      st := { st with conv := st.conv.set! i cv, S := st.S.set! i S }
    let h := norm1 c.eps 1 d x (w (p ++ "post_attention_layernorm.weight"))
    let mlp := matNT 1 d c.ffn
      (swigluArr (matNT 1 c.ffn d h (w (p ++ "mlp.gate_proj.weight"))) (matNT 1 c.ffn d h (w (p ++ "mlp.up_proj.weight"))))
      (w (p ++ "mlp.down_proj.weight"))
    x := ProofFormer.AD.addArr x mlp
  let y := norm1 c.eps 1 d x (w "model.language_model.norm.weight")
  return (matNT 1 c.vocab d y (w "model.language_model.embed_tokens.weight"), { st with pos := st.pos + 1 })

/-- The prompt's logits token by token (`n × vocab`), then `k` greedy tokens. -/
def stepDecode (c : Config) (w : String → FloatArray) (ids : Array Nat) (k : Nat) : FloatArray × Array Nat := Id.run do
  let mut st := State.init c
  let mut out := FloatArray.emptyWithCapacity (ids.size * c.vocab)
  let mut last := FloatArray.empty
  for t in ids do
    let (l, st') := step c w st t
    st := st'
    out := ⟨out.data ++ l.data⟩
    last := l
  let mut gen := #[]
  for _ in [0:k] do
    let mut best := 0
    for v in [0:c.vocab] do
      if last[v]! > last[best]! then best := v
    gen := gen.push best
    let (l, st') := step c w st best
    st := st'
    last := l
  return (out, gen)

/-- Every weight the text model reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let d := c.dModel
  let hd := c.headDim
  let mut out := #[("model.language_model.embed_tokens.weight", [c.vocab, d]),
    ("model.language_model.norm.weight", [d])]
  for i in [0:c.nLayers] do
    let p := pre i
    out := out ++ #[(p ++ "input_layernorm.weight", [d]), (p ++ "post_attention_layernorm.weight", [d]),
      (p ++ "mlp.gate_proj.weight", [c.ffn, d]), (p ++ "mlp.up_proj.weight", [c.ffn, d]),
      (p ++ "mlp.down_proj.weight", [d, c.ffn])]
    if c.full[i]! then
      let q := p ++ "self_attn."
      out := out ++ #[(q ++ "q_proj.weight", [c.nHeads * 2 * hd, d]), (q ++ "k_proj.weight", [c.nKv * hd, d]),
        (q ++ "v_proj.weight", [c.nKv * hd, d]), (q ++ "o_proj.weight", [d, c.nHeads * hd]),
        (q ++ "q_norm.weight", [hd]), (q ++ "k_norm.weight", [hd])]
    else
      let q := p ++ "linear_attn."
      out := out ++ #[(q ++ "in_proj_qkv.weight", [c.convDim, d]), (q ++ "in_proj_z.weight", [c.valueDim, d]),
        (q ++ "in_proj_b.weight", [c.vHeads, d]), (q ++ "in_proj_a.weight", [c.vHeads, d]),
        (q ++ "conv1d.weight", [c.convDim, 1, c.convK]), (q ++ "A_log", [c.vHeads]), (q ++ "dt_bias", [c.vHeads]),
        (q ++ "norm.weight", [c.dv]), (q ++ "out_proj.weight", [d, c.valueDim])]
  return out

open Lean (Json)

/-- The `text_config` of a Qwen3.5 `config.json` (or the file itself if it is
a text config). -/
def config (j : Json) : Except String Config := do
  let t := (j.getObjVal? "text_config").toOption.getD j
  let nat (k : String) : Except String Nat := (t.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let num (o : Json) (k : String) : Except String Float :=
    (o.getObjVal? k >>= Json.getNum?).map (·.toFloat) |>.mapError (s!"{k}: " ++ ·)
  if (t.getObjVal? "attn_output_gate" >>= Json.getBool?).toOption == some false then
    throw "only the gated attention is supported"
  let types ← (t.getObjVal? "layer_types" >>= Json.getArr?)
  let full ← types.mapM fun ty => do
    match ← ty.getStr? with
    | "full_attention" => pure true
    | "linear_attention" => pure false
    | s => throw s!"layer type {s}"
  let rp ← t.getObjVal? "rope_parameters"
  let hd ← nat "head_dim"
  let prf := (num rp "partial_rotary_factor").toOption.getD 1
  return { vocab := ← nat "vocab_size", dModel := ← nat "hidden_size", nLayers := ← nat "num_hidden_layers",
           ffn := ← nat "intermediate_size", full, nHeads := ← nat "num_attention_heads",
           nKv := ← nat "num_key_value_heads", headDim := hd, rotary := (hd.toFloat * prf).toUInt64.toNat,
           theta := ← num rp "rope_theta", kHeads := ← nat "linear_num_key_heads",
           vHeads := ← nat "linear_num_value_heads", dk := ← nat "linear_key_head_dim",
           dv := ← nat "linear_value_head_dim", convK := ← nat "linear_conv_kernel_dim",
           eps := (num t "rms_norm_eps").toOption.getD 1e-6 }

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.Qwen35
