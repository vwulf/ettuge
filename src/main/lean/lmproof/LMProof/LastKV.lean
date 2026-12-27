import LMProof.Decode

/-!
# LastKV: every layer reads past chunks from the last layer's cache

LastKV (Cai et al., "Last Layer KV Cache is All You Need", 2026;
code at github.com/Zefan-Cai/LastKV, MIT) changes only where a decoder's
attention looks for the past. The sequence is cut into chunks of `C` tokens.
Inside a chunk, attention is causal and every layer uses its own keys and values,
as in the A1 decoder. For earlier chunks, every layer reads the keys and values
that the **last** layer computed for them:

```
A[c, ℓ] = Attn(Q[c, ℓ], [K[<c, L]; K[c, ℓ]], [V[<c, L]; V[c, ℓ]])
```

So the cache that decoding keeps is one layer deep for finished chunks, and the
whole stack deep only for the chunk being filled. Chunks run one after another
(the last layer of chunk `c` must finish before chunk `c + 1` starts), and the
gradient of a later chunk's loss flows back through the shared keys and values
into earlier chunks, like backpropagation through time.

This is the simplest variant, `reusekv` without its blend: the paper's code also
mixes chunk `c - 1`'s own keys with the last layer's through a learned gate per
key/value head. Here there is no gate, so a LastKV model has exactly the A1
decoder's parameters (`Model.Config`, `Model.Params`) and its checkpoints. The
weights, RMSNorm, RoPE at absolute positions, GQA and SwiGLU are untouched.

* `attentionPrefixRows`: attention of a chunk's queries over `m` earlier key rows
  and the chunk's own, causal within the chunk. With `m = 0` it is
  `attentionRows` (`attentionPrefix_zero`).
* `forwardOf` records the chunked forward pass on the tape, for training;
  `logits` and `lossAndGrad` run it.
* `Cache.step` decodes one token: it keeps the last layer's keys and values for
  finished chunks and every layer's for the current one.

`LMProof.LastKVExact` proves that a single chunk is the A1 decoder, that
decoding with the cache gives the chunked forward pass's logits bit for bit, and
how many rows the cache holds. `lmproof-lastkv` checks the gradients against
finite differences, the decoder against the forward pass, and trains it.

Core Lean only.
-/

namespace LMProof.LastKV

open ProofFormer ProofFormer.Buffer ProofFormer.AD
open LMProof.Model

/-- The chunks of a sequence of `n` tokens, as `(start, length)`: all `C` long
but the last. -/
def chunks (C n : Nat) : List (Nat × Nat) :=
  (List.range ((n + C - 1) / C)).map fun k => (k * C, min C (n - k * C))

#guard chunks 4 10 == [(0, 4), (4, 4), (8, 2)]
#guard chunks 4 8 == [(0, 4), (4, 4)]
#guard chunks 16 10 == [(0, 10)]

section
variable {A α : Type} [Buffer A α] [Add α] [Sub α] [Mul α] [Div α] [Neg α] [Zero α] [One α] [NatCast α]
  [LT α] [DecidableLT α] [Exp α] [Roots α]

/-- `b` after `a`. -/
@[specialize] def catArr (a b : A) : A :=
  ofFn (size a + size b) fun i => if i < size a then at! a i else at! b (i - size a)

