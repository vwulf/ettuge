import LMProof.Decode
import LMProofKv.Decode
import LMProofKv.Fast

/-!
# Many tokens through the model at once

`Decode.Cache.step` takes one token of one text. A server runs one pass of the model
over many: the next token of every text it is writing, a piece of a prompt it is still
reading, or both together. `forward` is that pass. Each `Part` names a text by the
number of its cache and brings the tokens to add to it.

What a pass costs has two sides. Every weight is read from memory once, however many
tokens there are, and every token needs its own arithmetic with it.

A token's row meets the same numbers in the same order as in `Cache.step`, so the logits
have the same bits however tokens are grouped: `LMProofKv.BatchExact` proves it
(`forward_exact`). The loops run as C (`c/kv_batch.c`) over **panels**: the weights, and the
keys, are kept with eight rows interleaved. Core Lean only.
-/

namespace LMProofKv.Batch

open LMProof.Model

/-! ## Panels -/

/-- Rows in a panel. -/
def lanes : Nat := 8

/-- Where a panel array of width `w` has entry `l` of row `j`. -/
@[inline] def slot (w j l : Nat) : Nat := j / lanes * lanes * w + l * lanes + j % lanes

/-- `rows` rows of width `w` from `x`, after the `len` rows that `P` has. Lanes with no
row yet are zero. -/
@[extern "lmproof_kv_pack_rows"]
def packRows (w len rows : @& Nat) (P : FloatArray) (x : @& FloatArray) : FloatArray := Id.run do
  let mut P := P
  for _ in [0:(len + rows + lanes - 1) / lanes * lanes * w - P.size] do P := P.push 0
  for r in [0:rows] do
    for l in [0:w] do P := P.set! (slot w (len + r) l) (x[r * w + l]?.getD 0)
  return P

/-- The first `rows` rows, as an ordinary array. -/
def unpack (w rows : Nat) (P : FloatArray) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) (rows * w) fun k => P[slot w (k / w) (k % w)]!

/-- Entries `i` to `j`. -/
@[extern "lmproof_kv_cut"]
def cut (x : @& FloatArray) (i j : @& Nat) : FloatArray := slice x i j

/-- `matNT` with the weights in panels. -/
@[extern "lmproof_kv_mat_packed"]
def matPacked (n o i : @& Nat) (x P : @& FloatArray) : FloatArray := matNT n o i x (unpack i o P)

/-- Attention of the queries' rows `start … start + n - 1`, which stand at positions
`len, len + 1, …` of their text: each over the keys (in panels) and values up to its own. -/
@[extern "lmproof_kv_attend_rows"]
def attendRows (nh nkv hd len start n : @& Nat) (Q K V : @& FloatArray) : FloatArray := Id.run do
  let K := unpack (nkv * hd) (len + n) K
  let mut out := FloatArray.empty
  for r in [0:n] do
    let q := cut Q ((start + r) * (nh * hd)) ((start + r + 1) * (nh * hd))
    out := LMProof.Decode.appendRow out (LMProof.Decode.attendRow nh nkv hd (len + r + 1) q K V)
  return out

/-! ## The pass -/

/-- A model whose matrices are in panels. -/
structure Weights where
  /-- In `Config.index` order; the norms are as they were. -/
  packed : Params
  /-- The embedding table, by rows. -/
  embed : FloatArray

def Weights.of (c : Config) (ps : Params) : Weights :=
  let packed := c.params.map fun p =>
    let w := ps[c.index p]!
    match c.shape p with
    | [o, i] => packRows i 0 o .empty w
    | _ => w
  { packed, embed := ps[c.index .embed]! }

/-- One text's keys (in panels) and values, per layer. -/
structure Cache where
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat
  deriving Inhabited

def Cache.empty (c : Config) : Cache :=
  { keys := Array.replicate c.nLayers .empty, values := Array.replicate c.nLayers .empty, len := 0 }

/-- Tokens for the text whose cache has number `text`. A pass may have one part per text. -/
structure Part where
  text : Nat
  tokens : Array Nat
  /-- Whether the logits after its last token are wanted. In the middle of a prompt they
  are not, and the output head is the largest matrix. -/
  logits : Bool := true
  /-- Whether they are wanted after each of its tokens, as when guesses are checked. -/
  every : Bool := false
  deriving Inhabited

/-- How many of its last tokens the logits are wanted after. -/
def Part.wanted (p : Part) : Nat :=
  if p.logits then if p.every then p.tokens.size else min 1 p.tokens.size else 0

/-- `m 0 + … + m (j - 1)`. -/
def total (m : Nat → Nat) : Nat → Nat
  | 0 => 0
  | j + 1 => total m j + m j

/-- Where the tokens of a pass stand: one row each, part after part. -/
structure Layout where
  parts : Array Part
  /-- Each part's first position in its text. -/
  pos : Array Nat
  /-- Each part's first row in the pass. -/
  row : Array Nat
  /-- The rows in all. -/
  n : Nat
  ids : Array Nat
  /-- Every row's angles, `cos` and `sin`. -/
  cos : FloatArray
  sin : FloatArray

