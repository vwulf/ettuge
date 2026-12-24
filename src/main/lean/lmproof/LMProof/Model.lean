import ProofFormer.Autodiff
import LMProof.Kernels

/-!
# A1: a Llama-style decoder (Roadmap 6, architecture A1)

The decoder block of Llama, Mistral, Qwen and SmolLM, small enough to train on a
CPU:

```
x = embed(tokens)
repeat nLayers:
  x = x + o_proj(attention(rope(q_proj(n)), rope(k_proj(n)), v_proj(n)))   n = rmsnorm(x)
  x = x + down_proj(silu(gate_proj(n)) ⊙ up_proj(n))                         n = rmsnorm(x)
logits = lm_head(rmsnorm(x))
```

* **RMSNorm**: `x / √(mean x² + ε) ⊙ w`, no mean subtraction, no bias.
* **RoPE**: each head's dimensions `i` and `i + headDim/2` are rotated by
  `pos · θ^(-2i/headDim)`, the "rotate half" layout Hugging Face's Llama uses.
* **GQA**: `nHeads` query heads share `nKv` key/value heads, `nHeads / nKv` each.
* **SwiGLU**: `silu(gate) ⊙ up`, then `down`.
* Causal attention, no biases anywhere, and an untied `lm_head` unless
  `tied` (the embedding table doubles as the head, as in SmolLM2).

Parameters are named and shaped as in Hugging Face's `LlamaForCausalLM`
(`model.layers.0.self_attn.q_proj.weight`, …), so a checkpoint saved here has the
layout a public one has (pipeline step 2 loads one).

The arithmetic of each operation is in `LMProof.Kernels`, shared with the KV
cache (`LMProof.Decode`). Training runs on ProofFormer's tape (`ProofFormer.AD`):
each operation below records its value from a kernel and its vector–Jacobian
product, and `AD.backward` walks the tape. That this walk does the chain rule on
any graph is proved (`ProofFormer.Tape`), given that each VJP is the transpose of
its operation's derivative. The VJPs here are written by hand and checked against
central finite differences (`lmproof-model`), not proved:
floats are opaque to core Lean.

Parameters are one flat array each, in `Config.params` order; code reaches them
by name, `ps[c.index (.proj i .q)]!`, rather than by position arithmetic.

Core Lean only.
-/

namespace LMProof.Model

open ProofFormer.AD

/-- A model's sizes. `nHeads` must be a multiple of `nKv`, `headDim` even. -/
structure Config where
  vocab : Nat
  dModel : Nat
  nLayers : Nat
  nHeads : Nat
  nKv : Nat
  headDim : Nat
  ffn : Nat
  ropeTheta : Float := 10000
  eps : Float := 1e-5
  /-- The output head reuses the embedding table (`tie_word_embeddings`, as
  SmolLM2 does); there is then no `lm_head.weight`. -/
  tied : Bool := false
  deriving Repr

def Config.qDim (c : Config) : Nat := c.nHeads * c.headDim
def Config.kvDim (c : Config) : Nat := c.nKv * c.headDim

def Config.ok (c : Config) : Bool :=
  c.nKv > 0 && c.nHeads % c.nKv == 0 && c.headDim % 2 == 0 && c.vocab > 0 && c.dModel > 0

/-- The seven projections of a decoder layer. -/
inductive Proj where
  | q | k | v | o | gate | up | down
  deriving BEq, Repr, Inhabited, DecidableEq

def Proj.all : List Proj := [.q, .k, .v, .o, .gate, .up, .down]

/-- Its Hugging Face (and PEFT `target_modules`) name. -/
def Proj.name : Proj → String
  | .q => "q_proj" | .k => "k_proj" | .v => "v_proj" | .o => "o_proj"
  | .gate => "gate_proj" | .up => "up_proj" | .down => "down_proj"

/-- The submodule it sits in. -/
def Proj.block : Proj → String
  | .q | .k | .v | .o => "self_attn"
  | .gate | .up | .down => "mlp"

/-- Projections back into the residual stream (scaled down at initialisation). -/
def Proj.residual : Proj → Bool
  | .o | .down => true
  | _ => false

/-- One parameter tensor of the model. -/
inductive Param where
  | embed
  | attnNorm (layer : Nat)
  | proj (layer : Nat) (p : Proj)
  | mlpNorm (layer : Nat)
  | finalNorm
  /-- Only when not tied: a tied model's head is `embed`. -/
  | head
  deriving BEq, Repr, Inhabited

