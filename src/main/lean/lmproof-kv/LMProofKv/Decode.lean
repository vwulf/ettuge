import LMProofKv.Index
import LMProofKv.Fast

/-!
# Decoding with finished chunks in a store

The decoder of `LMProof.Decode` and `LMProof.LastKV`, with the past in a `Store`.
The sequence is cut into chunks of `chunk` tokens. The open chunk's keys and
values stay in memory, for every layer. When it fills, `Policy.source` says which
layer's rows go into each stream, they are cut into blocks and appended, their
boxes join the index, and the open rows are dropped.

At each layer the query must exist before its blocks can be chosen, so the loop
goes layer by layer: compute the queries, let the picker load blocks of the stream
that `Policy.reads` names, and attend over those rows and the open chunk's.
Attention is lmproof's `attendRow`, given fewer rows. `LMProofKv.Fast` has it, and the
other two functions that take most of the time, with C code to run in their place.

`Policy.shared g` lets each run of `g` layers read what the run's last layer wrote.
`g = 1` is the ordinary cache and `g = L` is LastKV. In between is untried here
beyond checking that it runs.

`LMProofKv.Exact`: with `Choice.all`, these are lmproof's decoders in memory, bit
for bit. Core Lean only.
-/

namespace LMProofKv

open LMProof.Model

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

/-- The ordinary cache: every layer reads its own rows. -/
def perLayer (c : Config) (chunk block : Nat) (ahead := 0) : Policy where
  chunk; block; ahead
  streams := c.nLayers
  reads i := i
  source s := s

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

/-- Rows `X` of a chunk of `C` that starts at `start`, `w` wide, in blocks of `B`. -/
def cut (w C B start : Nat) (tag : UInt64) (K V : FloatArray) : List (Block FloatArray) :=
  (List.range ((C + B - 1) / B)).map fun j =>
    { start := start + j * B, rows := min B (C - j * B), tag,
      keys := slice K (j * B * w) ((j + 1) * B * w), values := slice V (j * B * w) ((j + 1) * B * w) }

/-- The rows of some blocks, one after another. -/
def gather (f : Block FloatArray → FloatArray) (bs : List (Block FloatArray)) : FloatArray :=
  bs.foldl (fun a b => Fast.appendRow a (f b)) .empty

def rowsIn (bs : List (Block FloatArray)) : Nat := bs.foldl (fun n b => n + b.rows) 0

section
variable {σ : Type} {m : Type → Type} [Monad m]
variable (c : Config) (p : Policy) (S : Store FloatArray σ m) (pick : Picker FloatArray (StateT σ m)) (ps : Params)

/-- One layer on one token's row `s.1.1`, given the index: the row for the next
layer, the open chunk's keys and values, and what each layer picked last. -/
def layerStep (index : Array (Array (Entry FloatArray))) (pos : Nat)
    (s : (FloatArray × Array FloatArray × Array FloatArray) × Array (List Nat)) (i : Nat) :
    StateT σ m ((FloatArray × Array FloatArray × Array FloatArray) × Array (List Nat)) := do
  let d := c.dModel
  let W := fun (p : Param) => ps[c.index p]!
  let tbl := ropeTablesFrom c.ropeTheta pos 1 c.headDim
  let rope := fun heads x => rotate tbl 1 1 1 heads c.headDim x
  let norm := fun p x => (rmsnormRows c.eps 1 d x (W p)).1
  let proj := fun p o inp x => Fast.matNT 1 o inp x (W (.proj i p))
  let ((x, keys, values), last) := s
  let next := (i + p.ahead) % c.nLayers
  S.hint (p.reads next) (if p.ahead = 0 then [] else last[next]!)
  let h := norm (.attnNorm i) x
  let q := rope c.nHeads (proj .q c.qDim d h)
  let K := Fast.appendRow keys[i]! (rope c.nKv (proj .k c.kvDim d h))
  let V := Fast.appendRow values[i]! (proj .v c.kvDim d h)
  let bs ← pick { layer := i, nh := c.nHeads, nkv := c.nKv, hd := c.headDim, q } index[p.reads i]! (S.reader (p.reads i))
  let a := Fast.attendRow c.nHeads c.nKv c.headDim (rowsIn bs + (pos % p.chunk + 1)) q
    (Fast.appendRow (gather (·.keys) bs) K) (Fast.appendRow (gather (·.values) bs) V)
  let x := ProofFormer.AD.addArr x (proj .o d c.qDim a)
  let h := norm (.mlpNorm i) x
  let g := swigluArr (proj .gate c.ffn d h) (proj .up c.ffn d h)
  return ((ProofFormer.AD.addArr x (proj .down d c.ffn g), keys.set! i K, values.set! i V),
    last.set! i (bs.map (p.number ·.start)))

/-- Append blocks to stream `s`, and their boxes to its index. -/
def push (s : Nat) (index : Array (Array (Entry FloatArray))) (bs : List (Block FloatArray)) :
    StateT σ m (Array (Array (Entry FloatArray))) :=
  bs.foldlM (fun ix b => do S.append s b; return ix.modify s (·.push (entryOf p.extra c.kvDim b))) index

/-- Feed one token: the logits for the next one, and the state. -/
def step (st : State) (token : Nat) : StateT σ m (FloatArray × State) := do
  let ((x, keys, values), last) ← (List.range c.nLayers).foldlM (layerStep c p S pick ps st.index st.len)
    ((embedRows c.dModel #[token] (ps[c.index .embed]!), st.keys, st.values), st.last)
  let l := Fast.matNT 1 c.vocab c.dModel (rmsnormRows c.eps 1 c.dModel x (ps[c.index .finalNorm]!)).1 (ps[c.index .head]!)
  let len := st.len + 1
  let tag := tagNext st.tag token
  if len % p.chunk = 0 then
    let index ← (List.range p.streams).foldlM (fun ix s =>
      push c p S s ix (cut c.kvDim p.chunk p.block (len - p.chunk) tag keys[p.source s]! values[p.source s]!)) st.index
    S.commit
    return (l, { index, keys := Array.replicate c.nLayers .empty, values := Array.replicate c.nLayers .empty, len, tag, last })
  else
    return (l, { st with keys, values, len, tag, last })

/-- Feed tokens from `st`: the logits after each, and the state. -/
def feed (st : State) (tokens : List Nat) : StateT σ m (Array FloatArray × State) :=
  tokens.foldlM (fun r t => do let (l, st) ← step c p S pick ps r.2 t; return (r.1.push l, st)) (#[], st)

/-- Feed a prompt from the start. -/
def prefill (tokens : Array Nat) : StateT σ m (Array FloatArray × State) :=
  feed c p S pick ps (.empty c p) tokens.toList

end

end LMProofKv
