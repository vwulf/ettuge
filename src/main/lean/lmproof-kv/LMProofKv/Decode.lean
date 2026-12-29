import LMProofKv.Index
import LMProofKv.Fast

/-!
# Decoding with finished chunks in a store

A decoder with its past in a `Store`. `Net` is what this needs to know of a model: how a
token enters a layer (its query, key row and value row) and how it leaves, given the rows
to attend to. `plain` is the decoder of `LMProof.Decode` and `LMProof.LastKV`, and
`LMProofKv.Latent` has DeepSeek's latent attention. `step`, `feed` and `prefill` without a
`Net` are the plain decoder's.

The sequence is cut into chunks of `chunk` tokens. The open chunk's keys and
values stay in memory, for every layer. When it fills, `Policy.source` says which
layer's rows go into each stream, they are cut into blocks and appended, their
boxes join the index, and the open rows are dropped.

At each layer the query must exist before its blocks can be chosen, so the loop
goes layer by layer: compute the queries, let the picker load blocks of the stream
that `Policy.reads` names, and attend over those rows and the open chunk's.
In the plain decoder attention is lmproof's `attendRow`, given fewer rows. `LMProofKv.Fast`
has it, and the other two functions that take most of the time, with C code to run in
their place.

`Policy.shared g` lets each run of `g` layers read what the run's last layer wrote.
`g = 1` is the ordinary cache and `g = L` is LastKV. In between is untried here
beyond checking that it runs.

`LMProofKv.Exact`: with `Choice.all`, these are lmproof's decoders in memory, bit
for bit. Core Lean only.
-/

namespace LMProofKv

open LMProof.Model

/-- What a layer makes of a token's row before attention: its heads' queries, and the key
and value rows that later tokens will read. -/
structure Entering where
  q : FloatArray
  key : FloatArray
  value : FloatArray

/-- A decoder, as the cache sees it. -/
structure Net where
  layers : Nat
  /-- Numbers in a key row, and in a value row. -/
  width : Nat
  vwidth : Nat
  /-- A token's first row. -/
  start : (token : Nat) → FloatArray
  /-- Layer `i` on the row `x` of the token at position `pos`, up to attention. -/
  enter : (pos i : Nat) → (x : FloatArray) → Entering
  /-- The queries as pickers see them. -/
  query : (i : Nat) → (q : FloatArray) → Query FloatArray
  /-- The rest of layer `i`: attention of `q` over `len` key and value rows, and what
  follows it. The row for the next layer. -/
  leave : (i len : Nat) → (x q K V : FloatArray) → FloatArray
  /-- From the last layer's row. -/
  logits : FloatArray → FloatArray

/-- lmproof's decoder, `LMProof.Decode`. -/
def plain (c : Config) (ps : Params) : Net where
  layers := c.nLayers
  width := c.kvDim
  vwidth := c.kvDim
  start token := embedRows c.dModel #[token] (ps[c.index .embed]!)
  enter pos i x :=
    let proj := fun p o x => Fast.matNT 1 o c.dModel x (ps[c.index (.proj i p)]!)
    let tbl := ropeTablesFrom c.ropeTheta pos 1 c.headDim
    let h := (rmsnormRows c.eps 1 c.dModel x (ps[c.index (.attnNorm i)]!)).1
    { q := rotate tbl 1 1 1 c.nHeads c.headDim (proj .q c.qDim h)
      key := rotate tbl 1 1 1 c.nKv c.headDim (proj .k c.kvDim h)
      value := proj .v c.kvDim h }
  query i q := { layer := i, nh := c.nHeads, nkv := c.nKv, hd := c.headDim, q }
  leave i len x q K V :=
    let d := c.dModel
    let proj := fun p o inp x => Fast.matNT 1 o inp x (ps[c.index (.proj i p)]!)
    let x := ProofFormer.AD.addArr x (proj .o d c.qDim (Fast.attendRow c.nHeads c.nKv c.headDim len q K V))
    let h := (rmsnormRows c.eps 1 d x (ps[c.index (.mlpNorm i)]!)).1
    ProofFormer.AD.addArr x (proj .down d c.ffn (swigluArr (proj .gate c.ffn d h) (proj .up c.ffn d h)))
  logits x := Fast.matNT 1 c.vocab c.dModel (rmsnormRows c.eps 1 c.dModel x (ps[c.index .finalNorm]!)).1 (ps[c.index .head]!)