/-- Its Hugging Face name. -/
def Param.name : Param → String
  | .embed => "model.embed_tokens.weight"
  | .attnNorm i => s!"model.layers.{i}.input_layernorm.weight"
  | .proj i p => s!"model.layers.{i}.{p.block}.{p.name}.weight"
  | .mlpNorm i => s!"model.layers.{i}.post_attention_layernorm.weight"
  | .finalNorm => "model.norm.weight"
  | .head => "lm_head.weight"

def Param.isNorm : Param → Bool
  | .attnNorm _ | .mlpNorm _ | .finalNorm => true
  | _ => false

def Config.shape (c : Config) : Param → List Nat
  | .embed | .head => [c.vocab, c.dModel]
  | .attnNorm _ | .mlpNorm _ | .finalNorm => [c.dModel]
  | .proj _ .q => [c.qDim, c.dModel]
  | .proj _ .k | .proj _ .v => [c.kvDim, c.dModel]
  | .proj _ .o => [c.dModel, c.qDim]
  | .proj _ .gate | .proj _ .up => [c.ffn, c.dModel]
  | .proj _ .down => [c.dModel, c.ffn]

/-- The parameters in the order they are stored: the embedding table, each
layer's input norm, `q k v o`, post-attention norm and `gate up down`, the final
norm, and the head unless tied. -/
def Config.params (c : Config) : Array Param := Id.run do
  let mut out := #[Param.embed]
  for i in [0:c.nLayers] do
    out := out ++ #[.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o, .mlpNorm i,
      .proj i .gate, .proj i .up, .proj i .down]
  out := out.push .finalNorm
  if !c.tied then out := out.push .head
  return out

/-- Where a parameter is in `Config.params` (and so in `Params`). -/
def Config.index (c : Config) : Param → Nat
  | .embed => 0
  | .attnNorm i => 1 + 9 * i
  | .proj i p => 1 + 9 * i + match p with
    | .q => 1 | .k => 2 | .v => 3 | .o => 4 | .gate => 6 | .up => 7 | .down => 8
  | .mlpNorm i => 1 + 9 * i + 5
  | .finalNorm => 1 + 9 * c.nLayers
  | .head => if c.tied then 0 else 2 + 9 * c.nLayers

/-- The output head's weight: the embedding table when tied. -/
def Config.headIndex (c : Config) : Nat := c.index .head

/-- Every parameter's Hugging Face name and shape, in the order they are stored. -/
def Config.specs (c : Config) : Array (String × List Nat) :=
  c.params.map fun p => (p.name, c.shape p)

/-- `index` agrees with `params` (checked here on small configurations). -/
def Config.indexOk (c : Config) : Bool :=
  (List.range c.params.size).all fun j =>
    let p := c.params[j]!
    c.index p == j || (p == .head && c.tied)

#guard ({ vocab := 5, dModel := 4, nLayers := 3, nHeads := 2, nKv := 1, headDim := 2, ffn := 6 } : Config).indexOk
#guard ({ vocab := 5, dModel := 4, nLayers := 2, nHeads := 2, nKv := 1, headDim := 2, ffn := 6, tied := true } : Config).indexOk

def numel (s : List Nat) : Nat := s.foldr (· * ·) 1

def Config.numParams (c : Config) : Nat := c.specs.foldl (fun n (_, s) => n + numel s) 0

/-- Parameters, one flat row-major array per entry of `Config.specs`. -/
abbrev Params := Array FloatArray

/-! ## Seeded initialisation -/

structure Rng where
  state : UInt64
  deriving Repr, Inhabited

def Rng.next (g : Rng) : UInt64 × Rng :=
  let s := g.state * 6364136223846793005 + 1442695040888963407
  (s ^^^ (s >>> 29), ⟨s⟩)

/-- Uniform on `(0, 1)`. -/
def Rng.uniform (g : Rng) : Float × Rng :=
  let (x, g) := g.next
  (((x >>> 11).toFloat + 0.5) / 9007199254740992.0, g)

/-- Standard normal, by Box–Muller. -/
def Rng.normal (g : Rng) : Float × Rng :=
  let (u, g) := g.uniform
  let (v, g) := g.uniform
  (Float.sqrt (-2 * Float.log u) * Float.cos (6.283185307179586 * v), g)