/-- Causal grouped-query attention of `batch` chunks of `n` queries over `m`
earlier key rows and the chunk's own `n`. Batch `b`'s keys and values are rows
`b · (m + n) …` of `K` and `V`: the `m` earlier rows, then the chunk's. Query `i`
reads the earlier rows and the chunk's rows `≤ i`. Returns the output and the
probabilities, `P[((b · nh + h) · n + i) · (m + n) + j]`. The same code as
`attentionRows`, which is the case `m = 0`. -/
@[specialize] def attentionPrefixRows (batch m n nh nkv hd : Nat) (Q K V : A) : A × A :=
  let group := nh / nkv
  let kw := nkv * hd
  let scale : α := 1 / Roots.sqrt (hd : α)
  let P : A := rows (batch * nh * n) (m + n) fun q =>
    let i := q % n
    let h := q / n % nh
    let b := q / n / nh
    attnWeights Q ((b * n + i) * (nh * hd) + h * hd) K (b * (m + n)) kw (h / group * hd) (m + i + 1) (m + n)
      hd scale
  let out : A := rows (batch * n * nh) hd fun q =>
    let h := q % nh
    let i := q / nh % n
    let b := q / nh / n
    attnMix P (((b * nh + h) * n + i) * (m + n)) V (b * (m + n)) kw (h / group * hd) (m + i + 1) hd
  (out, P)

/-- Its vector–Jacobian product, given the probabilities: `(dq, dk, dv)`, the
same as `Model.attentionVjp` over `m + i + 1` keys. -/
@[specialize] def attentionPrefixVjp (batch m n nh nkv hd : Nat) (Q K V P dout : A) : A × A × A := Id.run do
  let group := nh / nkv
  let qw := nh * hd
  let kw := nkv * hd
  let scale : α := 1 / Roots.sqrt (hd : α)
  let mut dq : A := Buffer.zeros (size Q)
  let mut dk : A := Buffer.zeros (size K)
  let mut dv : A := Buffer.zeros (size V)
  for b in [0:batch] do
    for h in [0:nh] do
      for i in [0:n] do
        let qi := (b * n + i) * qw + h * hd
        let base := ((b * nh + h) * n + i) * (m + n)
        let dp : A := ofFn (m + i + 1) fun j =>
          let vj := (b * (m + n) + j) * kw + h / group * hd
          sumTo hd fun l => at! dout (qi + l) * at! V (vj + l)
        let dot := sumTo (m + i + 1) fun j => at! P (base + j) * at! dp j
        for j in [0:m + i + 1] do
          let p := at! P (base + j)
          let kj := (b * (m + n) + j) * kw + h / group * hd
          let ds := p * (at! dp j - dot) * scale
          for l in [0:hd] do
            dv := addAt dv (kj + l) (p * at! dout (qi + l))
            dq := addAt dq (qi + l) (ds * at! K (kj + l))
            dk := addAt dk (kj + l) (ds * at! Q (qi + l))
  return (dq, dk, dv)

/-! ## The operations on the tape -/

variable [Inhabited A]

/-- `b` after `a`; the gradient splits back. -/
@[specialize] def cat (a b : Var []) : TapeOf A (Var []) := do
  let X ← val a
  let Y ← val b
  record (catArr X Y) #[a.id, b.id] fun dy =>
    #[ofFn (size X) fun i => at! dy i, ofFn (size Y) fun i => at! dy (size X + i)]

@[specialize] def attentionPrefix (batch m n nh nkv hd : Nat) (q k v : Var []) : TapeOf A (Var []) := do
  let Q ← val q
  let K ← val k
  let V ← val v
  let (out, P) := attentionPrefixRows batch m n nh nkv hd Q K V
  record out #[q.id, k.id, v.id] fun dout =>
    let (dq, dk, dv) := attentionPrefixVjp batch m n nh nkv hd Q K V P dout; #[dq, dk, dv]

/-- An empty array on the tape: where the history and the logits start. -/
@[specialize] def none' : TapeOf A (Var []) := record (Buffer.zeros 0) #[] fun _ => #[]

