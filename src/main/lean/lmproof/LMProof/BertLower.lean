import LMProof.Ops
import LMProof.Bert

/-!
# BERT over any tensor backend (A5)

An encoder needs four operations the decoder did not: adding a bias row,
LayerNorm, the erf GELU, and attention with no mask. `EncOps` names them, and
`forwardBert` is `Bert.mlmLogits` written once against `Ops` and `EncOps`.
The position and token-type embeddings are `Ops.embed` of the tables at the
positions `r % n` and at type `0`.

`reference` is the instance over `FloatArray` (`Bert`'s functions), so
`forwardBert` over it is `Bert.mlmLogits` bit for bit.
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Bert

class EncOps (m : Type → Type) (T : Type) where
  /-- `x + b` for each row of a `rows × o` matrix. -/
  bias (rows o : Nat) (x b : T) : m T
  /-- LayerNorm of `rows` rows of width `d`: weight `w`, bias `b`. -/
  layerNorm (eps : Float) (rows d : Nat) (x w b : T) : m T
  /-- The erf GELU, entrywise. -/
  gelu (x : T) : m T
  /-- Attention over every token of each sequence (no mask), `nh` heads of width `hd`,
  scores times `1/√hd`. -/
  attentionBi (batch n nh hd : Nat) (q k v : T) : m T

variable [Monad m] [Ops m T] [EncOps m T]

/-- `x Wᵀ + b`, the weights named `nm.weight` and `nm.bias`: every encoder's linear layer. -/
def linearB (w : String → T) (nm : String) (rows o i : Nat) (x : T) : m T := do
  EncOps.bias rows o (← Ops.linear rows o i (w (nm ++ ".weight")) x) (w (nm ++ ".bias"))

/-- LayerNorm with the weights named `nm.weight` and `nm.bias`. -/
def layerNormB (eps : Float) (w : String → T) (nm : String) (rows d : Nat) (x : T) : m T :=
  EncOps.layerNorm eps rows d x (w (nm ++ ".weight")) (w (nm ++ ".bias"))

/-- BERT's masked-LM logits, `(batch · n) × vocab` (`Bert.mlmLogits`). -/
def forwardBert (c : Bert.Config) (w : String → T) (batch n : Nat) (ids : Array Nat) : m T := do
  let rows := batch * n
  let d := c.dModel
  let we ← Ops.embed d ids (w "bert.embeddings.word_embeddings.weight")
  let pe ← Ops.embed d ((Array.range rows).map (· % n)) (w "bert.embeddings.position_embeddings.weight")
  let te ← Ops.embed d (Array.replicate rows 0) (w "bert.embeddings.token_type_embeddings.weight")
  let mut x ← EncOps.layerNorm c.eps rows d (← Ops.add (← Ops.add we pe) te)
    (w "bert.embeddings.LayerNorm.weight") (w "bert.embeddings.LayerNorm.bias")
  for i in [0:c.nLayers] do
    let p := s!"bert.encoder.layer.{i}."
    let lin (nm : String) (o inp : Nat) (h : T) : m T := do
      linearB w (p ++ nm) rows o inp h
    let q ← lin "attention.self.query" d d x
    let k ← lin "attention.self.key" d d x
    let v ← lin "attention.self.value" d d x
    let a ← lin "attention.output.dense" d d (← EncOps.attentionBi batch n c.nHeads c.headDim q k v)
    x ← EncOps.layerNorm c.eps rows d (← Ops.add a x)
      (w (p ++ "attention.output.LayerNorm.weight")) (w (p ++ "attention.output.LayerNorm.bias"))
    let mm ← lin "output.dense" d c.ffn (← EncOps.gelu (← lin "intermediate.dense" c.ffn d x))
    x ← EncOps.layerNorm c.eps rows d (← Ops.add mm x)
      (w (p ++ "output.LayerNorm.weight")) (w (p ++ "output.LayerNorm.bias"))
  let t ← EncOps.bias rows d (← Ops.linear rows d d (w "cls.predictions.transform.dense.weight") x)
    (w "cls.predictions.transform.dense.bias")
  let t ← EncOps.layerNorm c.eps rows d (← EncOps.gelu t)
    (w "cls.predictions.transform.LayerNorm.weight") (w "cls.predictions.transform.LayerNorm.bias")
  EncOps.bias rows c.vocab (← Ops.linear rows c.vocab d (w "bert.embeddings.word_embeddings.weight") t)
    (w "cls.predictions.bias")

/-- `x + b` per row, on arrays. -/
def biasArr (rows o : Nat) (x b : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * o)
  for r in [0:rows] do
    for j in [0:o] do out := out.push (x[r * o + j]! + b[j]!)
  return out

instance referenceEnc : EncOps Id FloatArray where
  bias rows o x b := biasArr rows o x b
  layerNorm eps rows d x w b := Bert.layerNorm eps rows d x w b
  gelu x := Model.mapArr Bert.gelu x
  attentionBi batch n nh hd q k v := Bert.attention batch n nh hd q k v

end LMProof.Lower