/-- Norm weights start at 1; other weights are normal with standard deviation
`0.02`, and the two projections back into the residual stream (`o_proj`,
`down_proj`) are scaled down by `√(2 · nLayers)`, as GPT-2 does. -/
def Config.init (c : Config) (seed : Nat) : Params := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 0x9E3779B97F4A7C15 + 1⟩
  let mut out := #[]
  for p in c.params do
    let n := numel (c.shape p)
    if p.isNorm then
      out := out.push ⟨Array.replicate n 1⟩
    else
      let residual := match p with | .proj _ x => x.residual | _ => false
      let std := if residual then 0.02 / Float.sqrt (2 * c.nLayers.toFloat) else 0.02
      let mut a := FloatArray.emptyWithCapacity n
      for _ in [0:n] do
        let (x, g') := g.normal
        a := a.push (std * x)
        g := g'
      out := out.push a
  return out

/-! ## Gradients

The vector–Jacobian product of each operation in `LMProof.Kernels`: given the
gradient `dy` of the output, the gradients of the inputs. Written by hand and
checked against finite differences (`lmproof-model`), not proved. -/

/-- `dx = dy · w`: `dy` is `n × o`, `w` is `o × i`. -/
def matNN (n o i : Nat) (dy w : FloatArray) : FloatArray := Id.run do
  let mut out := zeros (n * i)
  for r in [0:n] do
    for c in [0:o] do
      let a := dy[r * o + c]!
      for l in [0:i] do
        out := out.set! (r * i + l) (out[r * i + l]! + a * w[c * i + l]!)
  return out

/-- `dw = dyᵀ · x`: `dy` is `n × o`, `x` is `n × i`. -/
def matTN (n o i : Nat) (dy x : FloatArray) : FloatArray := Id.run do
  let mut out := zeros (o * i)
  for r in [0:n] do
    for c in [0:o] do
      let a := dy[r * o + c]!
      for l in [0:i] do
        out := out.set! (c * i + l) (out[c * i + l]! + a * x[r * i + l]!)
  return out

/-- Embedding: each row's gradient is added into its token's row of the table. -/
def embedVjp (d size : Nat) (ids : Array Nat) (dy : FloatArray) : FloatArray := Id.run do
  let mut g := zeros size
  for r in [0:ids.size] do
    for c in [0:d] do
      let j := ids[r]! * d + c
      g := g.set! j (g[j]! + dy[r * d + c]!)
  return g

/-- RMSNorm, given the forward pass's `inv`: `(dx, dw)`. -/
def rmsnormVjp (rows d : Nat) (X W inv dy : FloatArray) : FloatArray × FloatArray := Id.run do
  let mut dx := FloatArray.emptyWithCapacity (rows * d)
  let mut dw := zeros d
  for r in [0:rows] do
    let k := inv[r]!
    let mut s := 0.0
    for c in [0:d] do
      s := s + dy[r * d + c]! * W[c]! * X[r * d + c]!
    for c in [0:d] do
      let i := r * d + c
      dx := dx.push (k * dy[i]! * W[c]! - k * k * k * X[i]! * s / d.toFloat)
      dw := dw.set! c (dw[c]! + dy[i]! * X[i]! * k)
  return (dx, dw)

/-- Attention, given the forward pass's probabilities `P`: `(dq, dk, dv)`.
With `p` the probabilities of one query, `dp_j = dout · v_j` and
`ds_j = p_j (dp_j - Σ p dp)`. -/
def attentionVjp (batch n nh nkv hd : Nat) (Q K V P dout : FloatArray) :
    FloatArray × FloatArray × FloatArray := Id.run do
  let group := nh / nkv
  let qw := nh * hd
  let kw := nkv * hd
  let scale := 1 / Float.sqrt hd.toFloat
  let mut dq := zeros Q.size
  let mut dk := zeros K.size
  let mut dv := zeros V.size
  for b in [0:batch] do
    for h in [0:nh] do
      let kh := h / group
      for i in [0:n] do
        let qi := (b * n + i) * qw + h * hd
        let base := ((b * nh + h) * n + i) * n
        let mut dot := 0.0
        for j in [0:i + 1] do
          let vj := (b * n + j) * kw + kh * hd
          let mut dp := 0.0
          for l in [0:hd] do
            dp := dp + dout[qi + l]! * V[vj + l]!
          dot := dot + P[base + j]! * dp
        for j in [0:i + 1] do
          let p := P[base + j]!
          let kj := (b * n + j) * kw + kh * hd
          let mut dp := 0.0
          for l in [0:hd] do
            dp := dp + dout[qi + l]! * V[kj + l]!
          let ds := p * (dp - dot) * scale
          for l in [0:hd] do
            dv := dv.set! (kj + l) (dv[kj + l]! + p * dout[qi + l]!)
            dq := dq.set! (qi + l) (dq[qi + l]! + ds * K[kj + l]!)
            dk := dk.set! (kj + l) (dk[kj + l]! + ds * Q[qi + l]!)
  return (dq, dk, dv)

/-- SwiGLU: `(dg, du)`. -/
def swigluVjp (G U dy : FloatArray) : FloatArray × FloatArray := Id.run do
  let mut dg := FloatArray.emptyWithCapacity G.size
  let mut du := FloatArray.emptyWithCapacity G.size
  for i in [0:G.size] do
    let x := G[i]!
    let s := sigmoid x
    dg := dg.push (dy[i]! * U[i]! * s * (1 + x * (1 - s)))
    du := du.push (dy[i]! * x * s)
  return (dg, du)

/-- Mean cross-entropy, given the softmax probabilities: `g/rows · (p − onehot)`. -/
def crossEntropyVjp (rows vocab : Nat) (targets : Array Nat) (probs : FloatArray) (g : Float) :
    FloatArray := Id.run do
  let k := g / rows.toFloat
  let mut d := FloatArray.emptyWithCapacity probs.size
  for r in [0:rows] do
    for c in [0:vocab] do
      let p := probs[r * vocab + c]!
      d := d.push (k * (if c == targets[r]! then p - 1 else p))
  return d

/-! ## The operations on the tape: each one's arithmetic and its gradient -/

/-- `y = x Wᵀ`. `x` is `rows × i`, `w` is `o × i`. -/
def linear (rows o i : Nat) (w x : Var []) : Tape (Var []) := do
  let W ← val w
  let X ← val x
  record (matNT rows o i X W) #[w.id, x.id] fun dy => #[matTN rows o i dy X, matNN rows o i dy W]

def embed (d : Nat) (ids : Array Nat) (e : Var []) : Tape (Var []) := do
  let E ← val e
  record (embedRows d ids E) #[e.id] fun dy => #[embedVjp d E.size ids dy]

def rmsnorm (eps : Float) (rows d : Nat) (x w : Var []) : Tape (Var []) := do
  let X ← val x
  let W ← val w
  let (y, inv) := rmsnormRows eps rows d X W
  record y #[x.id, w.id] fun dy => let (dx, dw) := rmsnormVjp rows d X W inv dy; #[dx, dw]

/-- RoPE on `rows = batch · n` rows of `heads` heads; row `r` is position `r % n`. -/
def rope (tbl : FloatArray × FloatArray) (rows n heads hd : Nat) (x : Var []) : Tape (Var []) := do
  let X ← val x
  record (rotate tbl 1 rows n heads hd X) #[x.id] fun dy => #[rotate tbl (-1) rows n heads hd dy]

def attention (batch n nh nkv hd : Nat) (q k v : Var []) : Tape (Var []) := do
  let Q ← val q
  let K ← val k
  let V ← val v
  let (out, P) := attentionRows batch n nh nkv hd Q K V
  record out #[q.id, k.id, v.id] fun dout =>
    let (dq, dk, dv) := attentionVjp batch n nh nkv hd Q K V P dout; #[dq, dk, dv]

def swiglu (g u : Var []) : Tape (Var []) := do
  let G ← val g
  let U ← val u
  record (swigluArr G U) #[g.id, u.id] fun dy => let (dg, du) := swigluVjp G U dy; #[dg, du]

def crossEntropy (rows vocab : Nat) (targets : Array Nat) (logits : Var []) : Tape (Var []) := do
  let (l, probs) := crossEntropyRows rows vocab targets (← val logits)
  record (FloatArray.mk #[l]) #[logits.id] fun g => #[crossEntropyVjp rows vocab targets probs g[0]!]

/-! ## The model -/

instance : Inhabited (Var s) := ⟨⟨0⟩⟩

/-- How the decoder reaches its parameters, by their index in `Config.specs`.
`forward` uses tape variables throughout; LoRA (`LMProof.Lora`) keeps the base
weights as constants and adds adapters to some projections. -/
structure Weights where
  /-- The embedding rows for `ids`. -/
  embed : Array Nat → Tape (Var [])
  /-- Parameter `j` as a norm weight. -/
  norm : Nat → Tape (Var [])
  /-- `x` through parameter `j` as a `rows × i → rows × o` projection. -/
  linear : Nat → (rows o i : Nat) → Var [] → Tape (Var [])

/-- Every parameter a tape variable (training from scratch). -/
def Weights.ofVars (d : Nat) (ps : Array (Var [])) : Weights where
  embed ids := LMProof.Model.embed d ids ps[0]!
  norm j := pure ps[j]!
  linear j rows o i x := LMProof.Model.linear rows o i ps[j]! x

/-- The decoder on `batch` sequences of `n` tokens (`ids` row-major), returning
the `(batch · n) × vocab` logits. -/
def forwardWith (c : Config) (w : Weights) (batch n : Nat) (ids : Array Nat) :
    Tape (Var []) := do
  let rows := batch * n
  let d := c.dModel
  let tbl := ropeTables c.ropeTheta n c.headDim
  let mut x ← w.embed ids
  for i in [0:c.nLayers] do
    let proj := fun p o inp x => w.linear (c.index (.proj i p)) rows o inp x
    let h ← rmsnorm c.eps rows d x (← w.norm (c.index (.attnNorm i)))
    let q ← rope tbl rows n c.nHeads c.headDim (← proj .q c.qDim d h)
    let k ← rope tbl rows n c.nKv c.headDim (← proj .k c.kvDim d h)
    let v ← proj .v c.kvDim d h
    let a ← attention batch n c.nHeads c.nKv c.headDim q k v
    x ← add x (← proj .o d c.qDim a)
    let h ← rmsnorm c.eps rows d x (← w.norm (c.index (.mlpNorm i)))
    let m ← swiglu (← proj .gate c.ffn d h) (← proj .up c.ffn d h)
    x ← add x (← proj .down d c.ffn m)
  let y ← rmsnorm c.eps rows d x (← w.norm (c.index .finalNorm))
  w.linear c.headIndex rows c.vocab d y

/-- `forwardWith` with every parameter a tape variable; `ps` in `Config.specs`
order. -/
def forward (c : Config) (ps : Array (Var [])) (batch n : Nat) (ids : Array Nat) :
    Tape (Var []) :=
  forwardWith c (.ofVars c.dModel ps) batch n ids

def leaves (params : Params) : Tape (Array (Var [])) :=
  params.mapM fun a => record a #[] fun _ => #[]

/-- Logits for `batch` sequences of `n` tokens. -/
def logits (c : Config) (params : Params) (batch n : Nat) (ids : Array Nat) : FloatArray :=
  let prog : Tape (Var []) := do forward c (← leaves params) batch n ids
  let (y, tape) := prog.run #[]
  tape[y.id]!.value

/-- Mean next-token cross-entropy and its gradient for every parameter.
`targets[r]` is the token that should follow `ids[r]`. -/
def lossAndGrad (c : Config) (params : Params) (batch n : Nat) (ids targets : Array Nat) :
    Float × Params :=
  let prog : Tape (Array (Var []) × Var []) := do
    let ps ← leaves params
    let y ← forward c ps batch n ids
    return (ps, ← crossEntropy (batch * n) c.vocab targets y)
  let ((ps, l), tape) := prog.run #[]
  let g := backward tape
  (tape[l.id]!.value[0]!, ps.map fun p => g[p.id]!)

def loss (c : Config) (params : Params) (batch n : Nat) (ids targets : Array Nat) : Float :=
  let prog : Tape (Var []) := do
    crossEntropy (batch * n) c.vocab targets (← forward c (← leaves params) batch n ids)
  let (l, tape) := prog.run #[]
  tape[l.id]!.value[0]!

/-- The most likely next token after `prompt`, by recomputing the whole window
(no KV cache yet: that is pipeline step 2). -/
def greedyNext (c : Config) (params : Params) (window : Nat) (prompt : Array Nat) : Nat :=
  let ctx := prompt.extract (prompt.size - min prompt.size window) prompt.size
  let n := ctx.size
  let ls := logits c params 1 n ctx
  Id.run do
    let mut best := 0
    let mut bv := -1.0e300
    for t in [0:c.vocab] do
      let v := ls[(n - 1) * c.vocab + t]!
      if v > bv then
        bv := v
        best := t
    return best

def generate (c : Config) (params : Params) (window : Nat) (prompt : Array Nat) (count : Nat) :
    Array Nat := Id.run do
  let mut ts := prompt
  for _ in [0:count] do
    ts := ts.push (greedyNext c params window ts)
  return ts

/-- `x` in scientific notation with three significant digits (Lean's `toString`
prints six decimal places, which hides small errors). -/
def sci (x : Float) : String :=
  if x == 0 then "0" else if x.isNaN then "NaN" else if x.isInf then "inf" else
  let e := (Float.floor (Float.log10 x.abs)).toInt64.toInt
  let m := x / Float.pow 10 (Float.ofInt e)
  let m100 := (Float.round (m * 100)).toInt64.toInt
  let sign := if m100 < 0 then "-" else ""
  let a := m100.natAbs
  s!"{sign}{a / 100}.{if a % 100 < 10 then "0" else ""}{a % 100}e{e}"

#guard sci 1.234e-7 == "1.23e-7" && sci (-25000) == "-2.50e4" && sci 1 == "1.00e0"

end LMProof.Model
