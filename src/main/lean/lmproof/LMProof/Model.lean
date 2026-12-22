import ProofFormer.Autodiff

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

Training runs on ProofFormer's tape (`ProofFormer.AD`): each operation below
records its value and its vector–Jacobian product, and `AD.backward` walks the
tape. The VJPs are written by hand and checked against central finite
differences (`lmproof-model`), not proved: floats are opaque to core Lean.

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

/-- Every parameter's Hugging Face name and shape, in the order they are stored. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let d := c.dModel
  let mut out := #[("model.embed_tokens.weight", [c.vocab, d])]
  for i in [0:c.nLayers] do
    let p := s!"model.layers.{i}."
    out := out ++ #[
      (p ++ "input_layernorm.weight", [d]),
      (p ++ "self_attn.q_proj.weight", [c.qDim, d]),
      (p ++ "self_attn.k_proj.weight", [c.kvDim, d]),
      (p ++ "self_attn.v_proj.weight", [c.kvDim, d]),
      (p ++ "self_attn.o_proj.weight", [d, c.qDim]),
      (p ++ "post_attention_layernorm.weight", [d]),
      (p ++ "mlp.gate_proj.weight", [c.ffn, d]),
      (p ++ "mlp.up_proj.weight", [c.ffn, d]),
      (p ++ "mlp.down_proj.weight", [d, c.ffn])]
  out := out.push ("model.norm.weight", [d])
  if !c.tied then out := out.push ("lm_head.weight", [c.vocab, d])
  return out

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
  for (name, s) in c.specs do
    let n := numel s
    if name.endsWith "norm.weight" then
      out := out.push ⟨Array.replicate n 1⟩
    else
      let std := if name.endsWith "o_proj.weight" || name.endsWith "down_proj.weight" then
        0.02 / Float.sqrt (2 * c.nLayers.toFloat) else 0.02
      let mut a := FloatArray.emptyWithCapacity n
      for _ in [0:n] do
        let (x, g') := g.normal
        a := a.push (std * x)
        g := g'
      out := out.push a
  return out

/-! ## Dense kernels on row-major arrays -/

def zeros (n : Nat) : FloatArray := ⟨Array.replicate n 0⟩

/-- `y[r, c] = Σ l, x[r, l] · w[c, l]`: `x` is `n × i`, `w` is `o × i`. -/
def matNT (n o i : Nat) (x w : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * o)
  for r in [0:n] do
    for c in [0:o] do
      let mut acc := 0.0
      for l in [0:i] do
        acc := acc + x[r * i + l]! * w[c * i + l]!
      out := out.push acc
  return out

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

/-! ## The operations, on the tape -/

/-- `y = x Wᵀ` (torch's `F.linear`, no bias). `x` is `rows × i`, `w` is `o × i`. -/
def linear (rows o i : Nat) (w x : Var []) : Tape (Var []) := do
  let W ← val w
  let X ← val x
  record (matNT rows o i X W) #[w.id, x.id] fun dy => #[matTN rows o i dy X, matNN rows o i dy W]

/-- Rows of an embedding table: `y[r] = E[ids[r]]`. The gradient adds each row's
gradient into its token's row. -/
def embed (d : Nat) (ids : Array Nat) (e : Var []) : Tape (Var []) := do
  let E ← val e
  let mut y := FloatArray.emptyWithCapacity (ids.size * d)
  for t in ids do
    for c in [0:d] do
      y := y.push E[t * d + c]!
  record y #[e.id] fun dy => Id.run do
    let mut g := zeros E.size
    for r in [0:ids.size] do
      for c in [0:d] do
        let j := ids[r]! * d + c
        g := g.set! j (g[j]! + dy[r * d + c]!)
    return #[g]

/-- RMSNorm over rows of width `d`: `y = x · inv ⊙ w`, `inv = 1/√(mean x² + ε)`. -/
def rmsnorm (eps : Float) (rows d : Nat) (x w : Var []) : Tape (Var []) := do
  let X ← val x
  let W ← val w
  let mut inv := FloatArray.emptyWithCapacity rows
  let mut y := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    let mut ss := 0.0
    for c in [0:d] do
      ss := ss + X[r * d + c]! * X[r * d + c]!
    let k := 1 / Float.sqrt (ss / d.toFloat + eps)
    inv := inv.push k
    for c in [0:d] do
      y := y.push (X[r * d + c]! * k * W[c]!)
  record y #[x.id, w.id] fun dy => Id.run do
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
    return #[dx, dw]

/-- `cos` and `sin` of `pos · θ^(-2i/hd)` for `pos < n`, `i < hd/2`. -/
def ropeTables (theta : Float) (n hd : Nat) : FloatArray × FloatArray := Id.run do
  let half := hd / 2
  let mut cs := FloatArray.emptyWithCapacity (n * half)
  let mut sn := FloatArray.emptyWithCapacity (n * half)
  for p in [0:n] do
    for i in [0:half] do
      let f := 1 / Float.pow theta ((2 * i).toFloat / hd.toFloat)
      let a := p.toFloat * f
      cs := cs.push (Float.cos a)
      sn := sn.push (Float.sin a)
  return (cs, sn)

/-- Rotate `(x[i], x[i + hd/2])` of every head by angle `a(pos, i)`. `sign = -1`
rotates back, which is the VJP (a rotation's transpose is its inverse). -/
def rotate (tbl : FloatArray × FloatArray) (sign : Float) (rows n heads hd : Nat)
    (x : FloatArray) : FloatArray := Id.run do
  let half := hd / 2
  let width := heads * hd
  let mut y := zeros (rows * width)
  for r in [0:rows] do
    let p := r % n
    for h in [0:heads] do
      for i in [0:half] do
        let c := tbl.1[p * half + i]!
        let s := sign * tbl.2[p * half + i]!
        let j₁ := r * width + h * hd + i
        let j₂ := j₁ + half
        y := y.set! j₁ (x[j₁]! * c - x[j₂]! * s)
        y := y.set! j₂ (x[j₂]! * c + x[j₁]! * s)
  return y

/-- RoPE on `rows = batch · n` rows of `heads` heads; row `r` is position `r % n`. -/
def rope (tbl : FloatArray × FloatArray) (rows n heads hd : Nat) (x : Var []) : Tape (Var []) := do
  let X ← val x
  record (rotate tbl 1 rows n heads hd X) #[x.id] fun dy => #[rotate tbl (-1) rows n heads hd dy]

/-- Causal grouped-query attention over `batch` sequences of length `n`.
`q` is `rows × (nh · hd)`, `k` and `v` are `rows × (nkv · hd)`; query head `h`
reads key/value head `h / (nh / nkv)`. Scores are scaled by `1/√hd` and position
`i` attends to positions `≤ i` of its own sequence. -/
def attention (batch n nh nkv hd : Nat) (q k v : Var []) : Tape (Var []) := do
  let Q ← val q
  let K ← val k
  let V ← val v
  let group := nh / nkv
  let qw := nh * hd
  let kw := nkv * hd
  let scale := 1 / Float.sqrt hd.toFloat
  -- probs[((b · nh + h) · n + i) · n + j], zero for j > i
  let mut probs := zeros (batch * nh * n * n)
  let mut out := zeros (batch * n * qw)
  for b in [0:batch] do
    for h in [0:nh] do
      let kh := h / group
      for i in [0:n] do
        let qi := (b * n + i) * qw + h * hd
        let base := ((b * nh + h) * n + i) * n
        let mut mx := -1.0e300
        for j in [0:i + 1] do
          let kj := (b * n + j) * kw + kh * hd
          let mut s := 0.0
          for l in [0:hd] do
            s := s + Q[qi + l]! * K[kj + l]!
          probs := probs.set! (base + j) (s * scale)
          if s * scale > mx then mx := s * scale
        let mut z := 0.0
        for j in [0:i + 1] do
          let e := Float.exp (probs[base + j]! - mx)
          probs := probs.set! (base + j) e
          z := z + e
        for j in [0:i + 1] do
          let p := probs[base + j]! / z
          probs := probs.set! (base + j) p
          let vj := (b * n + j) * kw + kh * hd
          for l in [0:hd] do
            out := out.set! (qi + l) (out[qi + l]! + p * V[vj + l]!)
  let P := probs
  record out #[q.id, k.id, v.id] fun dout => Id.run do
    let mut dq := zeros Q.size
    let mut dk := zeros K.size
    let mut dv := zeros V.size
    for b in [0:batch] do
      for h in [0:nh] do
        let kh := h / group
        for i in [0:n] do
          let qi := (b * n + i) * qw + h * hd
          let base := ((b * nh + h) * n + i) * n
          -- dp_j = dout_i · v_j ; ds_j = p_j (dp_j - Σ p dp)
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
    return #[dq, dk, dv]

def sigmoid (x : Float) : Float := 1 / (1 + Float.exp (-x))

/-- SwiGLU: `silu(g) ⊙ u`, entrywise. -/
def swiglu (g u : Var []) : Tape (Var []) := do
  let G ← val g
  let U ← val u
  let mut y := FloatArray.emptyWithCapacity G.size
  for i in [0:G.size] do
    y := y.push (G[i]! * sigmoid G[i]! * U[i]!)
  record y #[g.id, u.id] fun dy => Id.run do
    let mut dg := FloatArray.emptyWithCapacity G.size
    let mut du := FloatArray.emptyWithCapacity G.size
    for i in [0:G.size] do
      let x := G[i]!
      let s := sigmoid x
      dg := dg.push (dy[i]! * U[i]! * s * (1 + x * (1 - s)))
      du := du.push (dy[i]! * x * s)
    return #[dg, du]

/-- Mean cross-entropy of `rows × vocab` logits against target tokens, by a
stable log-sum-exp. -/
def crossEntropy (rows vocab : Nat) (targets : Array Nat) (logits : Var []) : Tape (Var []) := do
  let L ← val logits
  let mut total := 0.0
  let mut probs := FloatArray.emptyWithCapacity L.size
  for r in [0:rows] do
    let mut mx := -1.0e300
    for c in [0:vocab] do
      if L[r * vocab + c]! > mx then mx := L[r * vocab + c]!
    let mut z := 0.0
    for c in [0:vocab] do
      z := z + Float.exp (L[r * vocab + c]! - mx)
    for c in [0:vocab] do
      probs := probs.push (Float.exp (L[r * vocab + c]! - mx) / z)
    total := total + (mx + Float.log z - L[r * vocab + targets[r]!]!)
  let rf := rows.toFloat
  record (FloatArray.mk #[total / rf]) #[logits.id] fun g => Id.run do
    let k := g[0]! / rf
    let mut d := FloatArray.emptyWithCapacity L.size
    for r in [0:rows] do
      for c in [0:vocab] do
        let p := probs[r * vocab + c]!
        d := d.push (k * (if c == targets[r]! then p - 1 else p))
    return #[d]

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

/-- The index in `Config.specs` of the output head's weight. -/
def Config.headIndex (c : Config) : Nat := if c.tied then 0 else 2 + 9 * c.nLayers

/-- The decoder on `batch` sequences of `n` tokens (`ids` row-major), returning
the `(batch · n) × vocab` logits. -/
def forwardWith (c : Config) (w : Weights) (batch n : Nat) (ids : Array Nat) :
    Tape (Var []) := do
  let rows := batch * n
  let d := c.dModel
  let tbl := ropeTables c.ropeTheta n c.headDim
  let mut x ← w.embed ids
  for i in [0:c.nLayers] do
    let j := 1 + 9 * i
    let h ← rmsnorm c.eps rows d x (← w.norm j)
    let q ← rope tbl rows n c.nHeads c.headDim (← w.linear (j + 1) rows c.qDim d h)
    let k ← rope tbl rows n c.nKv c.headDim (← w.linear (j + 2) rows c.kvDim d h)
    let v ← w.linear (j + 3) rows c.kvDim d h
    let a ← attention batch n c.nHeads c.nKv c.headDim q k v
    x ← add x (← w.linear (j + 4) rows d c.qDim a)
    let h ← rmsnorm c.eps rows d x (← w.norm (j + 5))
    let m ← swiglu (← w.linear (j + 6) rows c.ffn d h) (← w.linear (j + 7) rows c.ffn d h)
    x ← add x (← w.linear (j + 8) rows d c.ffn m)
  let y ← rmsnorm c.eps rows d x (← w.norm (1 + 9 * c.nLayers))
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