def Layout.size (P : Layout) (j : Nat) : Nat := P.parts[j]!.tokens.size

def layout (c : Config) (caches : Array Cache) (parts : Array Part) : Layout :=
  let size := fun j => parts[j]!.tokens.size
  let pos := parts.map fun p => caches[p.text]!.len
  let angles := fun j => ropeTablesFrom c.ropeTheta pos[j]! (size j) c.headDim
  let all := List.range parts.size
  { parts, pos, row := (Array.range parts.size).map (total size), n := total size parts.size
    ids := all.foldl (fun a j => a ++ parts[j]!.tokens) #[]
    cos := all.foldl (fun a j => Fast.appendRow a (angles j).1) .empty
    sin := all.foldl (fun a j => Fast.appendRow a (angles j).2) .empty }

/-- Part `j`'s rows of `k` and `v` go into layer `i` of its text's cache. `modify` takes
each array out while it grows, so that nothing is copied. -/
def addRows (c : Config) (P : Layout) (i : Nat) (k v : FloatArray) (caches : Array Cache) (j : Nat) : Array Cache :=
  let mine := fun y => cut y (P.row[j]! * c.kvDim) ((P.row[j]! + P.size j) * c.kvDim)
  caches.modify P.parts[j]!.text fun s => { s with
    keys := s.keys.modify i (packRows c.kvDim P.pos[j]! (P.size j) · (mine k))
    values := s.values.modify i (Fast.appendRow · (mine v)) }

/-- Attention in layer `i`: each part over its own text. -/
def attend (c : Config) (P : Layout) (i : Nat) (q k v : FloatArray) (caches : Array Cache) : Array Cache × FloatArray :=
  (List.range P.parts.size).foldl (fun (caches, a) j =>
    let caches := addRows c P i k v caches j
    let a := Fast.appendRow a (attendRows c.nHeads c.nKv c.headDim P.pos[j]! P.row[j]! (P.size j) q
      caches[P.parts[j]!.text]!.keys[i]! caches[P.parts[j]!.text]!.values[i]!)
    (caches, a)) (caches, .empty)

/-- Layer `i` for all rows. Attention, and with it where the keys and values are, is an argument: it
gets the layer, the queries, the keys and the values of the pass. -/
def layerWith {σ : Type} (c : Config) (m : Weights) (P : Layout)
    (att : Nat → FloatArray → FloatArray → FloatArray → σ → σ × FloatArray) : σ × FloatArray → Nat → σ × FloatArray
  | (caches, x), i =>
    let norm := fun p x => (rmsnormRows c.eps P.n c.dModel x m.packed[c.index p]!).1
    let proj := fun p o inp x => matPacked P.n o inp x m.packed[c.index (.proj i p)]!
    let rope := fun heads x => rotate (P.cos, P.sin) 1 P.n P.n heads c.headDim x
    let h := norm (.attnNorm i) x
    let q := rope c.nHeads (proj .q c.qDim c.dModel h)
    let k := rope c.nKv (proj .k c.kvDim c.dModel h)
    let v := proj .v c.kvDim c.dModel h
    let (caches, a) := att i q k v caches
    let x := ProofFormer.AD.addArr x (proj .o c.dModel c.qDim a)
    let h := norm (.mlpNorm i) x
    let g := swigluArr (proj .gate c.ffn c.dModel h) (proj .up c.ffn c.dModel h)
    (caches, ProofFormer.AD.addArr x (proj .down c.dModel c.ffn g))

/-- Layer `i`, with a cache for each text. -/
def layer (c : Config) (m : Weights) (P : Layout) : Array Cache × FloatArray → Nat → Array Cache × FloatArray :=
  layerWith c m P (attend c P)

/-- The logits that each part wants, from the last layer's rows, all through the head
together. -/
def heads (c : Config) (m : Weights) (P : Layout) (x : FloatArray) : Array FloatArray :=
  let want := fun j => P.parts[j]!.wanted
  let last := (List.range P.parts.size).foldl (fun a j => Fast.appendRow a
    (cut x ((P.row[j]! + (P.size j - want j)) * c.dModel) ((P.row[j]! + P.size j) * c.dModel))) .empty
  let rows := total want P.parts.size
  let y := (rmsnormRows c.eps rows c.dModel last m.packed[c.index .finalNorm]!).1
  let l := matPacked rows c.vocab c.dModel y m.packed[c.index .head]!
  (Array.range P.parts.size).map fun j => cut l (total want j * c.vocab) ((total want j + want j) * c.vocab)

/-- One pass of the model. Returns the caches with the parts' tokens added, and for each
part the logits that it wants, row after row (empty if none). -/
def forward (c : Config) (m : Weights) (caches : Array Cache) (parts : Array Part) :
    Array FloatArray × Array Cache :=
  let P := layout c caches parts
  let (caches, x) := (List.range c.nLayers).foldl (layer c m P) (caches, embedRows c.dModel P.ids m.embed)
  let caches := (List.range parts.size).foldl (fun a j =>
    a.modify parts[j]!.text fun s => { s with len := s.len + parts[j]!.tokens.size }) caches
  (heads c m P x, caches)

end LMProofKv.Batch