/-- Which layers' rows are kept for finished chunks, and which layer reads which. -/
structure Policy where
  /-- Tokens per chunk. -/
  chunk : Nat
  /-- Rows per block; a chunk's last block may be shorter. -/
  block : Nat
  streams : Nat
  /-- The stream that a layer reads. -/
  reads : (layer : Nat) → Nat
  /-- The layer whose keys and values a stream keeps. -/
  source : (stream : Nat) → Nat
  /-- Fetch ahead: while layer `i` runs, hint the blocks that layer `i + ahead` picked
  last time. 0: no hints. -/
  ahead : Nat := 0
  /-- What the index keeps of a block beside its box; nothing, or `Policy.rounded`. -/
  extra : Block FloatArray → ByteArray := fun _ => .empty

namespace Policy

/-- Each run of `g` layers shares the rows of its last layer. -/
def shared (c : Config) (g chunk block : Nat) (ahead := 0) : Policy where
  chunk; block; ahead
  streams := (c.nLayers + g - 1) / g
  reads i := i / g
  source s := min ((s + 1) * g) c.nLayers - 1

/-- The ordinary cache of a model of `layers` layers: every layer reads its own rows. -/
def each (layers chunk block : Nat) (ahead := 0) : Policy where
  chunk; block; ahead
  streams := layers
  reads i := i
  source s := s

/-- The ordinary cache of the plain decoder. -/
def perLayer (c : Config) (chunk block : Nat) (ahead := 0) : Policy := each c.nLayers chunk block ahead

/-- LastKV: every layer reads the last layer's rows. -/
def lastKV (c : Config) (chunk block : Nat) (ahead := 0) : Policy where
  chunk; block; ahead
  streams := 1
  reads _ := 0
  source _ := c.nLayers - 1

/-- How many blocks a chunk is cut into, per stream. -/
def cuts (p : Policy) : Nat := (p.chunk + p.block - 1) / p.block

/-- The number, in its stream, of the block that starts at `start`. -/
def number (p : Policy) (start : Nat) : Nat := start / p.chunk * p.cuts + start % p.chunk / p.block

def ok (p : Policy) (c : Config) : Bool :=
  p.chunk > 0 && p.block > 0 && c.nLayers > 0 && c.ok &&
    (List.range c.nLayers).all (fun i => p.reads i < p.streams) &&
    (List.range p.streams).all (fun s => p.source s < c.nLayers)

end Policy

/-- What decoding keeps in memory. -/
structure State where
  /-- For each stream, its blocks' entries. -/
  index : Array (Array (Entry FloatArray))
  /-- Each layer's keys and values for the open chunk. -/
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat
  /-- A hash of the tokens so far. -/
  tag : UInt64
  /-- The blocks that each layer picked last. -/
  last : Array (List Nat)

def tagSeed : UInt64 := 0xcbf29ce484222325

/-- One more token (FNV-1a, a word at a time). -/
def tagNext (h : UInt64) (token : Nat) : UInt64 := (h ^^^ token.toUInt64) * 0x100000001b3

/-- Before the first token, for a model of `layers` layers. -/
def State.start (layers : Nat) (p : Policy) : State where
  index := Array.replicate p.streams #[]
  keys := Array.replicate layers .empty
  values := Array.replicate layers .empty
  len := 0
  tag := tagSeed
  last := Array.replicate layers []

def State.empty (c : Config) (p : Policy) : State := .start c.nLayers p

/-- Bytes held in memory: the index and the open chunk. -/
def State.bytes (st : State) : Nat :=
  st.index.foldl (fun n es => es.foldl (fun n e => n + 8 * (e.lo.size + e.hi.size) + e.extra.size) n) 0 +
    8 * (st.keys.foldl (fun n a => n + a.size) 0 + st.values.foldl (fun n a => n + a.size) 0)

/-- Entries `[i, j)`. -/
def slice (X : FloatArray) (i j : Nat) : FloatArray := ⟨X.data.extract i j⟩

/-- The rows of a chunk of `C` that starts at `start`, keys `w` wide and values `v`, in
blocks of `B`. -/
def cut (w v C B start : Nat) (tag : UInt64) (K V : FloatArray) : List (Block FloatArray) :=
  (List.range ((C + B - 1) / B)).map fun j =>
    { start := start + j * B, rows := min B (C - j * B), tag,
      keys := slice K (j * B * w) ((j + 1) * B * w), values := slice V (j * B * v) ((j + 1) * B * v) }

