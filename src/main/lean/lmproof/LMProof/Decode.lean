import LMProof.Model

/-!
# KV-cache decoding and sampling (Roadmap 6, pipeline step 2)

`Model.logits` recomputes the whole sequence for every new token. Decoding with a
**KV cache** keeps each layer's rotated keys and values for the positions seen so
far, so a new token costs one row through each layer plus attention over the
cache.

`Cache.step` does the same arithmetic in the same order as `Model.forward` for
that row: the same kernels, the same summation order, the same RoPE angles. So a
cached run's logits equal the full recomputation's **bit for bit**
(`lmproof-decode` checks this on random models, `lmproof-smol` on SmolLM2).

`sample` picks the next token from one row of logits: greedy at temperature 0,
otherwise softmax at the temperature, restricted to the `topK` most likely
tokens and then to the smallest set whose probability reaches `topP` (nucleus
sampling), drawn with a seeded generator.

Core Lean only.
-/

namespace LMProof.Decode

open LMProof.Model

/-- Rotated keys and values, per layer, for the positions seen so far. -/
structure Cache where
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat

def Cache.empty (c : Config) : Cache :=
  { keys := Array.replicate c.nLayers .empty, values := Array.replicate c.nLayers .empty, len := 0 }

/-! ## One row of the model's kernels -/

def rmsRow (eps : Float) (x w : FloatArray) : FloatArray := Id.run do
  let d := x.size
  let mut ss := 0.0
  for i in [0:d] do ss := ss + x[i]! * x[i]!
  let k := 1 / Float.sqrt (ss / d.toFloat + eps)
  let mut y := FloatArray.emptyWithCapacity d
  for i in [0:d] do y := y.push (x[i]! * k * w[i]!)
  return y

def appendRow (a b : FloatArray) : FloatArray := b.foldl (·.push ·) a

def addRow (a b : FloatArray) : FloatArray := Id.run do
  let mut y := FloatArray.emptyWithCapacity a.size
  for i in [0:a.size] do y := y.push (a[i]! + b[i]!)
  return y

/-- RoPE for one row at position `p`: the angles `Model.ropeTables` computes. -/
def ropeRow (theta : Float) (p heads hd : Nat) (x : FloatArray) : FloatArray := Id.run do
  let half := hd / 2
  let mut y := x
  for i in [0:half] do
    let f := 1 / Float.pow theta ((2 * i).toFloat / hd.toFloat)
    let a := p.toFloat * f
    let c := Float.cos a
    let s := Float.sin a
    for h in [0:heads] do
      let j₁ := h * hd + i
      let j₂ := j₁ + half
      y := y.set! j₁ (x[j₁]! * c - x[j₂]! * s)
      y := y.set! j₂ (x[j₂]! * c + x[j₁]! * s)
  return y

/-- Attention of one query row over `len` cached rows, causal by construction:
the cache holds only positions up to this one. -/
def attendRow (nh nkv hd len : Nat) (q : FloatArray) (K V : FloatArray) : FloatArray := Id.run do
  let group := nh / nkv
  let kw := nkv * hd
  let scale := 1 / Float.sqrt hd.toFloat
  let mut out := zeros (nh * hd)
  let mut probs := zeros len
  for h in [0:nh] do
    let kh := h / group
    let qi := h * hd
    let mut mx := -1.0e300
    for j in [0:len] do
      let kj := j * kw + kh * hd
      let mut s := 0.0
      for l in [0:hd] do s := s + q[qi + l]! * K[kj + l]!
      probs := probs.set! j (s * scale)
      if s * scale > mx then mx := s * scale
    let mut z := 0.0
    for j in [0:len] do
      let e := Float.exp (probs[j]! - mx)
      probs := probs.set! j e
      z := z + e
    for j in [0:len] do
      let p := probs[j]! / z
      let vj := j * kw + kh * hd
      for l in [0:hd] do
        out := out.set! (qi + l) (out[qi + l]! + p * V[vj + l]!)
  return out

