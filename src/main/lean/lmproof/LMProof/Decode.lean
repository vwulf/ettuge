import LMProof.Model

/-!
# KV-cache decoding and sampling (Roadmap 6, pipeline step 2)

`Model.logits` recomputes the whole sequence for every new token. Decoding with a
**KV cache** keeps each layer's rotated keys and values for the positions seen so
far, so a new token costs one row through each layer plus attention over the
cache.

`Cache.step` runs one row through the same kernels (`LMProof.Kernels`) that
`Model.forward` records on the tape: `embedRows`, `rmsnormRows`, `matNT`,
`rotate` with `ropeTablesFrom` at the row's position, `attendHead` over the
cached rows and `swigluArr`. So a cached run's logits equal the full
recomputation's **bit for bit**: `LMProof.CacheExact` proves it
(`prefill_logits`), and `lmproof-decode` checks the compiled code on random
models, `lmproof-smol` on SmolLM2.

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

/-! ## One token through the model -/

/-- `b` after `a`. A loop over indices, which core Lean can reason about
(`FloatArray.foldl`'s own loop is private). -/
def appendRow (a b : FloatArray) : FloatArray := Id.run do
  let mut out := a
  for i in [0:b.size] do out := out.push b[i]!
  return out

/-- Attention of one query row over `len` cached rows, causal by construction:
the cache holds only positions up to this one. -/
def attendRow (nh nkv hd len : Nat) (q K V : FloatArray) : FloatArray := Id.run do
  let scale := 1 / Float.sqrt hd.toFloat
  let mut out := zeros (nh * hd)
  for h in [0:nh] do
    let (_, o) := attendHead q (h * hd) K V 0 (nkv * hd) (h / (nh / nkv) * hd) len hd scale
    for l in [0:hd] do
      out := out.set! (h * hd + l) o[l]!
  return out

/-- Feed one token: extend the cache and return the logits for the next token. -/
def Cache.step (c : Config) (ps : Params) (cache : Cache) (token : Nat) : FloatArray × Cache := Id.run do
  let d := c.dModel
  let pos := cache.len
  let W := fun (p : Param) => ps[c.index p]!
  let tbl := ropeTablesFrom c.ropeTheta pos 1 c.headDim
  let rope := fun heads x => rotate tbl 1 1 1 heads c.headDim x
  let norm := fun p x => (rmsnormRows c.eps 1 d x (W p)).1
  let mut x := embedRows d #[token] (W .embed)
  let mut keys := cache.keys
  let mut values := cache.values
  for i in [0:c.nLayers] do
    let proj := fun p o inp x => matNT 1 o inp x (W (.proj i p))
    let h := norm (.attnNorm i) x
    let q := rope c.nHeads (proj .q c.qDim d h)
    let K := appendRow keys[i]! (rope c.nKv (proj .k c.kvDim d h))
    let V := appendRow values[i]! (proj .v c.kvDim d h)
    keys := keys.set! i K
    values := values.set! i V
    let a := attendRow c.nHeads c.nKv c.headDim (pos + 1) q K V
    x := ProofFormer.AD.addArr x (proj .o d c.qDim a)
    let h := norm (.mlpNorm i) x
    let m := swigluArr (proj .gate c.ffn d h) (proj .up c.ffn d h)
    x := ProofFormer.AD.addArr x (proj .down d c.ffn m)
  let y := norm .finalNorm x
  (matNT 1 c.vocab d y (W .head), { keys, values, len := pos + 1 })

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
