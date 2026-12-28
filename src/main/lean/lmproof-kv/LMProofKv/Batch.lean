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
should have the same bits however tokens are grouped. `lmproof-kv-check` tests that; it
is not proved. The loops run as C (`c/kv_batch.c`) over **panels**: the weights, and the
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
  while P.size < (len + rows + lanes - 1) / lanes * lanes * w do P := P.push 0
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
  deriving Inhabited

/-- One pass of the model. Returns the caches with the parts' tokens added, and for each
part the logits after its last token (empty if not wanted). -/
def forward (c : Config) (m : Weights) (caches : Array Cache) (parts : Array Part) :
    Array FloatArray × Array Cache := Id.run do
  let d := c.dModel
  let ids := parts.flatMap (·.tokens)
  let n := ids.size
  let W := fun (p : Param) => m.packed[c.index p]!
  -- Each part's first position in its text, and its first row in the pass.
  let pos := parts.map fun p => caches[p.text]!.len
  let row := (parts.foldl (fun (a, k) p => (a.push k, k + p.tokens.size)) (#[], 0)).1
  let tbl := Id.run do
    let mut cs := FloatArray.empty
    let mut sn := FloatArray.empty
    for (p, at') in parts.zip pos do
      let t := ropeTablesFrom c.ropeTheta at' p.tokens.size c.headDim
      cs := Fast.appendRow cs t.1
      sn := Fast.appendRow sn t.2
    return (cs, sn)
  let rope := fun heads x => rotate tbl 1 n n heads c.headDim x
  let norm := fun p x => (rmsnormRows c.eps n d x (W p)).1
  let mut caches := caches
  let mut x := embedRows d ids m.embed
  for i in [0:c.nLayers] do
    let proj := fun p o inp x => matPacked n o inp x (W (.proj i p))
    let h := norm (.attnNorm i) x
    let q := rope c.nHeads (proj .q c.qDim d h)
    let k := rope c.nKv (proj .k c.kvDim d h)
    let v := proj .v c.kvDim d h
    let mut a := FloatArray.empty
    for j in [0:parts.size] do
      let (t, r, at', len) := (parts[j]!.text, row[j]!, pos[j]!, parts[j]!.tokens.size)
      let mine := fun (y : FloatArray) => cut y (r * c.kvDim) ((r + len) * c.kvDim)
      -- `modify` takes each array out while it grows, so that nothing is copied.
      caches := caches.modify t fun s => { s with
        keys := s.keys.modify i (packRows c.kvDim at' len · (mine k))
        values := s.values.modify i (Fast.appendRow · (mine v)) }
      a := Fast.appendRow a
        (attendRows c.nHeads c.nKv c.headDim at' r len q caches[t]!.keys[i]! caches[t]!.values[i]!)
    x := ProofFormer.AD.addArr x (proj .o d c.qDim a)
    let h := norm (.mlpNorm i) x
    let g := swigluArr (proj .gate c.ffn d h) (proj .up c.ffn d h)
    x := ProofFormer.AD.addArr x (proj .down d c.ffn g)
  for p in parts do
    caches := caches.modify p.text fun s => { s with len := s.len + p.tokens.size }
  -- The last row of each part that wants logits, all through the head together.
  let want := (parts.zip row).filterMap fun (p, r) => if p.logits then some (r + p.tokens.size - 1) else none
  let last := want.foldl (fun a r => Fast.appendRow a (cut x (r * d) ((r + 1) * d))) FloatArray.empty
  let y := (rmsnormRows c.eps want.size d last (W .finalNorm)).1
  let l := matPacked want.size c.vocab d y (W .head)
  let mut out := #[]
  let mut k := 0
  for p in parts do
    if p.logits then
      out := out.push (cut l (k * c.vocab) ((k + 1) * c.vocab))
      k := k + 1
    else out := out.push .empty
  return (out, caches)

end LMProofKv.Batch
