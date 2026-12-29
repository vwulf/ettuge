import LMProofKv.Batch
import Ele.Batching

/-!
# Keys and values in blocks that texts share

`Batch.forward` keeps each text's keys and values in arrays of their own. Here one array per
layer has room for all texts. It is cut into blocks of `B` rows, and a text has a table that
says which block its rows `0 … B - 1` are in, which has the next `B`, and so on. Two texts that
begin alike can then use the same blocks. vLLM calls this paged attention.

`Paged.model` is this memory as an `Ele.Batching.Model`, so `Ele.Batching` decides which text
gets which block, and `pass` is what the network does with them: `Batch`'s layers, with another
attention (`layerWith`). `LMProofKv.PagedExact` proves that the logits are the same, bit for bit. The
loops run as C (`c/kv_batch.c`), which needs `B` to be a multiple of eight, as the keys are in
panels of eight rows. Nothing is moved to where it can be read in one go: the C follows the
table. Core Lean only.
-/

namespace LMProofKv.Paged

open LMProof.Model LMProofKv.Batch

/-- The row of the memory that has row `r` of a text. -/
def place (B : Nat) (table : Array Nat) (r : Nat) : Nat := table[r / B]! * B + r % B

/-- Write rows `start … start + rows - 1` of a text's keys. -/
@[extern "lmproof_kv_put_keys"]
def putKeys (w B : @& Nat) (table : @& Array Nat) (start rows : @& Nat) (K : FloatArray) (x : @& FloatArray) :
    FloatArray := Id.run do
  let mut K := K
  for r in [0:rows] do
    for l in [0:w] do K := K.set! (slot w (place B table (start + r)) l) x[r * w + l]!
  return K

/-- The same for its values, which are not in panels. -/
@[extern "lmproof_kv_put_values"]
def putValues (w B : @& Nat) (table : @& Array Nat) (start rows : @& Nat) (V : FloatArray) (x : @& FloatArray) :
    FloatArray := Id.run do
  let mut V := V
  for r in [0:rows] do
    for l in [0:w] do V := V.set! (place B table (start + r) * w + l) x[r * w + l]!
  return V

/-- Copy the first `n` rows of block `src` to block `dst`. -/
@[extern "lmproof_kv_copy_keys"]
def copyKeys (w B src dst n : @& Nat) (K : FloatArray) : FloatArray := Id.run do
  let mut K := K
  for r in [0:n] do
    for l in [0:w] do K := K.set! (slot w (dst * B + r) l) K[slot w (src * B + r) l]!
  return K

@[extern "lmproof_kv_copy_values"]
def copyValues (w B src dst n : @& Nat) (V : FloatArray) : FloatArray := Id.run do
  let mut V := V
  for r in [0:n] do
    for l in [0:w] do V := V.set! ((dst * B + r) * w + l) V[(src * B + r) * w + l]!
  return V

