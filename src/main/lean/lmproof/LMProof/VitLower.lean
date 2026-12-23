import LMProof.BertLower
import LMProof.Vit

/-!
# ViT over any tensor backend (A6)

`forwardVit` is `Vit.logits` written once against `Ops`, `EncOps` and two
more operations, `VitOps.catRows` (two matrices stacked) and `VitOps.view`
(the same numbers seen as another shape). Everything else that only moves
data is `Ops.embed`, a gather of rows:

* **patchify** is a gather: the image, seen as rows of `p` pixels (one
  kernel row of one patch), has each token's `C·p` rows at
  `(c·H + gy·p + ky)·Gw + gx`; gathering them in token order and viewing the
  result as `N × F` gives the tokens of `Grid.patchify` (`patchRows`,
  checked equal to it);
* the class token goes first by stacking it on the patch embeddings and
  gathering the rows in sequence order;
* the position embeddings, and the class-token rows at the end, are gathers.

The weights are read in `lowerSpecs` shapes: the class token `1 × d`, the
positions `n × d`, the patch convolution `d × F`, and the pixels
`(batch·C·H·Gw) × p`. `reference` (`FloatArray`) is bit for bit `Vit.logits`.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Vit

class VitOps (m : Type → Type) (T : Type) where
  /-- `a` (`r₁ × d`) above `b` (`r₂ × d`). -/
  catRows (r₁ r₂ d : Nat) (a b : T) : m T
  /-- The same numbers, in order, as a `rows × cols` matrix. -/
  view (rows cols : Nat) (x : T) : m T

/-- The rows of the image (as rows of `p` pixels, `batch` images) that make
each image's tokens, in order: token `(gy, gx)`, then `(c, ky)`. -/
def patchRows (g : Grid) (batch : Nat) : Array Nat := Id.run do
  let per := g.C * g.H * g.Gw
  let mut ids := #[]
  for b in [0:batch] do
    for gy in [0:g.Gh] do
      for gx in [0:g.Gw] do
        for c in [0:g.C] do
          for ky in [0:g.p] do
            ids := ids.push (b * per + (c * g.H + gy * g.p + ky) * g.Gw + gx)
  return ids

/-- The weights `forwardVit` reads, in the shapes it reads them. -/
def lowerSpecs (c : Vit.Config) : Array (String × List Nat) :=
  c.specs.map fun (nm, s) =>
    if nm == "vit.embeddings.cls_token" then (nm, [1, c.dModel])
    else if nm == "vit.embeddings.position_embeddings" then (nm, [c.seqLen, c.dModel])
    else if nm == "vit.embeddings.patch_embeddings.projection.weight" then (nm, [c.dModel, c.grid.F])
    else (nm, s)

variable [Monad m] [Ops m T] [EncOps m T] [VitOps m T]

/-- ViT's logits, `batch × labels`, for normalised `pixels`
(`(batch·C·H·Gw) × p`). -/
def forwardVit (c : Vit.Config) (w : String → T) (batch : Nat) (pixels : T) : m T := do
  let g := c.grid
  let d := c.dModel
  let n := c.seqLen
  let rows := batch * n
  let toks ← VitOps.view (batch * g.N) g.F (← Ops.embed g.p (patchRows g batch) pixels)
  let pe ← EncOps.bias (batch * g.N) d
    (← Ops.linear (batch * g.N) d g.F (w "vit.embeddings.patch_embeddings.projection.weight") toks)
    (w "vit.embeddings.patch_embeddings.projection.bias")
  let stacked ← VitOps.catRows 1 (batch * g.N) d (w "vit.embeddings.cls_token") pe
  let order := (Array.range rows).map fun r => if r % n == 0 then 0 else 1 + (r / n) * g.N + (r % n - 1)
  let mut x ← Ops.add (← Ops.embed d order stacked)
    (← Ops.embed d ((Array.range rows).map (· % n)) (w "vit.embeddings.position_embeddings"))
  for i in [0:c.nLayers] do
    let p := s!"vit.encoder.layer.{i}."
    let lin (nm : String) (o inp : Nat) (h : T) : m T := do
      EncOps.bias rows o (← Ops.linear rows o inp (w (p ++ nm ++ ".weight")) h) (w (p ++ nm ++ ".bias"))
    let h ← EncOps.layerNorm c.eps rows d x (w (p ++ "layernorm_before.weight")) (w (p ++ "layernorm_before.bias"))
    let q ← lin "attention.attention.query" d d h
    let k ← lin "attention.attention.key" d d h
    let v ← lin "attention.attention.value" d d h
    x ← Ops.add (← lin "attention.output.dense" d d (← EncOps.attentionBi batch n c.nHeads c.headDim q k v)) x
    let h ← EncOps.layerNorm c.eps rows d x (w (p ++ "layernorm_after.weight")) (w (p ++ "layernorm_after.bias"))
    x ← Ops.add (← lin "output.dense" d c.ffn (← EncOps.gelu (← lin "intermediate.dense" c.ffn d h))) x
  let y ← EncOps.layerNorm c.eps rows d x (w "vit.layernorm.weight") (w "vit.layernorm.bias")
  let cls ← Ops.embed d ((Array.range batch).map (· * n)) y
  EncOps.bias batch c.labels.size (← Ops.linear batch c.labels.size d (w "classifier.weight") cls)
    (w "classifier.bias")

instance referenceVit : VitOps Id FloatArray where
  catRows _ _ _ a b := ⟨a.data ++ b.data⟩
  view _ _ x := x

end LMProof.Lower
