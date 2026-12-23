import LMProof.Vit

/-!
# CLIP (Roadmap 6, A7)

Two encoders and a contrastive loss, as Hugging Face's `CLIPModel` computes
them. The image tower is a ViT (patches by `Vit.Grid.patchify`, no patch
bias, a class embedding, positions, a LayerNorm before the encoder
(`pre_layrnorm`), pre-LN layers, the class token LayerNormed and projected
without bias). The text tower is a causal pre-LN encoder over token and
position embeddings; a caption's embedding is its state at the end-of-text
token (the largest id, as Hugging Face picks it for these configs), after the
final LayerNorm, projected without bias. Both embeddings are normalised; the
logits are `exp(logit_scale)` times their dot products, and the loss is the
mean of cross-entropy over the rows (each caption picks its picture) and over
the columns (each picture its caption).

**The loss is symmetric in the two encoders, proved.** `clipLoss_swap`: for
any dot product that commutes and any addition that commutes, the loss with
the towers' roles swapped (`sim dot T I` for `sim dot I T`) is the same. The
similarity matrix of the swapped towers is the transpose
(`sim_swap`), and transposing twice is the identity. On `Float` both hold
exactly (IEEE addition and multiplication commute), so `lmproof-clip` checks
the swap bit for bit.
-/

namespace LMProof.Clip

open LMProof.Model

/-! ## The loss is symmetric, proved -/

section Proofs

variable {V α : Type}

/-- The similarity matrix: entry `(i, j)` is `dot (xs i) (ys j)`. -/
def sim (dot : V → V → α) (xs ys : Nat → V) : Nat → Nat → α := fun i j => dot (xs i) (ys j)

def tr (S : Nat → Nat → α) : Nat → Nat → α := fun i j => S j i

/-- CLIP's loss for any row-wise cross-entropy `ce`: rows, then columns
(the halving is left to `ce`). -/
def clipLoss [Add α] (ce : (Nat → Nat → α) → α) (S : Nat → Nat → α) : α := ce S + ce (tr S)

theorem tr_tr (S : Nat → Nat → α) : tr (tr S) = S := rfl

theorem sim_swap (dot : V → V → α) (hdot : ∀ a b, dot a b = dot b a) (xs ys : Nat → V) :
    sim dot ys xs = tr (sim dot xs ys) := by
  funext i j
  simp [sim, tr, hdot]

theorem clipLoss_swap [Add α] (hadd : ∀ a b : α, a + b = b + a) (ce : (Nat → Nat → α) → α)
    (dot : V → V → α) (hdot : ∀ a b, dot a b = dot b a) (images texts : Nat → V) :
    clipLoss ce (sim dot images texts) = clipLoss ce (sim dot texts images) := by
  rw [sim_swap dot hdot texts images, clipLoss, clipLoss, tr_tr, hadd]

end Proofs

/-- info: 'LMProof.Clip.clipLoss_swap' depends on axioms: [propext, Quot.sound] -/
#guard_msgs in #print axioms clipLoss_swap

/-! ## The model -/

structure Tower where
  dModel : Nat
  nLayers : Nat
  nHeads : Nat
  ffn : Nat
  eps : Float
  /-- `gelu` (erf) or `quick_gelu` (`x · σ(1.702 x)`). -/
  quick : Bool
  deriving Repr

def Tower.headDim (t : Tower) : Nat := t.dModel / t.nHeads

structure Config where
  text : Tower
  vision : Tower
  vocab : Nat
  maxPos : Nat
  imageSize : Nat
  patch : Nat
  channels : Nat
  projDim : Nat
  mean : Array Float
  std : Array Float
  deriving Repr

def Config.grid (c : Config) : Vit.Grid :=
  { C := c.channels, Gh := c.imageSize / c.patch, Gw := c.imageSize / c.patch, p := c.patch }

def quickGelu (x : Float) : Float := x / (1 + Float.exp (-1.702 * x))

def act (t : Tower) : Float → Float := if t.quick then quickGelu else Bert.gelu

/-- The encoder layers of one tower: pre-LN, `layer_norm1`, attention
(`causal` or over every token), residual; `layer_norm2`, MLP, residual. -/
def layers (t : Tower) (w : String → FloatArray) (pre : String) (batch n : Nat) (causal : Bool)
    (x0 : FloatArray) : FloatArray := Id.run do
  let rows := batch * n
  let d := t.dModel
  let mut x := x0
  for i in [0:t.nLayers] do
    let p := s!"{pre}.encoder.layers.{i}."
    let lin (nm : String) (o inp : Nat) (h : FloatArray) :=
      Bert.dense rows o inp h (w (p ++ nm ++ ".weight")) (w (p ++ nm ++ ".bias"))
    let h := Bert.layerNorm t.eps rows d x (w (p ++ "layer_norm1.weight")) (w (p ++ "layer_norm1.bias"))
    let q := lin "self_attn.q_proj" d d h
    let k := lin "self_attn.k_proj" d d h
    let v := lin "self_attn.v_proj" d d h
    let a := if causal then (attentionRows batch n t.nHeads t.nHeads t.headDim q k v).1
      else Bert.attention batch n t.nHeads t.headDim q k v
    x := ProofFormer.AD.addArr (lin "self_attn.out_proj" d d a) x
    let h := Bert.layerNorm t.eps rows d x (w (p ++ "layer_norm2.weight")) (w (p ++ "layer_norm2.bias"))
    x := ProofFormer.AD.addArr (lin "mlp.fc2" d t.ffn (Bert.mapArr (act t) (lin "mlp.fc1" t.ffn d h))) x
  return x