/-- Layer `i` on a chunk of `len` rows whose earlier positions' keys and values
(`m` rows, the last layer's) are `hk`, `hv`. `tbl` holds the rotations of the
chunk's positions. Returns the new rows and this layer's rotated keys and values
for the chunk. -/
@[specialize] def layerOf (c : Config) (eps : α) (tbl : A × A) (w : WeightsOf A) (m len i : Nat)
    (hk hv x : Var []) : TapeOf A (Var [] × Var [] × Var []) := do
  let d := c.dModel
  let proj := fun p o inp x => w.linear (c.index (.proj i p)) len o inp x
  let h ← rmsnorm eps len d x (← w.norm (c.index (.attnNorm i)))
  let q ← rope tbl len len c.nHeads c.headDim (← proj .q c.qDim d h)
  let k ← rope tbl len len c.nKv c.headDim (← proj .k c.kvDim d h)
  let v ← proj .v c.kvDim d h
  let a ← attentionPrefix 1 m len c.nHeads c.nKv c.headDim q (← cat hk k) (← cat hv v)
  let x ← add x (← proj .o d c.qDim a)
  let h ← rmsnorm eps len d x (← w.norm (c.index (.mlpNorm i)))
  let g ← swiglu (← proj .gate c.ffn d h) (← proj .up c.ffn d h)
  let x ← add x (← proj .down d c.ffn g)
  return (x, k, v)

/-- One chunk through every layer and the head: its logits, and the history
extended by the last layer's keys and values for it. -/
@[specialize] def chunkOf (c : Config) (eps : α) (tables : Nat → Nat → A × A) (w : WeightsOf A)
    (ids : Array Nat) (s len : Nat) (hk hv : Var []) : TapeOf A (Var [] × Var [] × Var []) := do
  let mut x ← w.embed (ids.extract s (s + len))
  let mut lk := hk
  let mut lv := hv
  for i in [0:c.nLayers] do
    let (x', k, v) ← layerOf c eps (tables s len) w s len i hk hv x
    x := x'
    lk := k
    lv := v
  let y ← rmsnorm eps len c.dModel x (← w.norm (c.index .finalNorm))
  let l ← w.linear c.headIndex len c.vocab c.dModel y
  return (l, ← cat hk lk, ← cat hv lv)

/-- One sequence, chunk by chunk: its `ids.size × vocab` logits. -/
@[specialize] def seqOf (c : Config) (C : Nat) (eps : α) (tables : Nat → Nat → A × A) (w : WeightsOf A)
    (ids : Array Nat) : TapeOf A (Var []) := do
  let mut hk ← none'
  let mut hv ← none'
  let mut out ← none'
  for (s, len) in chunks C ids.size do
    let (l, hk', hv') ← chunkOf c eps tables w ids s len hk hv
    out ← cat out l
    hk := hk'
    hv := hv'
  return out

/-- `batch` sequences of `n` tokens (`ids` row-major), each on its own: the
`(batch · n) × vocab` logits, in the order `Model.forwardOf` gives them. -/
@[specialize] def forwardOf (c : Config) (C : Nat) (eps : α) (tables : Nat → Nat → A × A) (w : WeightsOf A)
    (batch n : Nat) (ids : Array Nat) : TapeOf A (Var []) := do
  let mut out ← none'
  for b in [0:batch] do
    out ← cat out (← seqOf c C eps tables w (ids.extract (b * n) (b * n + n)))
  return out

/-- The loss and its gradient for every parameter. -/
@[specialize] def lossAndGradOf (c : Config) (C : Nat) (eps : α) (tables : Nat → Nat → A × A)
    (params : Array A) (batch n : Nat) (ids targets : Array Nat) : α × Array A :=
  let prog : TapeOf A (Array (Var []) × Var []) := do
    let ps ← leaves params
    let y ← forwardOf c C eps tables (.ofVars c.dModel ps) batch n ids
    let l ← crossEntropy (batch * n) c.vocab targets y
    return (ps, l)
  let ((ps, l), tape) := prog.run #[]
  let g := backward tape
  (at! tape[l.id]!.value 0, ps.map fun p => g[p.id]!)

end

/-! ## At `Float` -/

def tablesOf (c : Config) (s len : Nat) : FloatArray × FloatArray := ropeTablesFrom c.ropeTheta s len c.headDim

def forward (c : Config) (C : Nat) (ps : Array (Var [])) (batch n : Nat) (ids : Array Nat) : Tape (Var []) :=
  forwardOf c C c.eps (tablesOf c) (.ofVars c.dModel ps) batch n ids

/-- Logits of `batch` sequences of `n` tokens, chunk by chunk. -/
def logits (c : Config) (C : Nat) (params : Params) (batch n : Nat) (ids : Array Nat) : FloatArray :=
  let prog : Tape (Var []) := do forward c C (← leaves params) batch n ids
  let (y, tape) := prog.run #[]
  tape[y.id]!.value

def lossAndGrad (c : Config) (C : Nat) (params : Params) (batch n : Nat) (ids targets : Array Nat) :
    Float × Params :=
  lossAndGradOf c C c.eps (tablesOf c) params batch n ids targets

def loss (c : Config) (C : Nat) (params : Params) (batch n : Nat) (ids targets : Array Nat) : Float :=
  (crossEntropyRows (batch * n) c.vocab targets (logits c C params batch n ids)).1

/-! ## Decoding -/

/-- What decoding keeps: the last layer's rotated keys and values for every
finished chunk, and each layer's own for the chunk being filled. -/
structure Cache where
  histK : FloatArray
  histV : FloatArray
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat

def Cache.empty (c : Config) : Cache :=
  { histK := .empty, histV := .empty, keys := Array.replicate c.nLayers .empty,
    values := Array.replicate c.nLayers .empty, len := 0 }

/-- How many key rows (and as many value rows) the cache holds. -/
def Cache.rows (c : Config) (k : Cache) : Nat :=
  (k.histK.size + k.keys.foldl (fun n a => n + a.size) 0) / c.kvDim

open LMProof.Decode (appendRow attendRow)

/-- Feed one token: the logits for the next one, and the cache. When the token
fills its chunk, the last layer's keys and values for the chunk join the history
and the per-layer rows are dropped. -/
def Cache.step (c : Config) (C : Nat) (ps : Params) (cache : Cache) (token : Nat) : FloatArray × Cache := Id.run do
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
    -- The history's rows and this layer's own: `pos + 1` in all.
    let a := attendRow c.nHeads c.nKv c.headDim (pos + 1) q (appendRow cache.histK K) (appendRow cache.histV V)
    x := ProofFormer.AD.addArr x (proj .o d c.qDim a)
    let h := norm (.mlpNorm i) x
    let m := swigluArr (proj .gate c.ffn d h) (proj .up c.ffn d h)
    x := ProofFormer.AD.addArr x (proj .down d c.ffn m)
  let y := norm .finalNorm x
  let l := matNT 1 c.vocab d y (W .head)
  if (pos + 1) % C == 0 then
    return (l, { histK := appendRow cache.histK keys[c.nLayers - 1]!,
                 histV := appendRow cache.histV values[c.nLayers - 1]!,
                 keys := Array.replicate c.nLayers .empty, values := Array.replicate c.nLayers .empty,
                 len := pos + 1 })
  else
    return (l, { cache with keys, values, len := pos + 1 })

/-- Feed a prompt; the logits after each of its tokens, and the cache. -/
def prefill (c : Config) (C : Nat) (ps : Params) (tokens : Array Nat) : Array FloatArray × Cache := Id.run do
  let mut cache := Cache.empty c
  let mut rows := #[]
  for t in tokens do
    let (l, cache') := cache.step c C ps t
    rows := rows.push l
    cache := cache'
  return (rows, cache)

/-- Continue `prompt` greedily by `count` tokens. -/
def generate (c : Config) (C : Nat) (ps : Params) (prompt : Array Nat) (count : Nat) : Array Nat := Id.run do
  let (rows, cache) := prefill c C ps prompt
  let mut cache := cache
  let mut l := rows.back?.getD .empty
  let mut out := #[]
  for _ in [0:count] do
    let t := LMProof.Decode.argmax l
    out := out.push t
    let (l', cache') := cache.step c C ps t
    l := l'
    cache := cache'
  return out

end LMProof.LastKV
