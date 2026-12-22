import LMProof.VitLower
import LMProof.Clip

/-!
# CLIP's towers over any tensor backend (A7)

`imageTower` and `textTower` are `Clip.imageEmbeds` and `Clip.textEmbed`
written once against `Ops`, `EncOps` and `VitOps`. The image tower is
`forwardVit`'s path (patchify as a gather, the class token stacked first)
with no patch bias and a LayerNorm before the encoder; the text tower's
attention is `Ops.attention`, the decoder's causal attention, and its pooling
is a gather of each caption's end-of-text row. The projections are
`Ops.linear` with no bias. The logits and the loss stay on the host
(`Clip.logitsPerText`, `Clip.loss`), as the decoder's loss does.

Both towers use the erf GELU (`EncOps.gelu`); `quick_gelu` models are not
lowered. Weights are read in `lowerSpecs` shapes (the class embedding
`1 × d`, the patch convolution `d × F`, the logit scale left out).
`reference` (`FloatArray`) is bit for bit `Clip`'s functions.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Vit

/-- The weights the towers read, in the shapes they read them. -/
def clipLowerSpecs (c : Clip.Config) : Array (String × List Nat) :=
  (c.specs.filter (·.1 != "logit_scale")).map fun (nm, s) =>
    if nm == "vision_model.embeddings.class_embedding" then (nm, [1, c.vision.dModel])
    else if nm == "vision_model.embeddings.patch_embedding.weight" then (nm, [c.vision.dModel, c.grid.F])
    else (nm, s)

variable [Monad m] [Ops m T] [EncOps m T] [VitOps m T]

/-- A tower's encoder layers (`Clip.layers`), causal or not. -/
def clipLayers (t : Clip.Tower) (w : String → T) (pre : String) (batch n : Nat) (causal : Bool) (x0 : T) : m T := do
  let rows := batch * n
  let d := t.dModel
  let mut x := x0
  for i in [0:t.nLayers] do
    let p := s!"{pre}.encoder.layers.{i}."
    let lin (nm : String) (o inp : Nat) (h : T) : m T := do
      EncOps.bias rows o (← Ops.linear rows o inp (w (p ++ nm ++ ".weight")) h) (w (p ++ nm ++ ".bias"))
    let h ← EncOps.layerNorm t.eps rows d x (w (p ++ "layer_norm1.weight")) (w (p ++ "layer_norm1.bias"))
    let q ← lin "self_attn.q_proj" d d h
    let k ← lin "self_attn.k_proj" d d h
    let v ← lin "self_attn.v_proj" d d h
    let a ← if causal then Ops.attention batch n t.nHeads t.nHeads t.headDim q k v
      else EncOps.attentionBi batch n t.nHeads t.headDim q k v
    x ← Ops.add (← lin "self_attn.out_proj" d d a) x
    let h ← EncOps.layerNorm t.eps rows d x (w (p ++ "layer_norm2.weight")) (w (p ++ "layer_norm2.bias"))
    x ← Ops.add (← lin "mlp.fc2" d t.ffn (← EncOps.gelu (← lin "mlp.fc1" t.ffn d h))) x
  return x

/-- The image tower's projected embeddings, `batch × projDim`, for normalised
`pixels` (`(batch·C·H·Gw) × p`). -/
def imageTower (c : Clip.Config) (w : String → T) (batch : Nat) (pixels : T) : m T := do
  let g := c.grid
  let t := c.vision
  let d := t.dModel
  let n := g.N + 1
  let rows := batch * n
  let toks ← VitOps.view (batch * g.N) g.F (← Ops.embed g.p (patchRows g batch) pixels)
  let pe ← Ops.linear (batch * g.N) d g.F (w "vision_model.embeddings.patch_embedding.weight") toks
  let stacked ← VitOps.catRows 1 (batch * g.N) d (w "vision_model.embeddings.class_embedding") pe
  let order := (Array.range rows).map fun r => if r % n == 0 then 0 else 1 + (r / n) * g.N + (r % n - 1)
  let x ← Ops.add (← Ops.embed d order stacked)
    (← Ops.embed d ((Array.range rows).map (· % n)) (w "vision_model.embeddings.position_embedding.weight"))
  let x ← EncOps.layerNorm t.eps rows d x (w "vision_model.pre_layrnorm.weight") (w "vision_model.pre_layrnorm.bias")
  let x ← clipLayers t w "vision_model" batch n false x
  let cls ← Ops.embed d ((Array.range batch).map (· * n)) x
  let y ← EncOps.layerNorm t.eps batch d cls (w "vision_model.post_layernorm.weight") (w "vision_model.post_layernorm.bias")
  Ops.linear batch c.projDim d (w "visual_projection.weight") y

/-- The text tower's projected embeddings, `batch × projDim`, for `batch`
captions of `n` tokens each (`ids`, row-major). -/
def textTower (c : Clip.Config) (w : String → T) (batch n : Nat) (ids : Array Nat) : m T := do
  let t := c.text
  let d := t.dModel
  let rows := batch * n
  let x ← Ops.add (← Ops.embed d ids (w "text_model.embeddings.token_embedding.weight"))
    (← Ops.embed d ((Array.range rows).map (· % n)) (w "text_model.embeddings.position_embedding.weight"))
  let x ← clipLayers t w "text_model" batch n true x
  let x ← EncOps.layerNorm t.eps rows d x (w "text_model.final_layer_norm.weight") (w "text_model.final_layer_norm.bias")
  let eot := (Array.range batch).map fun b => b * n + Clip.eotPos (ids.extract (b * n) ((b + 1) * n))
  Ops.linear batch c.projDim d (w "text_projection.weight") (← Ops.embed d eot x)

end LMProof.Lower