/-- The rows of some blocks, one after another. -/
def gather (f : Block FloatArray → FloatArray) (bs : List (Block FloatArray)) : FloatArray :=
  bs.foldl (fun a b => Fast.appendRow a (f b)) .empty

def rowsIn (bs : List (Block FloatArray)) : Nat := bs.foldl (fun n b => n + b.rows) 0

namespace Net
variable {σ : Type} {m : Type → Type} [Monad m]
variable (N : Net) (p : Policy) (S : Store FloatArray σ m) (pick : Picker FloatArray (StateT σ m))

/-- One layer on one token's row `s.1.1`, given the index: the row for the next
layer, the open chunk's keys and values, and what each layer picked last. -/
def layerStep (index : Array (Array (Entry FloatArray))) (pos : Nat)
    (s : (FloatArray × Array FloatArray × Array FloatArray) × Array (List Nat)) (i : Nat) :
    StateT σ m ((FloatArray × Array FloatArray × Array FloatArray) × Array (List Nat)) := do
  let ((x, keys, values), last) := s
  let next := (i + p.ahead) % N.layers
  S.hint (p.reads next) (if p.ahead = 0 then [] else last[next]!)
  let e := N.enter pos i x
  let K := Fast.appendRow keys[i]! e.key
  let V := Fast.appendRow values[i]! e.value
  let bs ← pick (N.query i e.q) index[p.reads i]! (S.reader (p.reads i))
  let x := N.leave i (rowsIn bs + (pos % p.chunk + 1)) x e.q
    (Fast.appendRow (gather (·.keys) bs) K) (Fast.appendRow (gather (·.values) bs) V)
  return ((x, keys.set! i K, values.set! i V), last.set! i (bs.map (p.number ·.start)))

/-- Append blocks to stream `s`, and their boxes to its index. -/
def push (s : Nat) (index : Array (Array (Entry FloatArray))) (bs : List (Block FloatArray)) :
    StateT σ m (Array (Array (Entry FloatArray))) :=
  bs.foldlM (fun ix b => do S.append s b; return ix.modify s (·.push (entryOf p.extra N.width b))) index

/-- Feed one token: the logits for the next one, and the state. -/
def step (st : State) (token : Nat) : StateT σ m (FloatArray × State) := do
  let ((x, keys, values), last) ← (List.range N.layers).foldlM (N.layerStep p S pick st.index st.len)
    ((N.start token, st.keys, st.values), st.last)
  let l := N.logits x
  let len := st.len + 1
  let tag := tagNext st.tag token
  if len % p.chunk = 0 then
    let index ← (List.range p.streams).foldlM (fun ix s =>
      N.push p S s ix (cut N.width N.vwidth p.chunk p.block (len - p.chunk) tag keys[p.source s]! values[p.source s]!)) st.index
    S.commit
    return (l, { index, keys := Array.replicate N.layers .empty, values := Array.replicate N.layers .empty, len, tag, last })
  else
    return (l, { st with keys, values, len, tag, last })

/-- Feed tokens from `st`: the logits after each, and the state. -/
def feed (st : State) (tokens : List Nat) : StateT σ m (Array FloatArray × State) :=
  tokens.foldlM (fun r t => do let (l, st) ← N.step p S pick r.2 t; return (r.1.push l, st)) (#[], st)

/-- Feed a prompt from the start. -/
def prefill (tokens : Array Nat) : StateT σ m (Array FloatArray × State) :=
  N.feed p S pick (.start N.layers p) tokens.toList

end Net

/-! ## The plain decoder's -/

section
variable {σ : Type} {m : Type → Type} [Monad m]
variable (c : Config) (p : Policy) (S : Store FloatArray σ m) (pick : Picker FloatArray (StateT σ m)) (ps : Params)

@[inherit_doc Net.step]
def step (st : State) (token : Nat) : StateT σ m (FloatArray × State) := (plain c ps).step p S pick st token

@[inherit_doc Net.feed]
def feed (st : State) (tokens : List Nat) : StateT σ m (Array FloatArray × State) := (plain c ps).feed p S pick st tokens

@[inherit_doc Net.prefill]
def prefill (tokens : Array Nat) : StateT σ m (Array FloatArray × State) := (plain c ps).prefill p S pick tokens

end

end LMProofKv