/-- `x Wᵀ` (no bias). -/
def project (rows o i : Nat) (x W : FloatArray) : FloatArray := matNT rows o i x W

/-- Pixels in `[0, 255]`, `batch · C·H·W`, to the model's input: per channel,
`(v/255 − mean)/std`. -/
def normalize (c : Config) (batch : Nat) (u8 : FloatArray) : FloatArray := Id.run do
  let hw := c.imageSize * c.imageSize
  let mut out := FloatArray.emptyWithCapacity u8.size
  for i in [0:batch * c.channels * hw] do
    let ch := i / hw % c.channels
    out := out.push ((u8[i]! / 255 - c.mean[ch]!) / c.std[ch]!)
  return out

/-- The image tower's projected embeddings, `batch × projDim`. -/
def imageEmbeds (c : Config) (w : String → FloatArray) (batch : Nat) (pixels : FloatArray) : FloatArray := Id.run do
  let g := c.grid
  let t := c.vision
  let d := t.dModel
  let n := g.N + 1
  let px := g.C * g.H * g.W
  let cls := w "vision_model.embeddings.class_embedding"
  let pos := w "vision_model.embeddings.position_embedding.weight"
  let mut x := FloatArray.emptyWithCapacity (batch * n * d)
  for b in [0:batch] do
    let img : FloatArray := ⟨pixels.data.extract (b * px) ((b + 1) * px)⟩
    let toks := project g.N d g.F (Vit.patchifyArr g img) (w "vision_model.embeddings.patch_embedding.weight")
    for j in [0:d] do x := x.push (cls[j]! + pos[j]!)
    for r in [0:g.N] do
      for j in [0:d] do x := x.push (toks[r * d + j]! + pos[(r + 1) * d + j]!)
  let rows := batch * n
  x := Bert.layerNorm t.eps rows d x (w "vision_model.pre_layrnorm.weight") (w "vision_model.pre_layrnorm.bias")
  x := layers t w "vision_model" batch n false x
  let y := Bert.layerNorm t.eps batch d (Vit.clsRows n d batch x) (w "vision_model.post_layernorm.weight")
    (w "vision_model.post_layernorm.bias")
  return project batch c.projDim d y (w "visual_projection.weight")

/-- The position of the end-of-text token: the first largest id. -/
def eotPos (ids : Array Nat) : Nat := Id.run do
  let mut best := 0
  for i in [0:ids.size] do
    if ids[i]! > ids[best]! then best := i
  return best

/-- One caption's projected embedding, `projDim`. -/
def textEmbed (c : Config) (w : String → FloatArray) (ids : Array Nat) : FloatArray :=
  let t := c.text
  let d := t.dModel
  let n := ids.size
  let te := embedRows d ids (w "text_model.embeddings.token_embedding.weight")
  let pe := w "text_model.embeddings.position_embedding.weight"
  let x0 : FloatArray := ⟨(Array.range (n * d)).map fun i => te[i]! + pe[i]!⟩
  let x := layers t w "text_model" 1 n true x0
  let x := Bert.layerNorm t.eps n d x (w "text_model.final_layer_norm.weight") (w "text_model.final_layer_norm.bias")
  let e := eotPos ids
  project 1 c.projDim d ⟨x.data.extract (e * d) ((e + 1) * d)⟩ (w "text_projection.weight")