/-- Feed one token: extend the cache and return the logits for the next token. -/
def Cache.step (c : Config) (ps : Params) (cache : Cache) (token : Nat) : FloatArray × Cache := Id.run do
  let d := c.dModel
  let pos := cache.len
  let E := ps[0]!
  let mut x := FloatArray.emptyWithCapacity d
  for i in [0:d] do x := x.push E[token * d + i]!
  let mut keys := cache.keys
  let mut values := cache.values
  for li in [0:c.nLayers] do
    let p := fun j => ps[1 + 9 * li + j]!
    let h := rmsRow c.eps x (p 0)
    let q := ropeRow c.ropeTheta pos c.nHeads c.headDim (matNT 1 c.qDim d h (p 1))
    let k := ropeRow c.ropeTheta pos c.nKv c.headDim (matNT 1 c.kvDim d h (p 2))
    let v := matNT 1 c.kvDim d h (p 3)
    let K := appendRow keys[li]! k
    let V := appendRow values[li]! v
    keys := keys.set! li K
    values := values.set! li V
    let a := attendRow c.nHeads c.nKv c.headDim (pos + 1) q K V
    x := addRow x (matNT 1 d c.qDim a (p 4))
    let h := rmsRow c.eps x (p 5)
    let g := matNT 1 c.ffn d h (p 6)
    let u := matNT 1 c.ffn d h (p 7)
    let mut m := FloatArray.emptyWithCapacity c.ffn
    for i in [0:c.ffn] do m := m.push (g[i]! * sigmoid g[i]! * u[i]!)
    x := addRow x (matNT 1 d c.ffn m (p 8))
  let last := 1 + 9 * c.nLayers
  let y := rmsRow c.eps x ps[last]!
  let head := if c.tied then ps[0]! else ps[last + 1]!
  (matNT 1 c.vocab d y head, { keys, values, len := pos + 1 })

/-- Feed a prompt; the logits after each of its tokens, and the cache. -/
def prefill (c : Config) (ps : Params) (tokens : Array Nat) : Array FloatArray × Cache := Id.run do
  let mut cache := Cache.empty c
  let mut rows := #[]
  for t in tokens do
    let (l, cache') := cache.step c ps t
    rows := rows.push l
    cache := cache'
  return (rows, cache)

/-! ## Sampling -/

structure Sampling where
  /-- 0 means greedy. -/
  temperature : Float := 0
  /-- Keep only the `topK` most likely tokens; 0 keeps all. -/
  topK : Nat := 0
  /-- Then keep the smallest set of most likely tokens whose probability reaches `topP`. -/
  topP : Float := 1
  deriving Repr

def argmax (l : FloatArray) : Nat := Id.run do
  let mut best := 0
  let mut bv := -1.0e300
  for i in [0:l.size] do
    if l[i]! > bv then bv := l[i]!; best := i
  return best

/-- The tokens `sample` can return and their probabilities, most likely first
(ties by smaller id), after temperature, top-k and top-p. -/
def candidates (s : Sampling) (l : FloatArray) : Array (Nat × Float) := Id.run do
  let idx := (List.range l.size).toArray.qsort fun a b => l[a]! > l[b]! || (l[a]! == l[b]! && a < b)
  let k := if s.topK == 0 then idx.size else min s.topK idx.size
  let kept := idx.extract 0 k
  let mx := l[kept[0]!]!
  let ws := kept.map fun i => Float.exp ((l[i]! - mx) / s.temperature)
  let z := ws.foldl (· + ·) 0
  let mut out := #[]
  let mut acc := 0.0
  for j in [0:kept.size] do
    let p := ws[j]! / z
    out := out.push (kept[j]!, p)
    acc := acc + p
    if acc ≥ s.topP then break
  let z' := out.foldl (fun a (_, p) => a + p) 0
  return out.map fun (i, p) => (i, p / z')

/-- The next token, and the generator's next state. -/
def sample (s : Sampling) (l : FloatArray) (g : Rng) : Nat × Rng :=
  if s.temperature ≤ 0 then (argmax l, g) else
  let cs := candidates s l
  let (u, g) := g.uniform
  Id.run do
    let mut acc := 0.0
    for (i, p) in cs do
      acc := acc + p
      if u < acc then return (i, g)
    return ((cs.back?.map (·.1)).getD (argmax l), g)

/-- Continue `prompt` by `count` tokens with the cache, stopping early after any
token in `stop`. Returns the new tokens. -/
def generate (c : Config) (ps : Params) (prompt : Array Nat) (count : Nat) (s : Sampling := {})
    (seed : Nat := 0) (stop : List Nat := []) : Array Nat := Id.run do
  let (rows, cache) := prefill c ps prompt
  let mut cache := cache
  let mut l := rows.back?.getD .empty
  let mut g : Rng := ⟨seed.toUInt64 * 0x9E3779B97F4A7C15 + 5⟩
  let mut out := #[]
  for _ in [0:count] do
    let (t, g') := sample s l g
    g := g'
    out := out.push t
    if stop.contains t then break
    let (l', cache') := cache.step c ps t
    l := l'
    cache := cache'
  return out

end LMProof.Decode