/-- A text's first `n` rows, one after the other. `at' R l` is where the memory has entry `l` of its row `R`. -/
def gather (at' : Nat → Nat → Nat) (w B : Nat) (table : Array Nat) (n : Nat) (X : FloatArray) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) (n * w) fun k => X[at' (place B table (k / w)) (k % w)]!

def gatherKeys (w : Nat) := gather (slot w) w
def gatherValues (w : Nat) := gather (fun R l => R * w + l) w

/-- `Batch.attendRows`, for a text whose keys and values are where its table says. -/
@[extern "lmproof_kv_attend_paged"]
def attendPaged (nh nkv hd B : @& Nat) (table : @& Array Nat) (len start n : @& Nat) (Q K V : @& FloatArray) :
    FloatArray := Id.run do
  let K := gatherKeys (nkv * hd) B table (len + n) K
  let V := gatherValues (nkv * hd) B table (len + n) V
  let mut out := FloatArray.empty
  for r in [0:n] do
    let q := Batch.cut Q ((start + r) * (nh * hd)) ((start + r + 1) * (nh * hd))
    out := LMProof.Decode.appendRow out (LMProof.Decode.attendRow nh nkv hd (len + r + 1) q K V)
  return out

/-! ## The pass -/

/-- The keys (in panels) and values of all texts, per layer. -/
structure Store where
  keys : Array FloatArray
  values : Array FloatArray
  deriving Inhabited

/-- `n` zeros. -/
@[extern "lmproof_kv_zeros"]
def zeros (n : @& Nat) : FloatArray := ⟨Array.replicate n 0⟩

/-- Numbers in one layer's keys, for `N` blocks of `B` rows. -/
def keysSize (w B N : Nat) : Nat := (N * B + lanes - 1) / lanes * lanes * w

/-- Room for `N` blocks of `B` rows. -/
def Store.empty (c : Config) (B N : Nat) : Store :=
  { keys := (Array.range c.nLayers).map fun _ => zeros (keysSize c.kvDim B N)
    values := (Array.range c.nLayers).map fun _ => zeros (N * B * c.kvDim) }

/-- Part `j`'s rows of `k` and `v` go into layer `i`, where its table says. -/
def putRows (c : Config) (P : Layout) (B : Nat) (tables : Array (Array Nat)) (i : Nat) (k v : FloatArray) (s : Store)
    (j : Nat) : Store :=
  let mine := fun (y : FloatArray) => Batch.cut y (P.row[j]! * c.kvDim) ((P.row[j]! + P.size j) * c.kvDim)
  { keys := s.keys.modify i (putKeys c.kvDim B tables[j]! P.pos[j]! (P.size j) · (mine k))
    values := s.values.modify i (putValues c.kvDim B tables[j]! P.pos[j]! (P.size j) · (mine v)) }

/-- Attention in layer `i`: each part over its own text. -/
def attend (c : Config) (P : Layout) (B : Nat) (tables : Array (Array Nat)) (i : Nat) (q k v : FloatArray) (s : Store) :
    Store × FloatArray :=
  (List.range P.parts.size).foldl (fun (s, a) j =>
    let s := putRows c P B tables i k v s j
    let a := Fast.appendRow a (attendPaged c.nHeads c.nKv c.headDim B tables[j]! P.pos[j]! P.row[j]! (P.size j) q
      s.keys[i]! s.values[i]!)
    (s, a)) (s, .empty)

/-- The pieces as parts of a pass. -/
def partsOf (ps : Array (Ele.Batching.Piece Nat)) : Array Part :=
  (Array.range ps.size).map fun j => { text := j, tokens := ps[j]!.tokens, logits := ps[j]!.answer }

/-- Where the pieces' tokens stand. Of a cache, `layout` looks at the length only. -/
def layoutOf (c : Config) (ps : Array (Ele.Batching.Piece Nat)) : Layout :=
  layout c (ps.map fun p => { keys := #[], values := #[], len := p.start }) (partsOf ps)

/-- One pass of the model. -/
def pass (c : Config) (m : Batch.Weights) (B : Nat) (s : Store) (ps : Array (Ele.Batching.Piece Nat)) : Array FloatArray × Store :=
  let P := layoutOf c ps
  let (s, x) := (List.range c.nLayers).foldl (layerWith c m P (attend c P B (ps.map (·.table))))
    (s, embedRows c.dModel P.ids m.embed)
  (heads c m P x, s)

/-- Copy the first `n` rows of a block, in every layer. -/
def copy (c : Config) (B : Nat) (s : Store) (src dst n : Nat) : Store :=
  (List.range c.nLayers).foldl (fun s i =>
    { keys := s.keys.modify i (copyKeys c.kvDim B src dst n), values := s.values.modify i (copyValues c.kvDim B src dst n) }) s

/-- A language model over blocks of `B` rows. -/
def model (c : Config) (m : Batch.Weights) (B : Nat) : Ele.Batching.Model Nat FloatArray Store :=
  { pass := pass c m B, copy := copy c B }

/-! ## Requests -/

/-- A text to be continued by the likeliest token each time, up to one of `stop`. -/
structure Ask where
  prompt : Array Nat
  limit : Nat
  stop : List Nat := []
  deriving Repr, Inhabited

def Ask.request (a : Ask) : Ele.Batching.Request Nat FloatArray :=
  { prompt := a.prompt, limit := a.limit, pick := fun _ l => LMProof.Decode.argmax l, stop := a.stop.contains }

/-- The engine before the first request. -/
def start (c : Config) (cfg : Ele.Batching.Config Nat FloatArray) : Ele.Batching.State Nat FloatArray Store :=
  .start cfg (.empty c cfg.rows cfg.blocks)

end LMProofKv.Paged