/-- Rows of `rows × d`, each divided by its length. -/
def normRows (rows d : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity x.size
  for r in [0:rows] do
    let mut s := 0.0
    for j in [0:d] do s := s + x[r * d + j]! * x[r * d + j]!
    let k := Float.sqrt s
    for j in [0:d] do out := out.push (x[r * d + j]! / k)
  return out

/-- Logits of `nt` captions against `ni` pictures, `nt × ni`:
`exp(logit_scale)` times the normalised embeddings' dot products. -/
def logitsPerText (scale : Float) (nt ni dim : Nat) (txt img : FloatArray) : FloatArray :=
  Bert.mapArr (· * Float.exp scale) (matNT nt ni dim (normRows nt dim txt) (normRows ni dim img))

/-- Mean cross-entropy of the rows of an `n × n` matrix against the diagonal. -/
def ceRows (n : Nat) (S : Nat → Nat → Float) : Float := Id.run do
  let mut total := 0.0
  for i in [0:n] do
    let mut mx := -1e300
    for j in [0:n] do mx := max mx (S i j)
    let mut z := 0.0
    for j in [0:n] do z := z + Float.exp (S i j - mx)
    total := total + (mx + Float.log z - S i i)
  return total / n.toFloat / 2

/-- CLIP's loss on `n` pairs: `clipLoss` with `ceRows`. -/
def loss (n : Nat) (S : FloatArray) : Float := clipLoss (ceRows n) (fun i j => S[i * n + j]!)

/-- Every weight the two towers read, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let tw (pre : String) (t : Tower) : Array (String × List Nat) := Id.run do
    let d := t.dModel
    let mut out := #[]
    for i in [0:t.nLayers] do
      let p := s!"{pre}.encoder.layers.{i}."
      for (nm, o, inp) in [("self_attn.q_proj", d, d), ("self_attn.k_proj", d, d), ("self_attn.v_proj", d, d),
          ("self_attn.out_proj", d, d), ("mlp.fc1", t.ffn, d), ("mlp.fc2", d, t.ffn)] do
        out := out ++ #[(p ++ nm ++ ".weight", [o, inp]), (p ++ nm ++ ".bias", [o])]
      for nm in ["layer_norm1", "layer_norm2"] do
        out := out ++ #[(p ++ nm ++ ".weight", [d]), (p ++ nm ++ ".bias", [d])]
    return out
  let dv := c.vision.dModel
  let dt := c.text.dModel
  return #[("logit_scale", []), ("text_model.embeddings.token_embedding.weight", [c.vocab, dt]),
      ("text_model.embeddings.position_embedding.weight", [c.maxPos, dt]),
      ("text_model.final_layer_norm.weight", [dt]), ("text_model.final_layer_norm.bias", [dt]),
      ("text_projection.weight", [c.projDim, dt]),
      ("vision_model.embeddings.class_embedding", [dv]),
      ("vision_model.embeddings.patch_embedding.weight", [dv, c.channels, c.patch, c.patch]),
      ("vision_model.embeddings.position_embedding.weight", [c.grid.N + 1, dv]),
      ("vision_model.pre_layrnorm.weight", [dv]), ("vision_model.pre_layrnorm.bias", [dv]),
      ("vision_model.post_layernorm.weight", [dv]), ("vision_model.post_layernorm.bias", [dv]),
      ("visual_projection.weight", [c.projDim, dv])]
    ++ tw "text_model" c.text ++ tw "vision_model" c.vision

open Lean (Json)

def tower (j : Json) (what : String) : Except String Tower := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{what}.{k}: " ++ ·)
  let actName := ((j.getObjVal? "hidden_act" >>= Json.getStr?).toOption).getD "quick_gelu"
  if actName != "gelu" && actName != "quick_gelu" then throw s!"{what}: activation {actName}"
  let eps := ((j.getObjVal? "layer_norm_eps" >>= Json.getNum?).toOption.map (·.toFloat)).getD 1e-5
  let dModel ← nat "hidden_size"
  let nLayers ← nat "num_hidden_layers"
  let nHeads ← nat "num_attention_heads"
  let ffn ← nat "intermediate_size"
  return { dModel, nLayers, nHeads, ffn, eps, quick := actName == "quick_gelu" }

/-- A CLIP `config.json` (`model_type` `clip`) and `preprocessor_config.json`
(the per-channel mean and std). -/
def config (j pre : Json) : Except String Config := do
  if (j.getObjVal? "model_type" >>= Json.getStr?).toOption != some "clip" then throw "expected model_type clip"
  let tj ← (j.getObjVal? "text_config").mapError ("text_config: " ++ ·)
  let vj ← (j.getObjVal? "vision_config").mapError ("vision_config: " ++ ·)
  let text ← tower tj "text_config"
  let vision ← tower vj "vision_config"
  let nat (o : Json) (k : String) : Except String Nat := (o.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let vocab ← nat tj "vocab_size"
  let maxPos ← nat tj "max_position_embeddings"
  let imageSize ← nat vj "image_size"
  let patch ← nat vj "patch_size"
  let channels := (nat vj "num_channels").toOption.getD 3
  let projDim ← nat j "projection_dim"
  let floats (k : String) : Except String (Array Float) := do
    let a ← (pre.getObjVal? k >>= Json.getArr?).mapError (s!"{k}: " ++ ·)
    a.mapM fun v => (v.getNum?).map (·.toFloat)
  let mean ← floats "image_mean"
  let std ← floats "image_std"
  return { text, vision, vocab, maxPos, imageSize, patch, channels, projDim, mean, std }

def loadConfig (dir : System.FilePath) : IO Config := do
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile (dir / "config.json")))
  let pre ← IO.ofExcept (Json.parse (← IO.FS.readFile (dir / "preprocessor_config.json")))
  match config j pre with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{dir}: {e}")

end LMProof.Clip
