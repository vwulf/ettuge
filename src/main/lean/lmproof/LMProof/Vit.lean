import LMProof.Bert

/-!
# Vision Transformer (Roadmap 6, A6)

ViT as Hugging Face's `ViTForImageClassification` computes it. The image,
`C × H × W` with `H = Gh·p` and `W = Gw·p`, is cut into `Gh·Gw` patches of
`p × p`; each patch, flattened in `(channel, row, column)` order, is a token
of `F = C·p·p` numbers. The patch embedding is one linear map of each token
(the `p × p`, stride `p` convolution, whose weight `[d, C, p, p]` is the same
numbers as a `d × F` matrix). A learned class token goes first, position
embeddings are added, and a pre-LN encoder follows: LayerNorm, attention over
every token, residual; LayerNorm, erf-GELU MLP, residual. The class token's
final state, LayerNormed, goes to the classifier. The encoder's pieces
(`layerNorm`, `dense`, `attention`, `gelu`) are `LMProof.Bert`'s.

**Patchify is a bijection onto tokens, proved.** `toPatch` sends a pixel's
index to its (token, feature) pair and `ofPatch` sends it back;
`ofPatch_toPatch` and `toPatch_ofPatch` prove each undoes the other, and
`toPatch_lt`, `ofPatch_lt` that they stay in range. On arrays,
`unpatchify_patchify` and `patchify_unpatchify` follow: cutting an image into
tokens loses nothing and makes nothing up. Core Lean, `Nat` division only.
-/

namespace LMProof.Vit

open LMProof.Model

/-! ## Patchify is a bijection, proved -/

section Proofs

theorem mix_lt {a b m n : Nat} (ha : a < m) (hb : b < n) : a * n + b < m * n := by
  have h1 : (a + 1) * n ≤ m * n := Nat.mul_le_mul_right n ha
  rw [Nat.succ_mul] at h1
  omega

theorem mix_div {a b n : Nat} (hb : b < n) : (a * n + b) / n = a := by
  have hn : 0 < n := by omega
  rw [Nat.add_comm, Nat.add_mul_div_right _ _ hn, Nat.div_eq_of_lt hb, Nat.zero_add]

theorem mix_mod {a b n : Nat} (hb : b < n) : (a * n + b) % n = b := by
  rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hb]

theorem div_mix (i n : Nat) : i / n * n + i % n = i := by
  have := Nat.div_add_mod i n
  rw [Nat.mul_comm] at this
  exact this

/-- An image of `C` channels, `Gh × Gw` patches of `p × p` pixels. -/
structure Grid where
  C : Nat
  Gh : Nat
  Gw : Nat
  p : Nat

namespace Grid

def H (g : Grid) : Nat := g.Gh * g.p
def W (g : Grid) : Nat := g.Gw * g.p
/-- Tokens. -/
def N (g : Grid) : Nat := g.Gh * g.Gw
/-- Numbers per token. -/
def F (g : Grid) : Nat := g.C * g.p * g.p

/-- Pixel `i = (c·H + y)·W + x` ↦ (token `(y/p)·Gw + x/p`, feature
`(c·p + y%p)·p + x%p`). -/
def toPatch (g : Grid) (i : Nat) : Nat × Nat :=
  let x := i % g.W
  let y := i / g.W % g.H
  let c := i / g.W / g.H
  ((y / g.p) * g.Gw + x / g.p, (c * g.p + y % g.p) * g.p + x % g.p)

/-- (token `t`, feature `f`) ↦ its pixel. -/
def ofPatch (g : Grid) (t f : Nat) : Nat :=
  let gy := t / g.Gw
  let gx := t % g.Gw
  let kx := f % g.p
  let ky := f / g.p % g.p
  let c := f / g.p / g.p
  (c * g.H + (gy * g.p + ky)) * g.W + (gx * g.p + kx)

variable (g : Grid) (hp : 0 < g.p) (hw : 0 < g.Gw)
include hp hw

theorem ofPatch_toPatch (i : Nat) : g.ofPatch (g.toPatch i).1 (g.toPatch i).2 = i := by
  simp only [toPatch, ofPatch]
  have hxp : i % g.W / g.p < g.Gw := by
    rw [Nat.div_lt_iff_lt_mul hp]; exact Nat.mod_lt _ (by simp [W]; exact Nat.mul_pos hw hp)
  have hm := Nat.mod_lt (i % g.W) hp
  have hym := Nat.mod_lt (i / g.W % g.H) hp
  rw [mix_div hxp, mix_mod hxp, mix_mod hm, mix_div hm, mix_mod hym, mix_div hym,
    div_mix, div_mix, div_mix, div_mix]

theorem toPatch_ofPatch (t f : Nat) (ht : t < g.N) : g.toPatch (g.ofPatch t f) = (t, f) := by
  have hgy : t / g.Gw < g.Gh := by rw [Nat.div_lt_iff_lt_mul hw]; simpa [N] using ht
  have hgx := Nat.mod_lt t hw
  have hkx := Nat.mod_lt f hp
  have hky := Nat.mod_lt (f / g.p) hp
  have hy : t / g.Gw * g.p + f / g.p % g.p < g.H := mix_lt hgy hky
  have hx : t % g.Gw * g.p + f % g.p < g.W := mix_lt hgx hkx
  simp only [toPatch, ofPatch]
  rw [mix_mod hx, mix_div hx, mix_mod hy, mix_div hy, mix_div hky, mix_mod hky, mix_div hkx, mix_mod hkx,
    div_mix, div_mix, div_mix]

theorem toPatch_lt (i : Nat) (hi : i < g.C * g.H * g.W) :
    (g.toPatch i).1 < g.N ∧ (g.toPatch i).2 < g.F := by
  have hW : 0 < g.W := by simp [W]; exact Nat.mul_pos hw hp
  have hH : 0 < g.H := by
    simp only [H]
    rcases Nat.eq_zero_or_pos g.Gh with h | h
    · simp [H, h] at hi
    · exact Nat.mul_pos h hp
  have hc : i / g.W / g.H < g.C := by
    rw [Nat.div_lt_iff_lt_mul hH, Nat.div_lt_iff_lt_mul hW]; exact hi
  have hy := Nat.mod_lt (i / g.W) hH
  have hx := Nat.mod_lt i hW
  have hyp : i / g.W % g.H / g.p < g.Gh := by rw [Nat.div_lt_iff_lt_mul hp]; exact hy
  have hxp : i % g.W / g.p < g.Gw := by rw [Nat.div_lt_iff_lt_mul hp]; exact hx
  simp only [toPatch, N, F]
  exact ⟨mix_lt hyp hxp, mix_lt (mix_lt hc (Nat.mod_lt _ hp)) (Nat.mod_lt _ hp)⟩

theorem ofPatch_lt (t f : Nat) (ht : t < g.N) (hf : f < g.F) : g.ofPatch t f < g.C * g.H * g.W := by
  have hgy : t / g.Gw < g.Gh := by rw [Nat.div_lt_iff_lt_mul hw]; simpa [N] using ht
  have hc : f / g.p / g.p < g.C := by
    rw [Nat.div_lt_iff_lt_mul hp, Nat.div_lt_iff_lt_mul hp]; simpa [F] using hf
  have hy : t / g.Gw * g.p + f / g.p % g.p < g.H := mix_lt hgy (Nat.mod_lt _ hp)
  have hx : t % g.Gw * g.p + f % g.p < g.W := mix_lt (Nat.mod_lt t hw) (Nat.mod_lt f hp)
  simp only [ofPatch]
  exact mix_lt (mix_lt hc hy) hx

omit hp hw

/-- The image's pixels as `N` tokens of `F` numbers each. -/
def patchify {α : Type} (d : α) (img : Array α) : Array α :=
  Array.ofFn (n := g.N * g.F) fun j => img.getD (g.ofPatch (j / g.F) (j % g.F)) d

/-- Tokens back to the image. -/
def unpatchify {α : Type} (d : α) (toks : Array α) : Array α :=
  Array.ofFn (n := g.C * g.H * g.W) fun i => toks.getD ((g.toPatch i).1 * g.F + (g.toPatch i).2) d

include hp hw

theorem unpatchify_patchify {α : Type} (d : α) (img : Array α) (h : img.size = g.C * g.H * g.W) :
    g.unpatchify d (g.patchify d img) = img := by
  apply Array.ext
  · simp [unpatchify, h]
  · intro i h1 h2
    have hi : i < g.C * g.H * g.W := by simpa [unpatchify] using h1
    obtain ⟨ht, hf⟩ := g.toPatch_lt hp hw i hi
    have hj : (g.toPatch i).1 * g.F + (g.toPatch i).2 < g.N * g.F := mix_lt ht hf
    simp only [unpatchify, patchify, Array.getElem_ofFn, Array.getD_eq_getD_getElem?,
      Array.getElem?_ofFn, hj, ↓reduceDIte, Option.getD_some]
    rw [mix_div hf, mix_mod hf, g.ofPatch_toPatch hp hw, Array.getElem?_eq_getElem h2, Option.getD_some]

theorem patchify_unpatchify {α : Type} (d : α) (toks : Array α) (h : toks.size = g.N * g.F) :
    g.patchify d (g.unpatchify d toks) = toks := by
  apply Array.ext
  · simp [patchify, h]
  · intro j h1 h2
    have hj : j < g.N * g.F := by simpa [patchify] using h1
    have hF : 0 < g.F := by
      rcases Nat.eq_zero_or_pos g.F with e | e
      · simp [e] at hj
      · exact e
    have ht : j / g.F < g.N := by rw [Nat.div_lt_iff_lt_mul hF]; exact hj
    have hf := Nat.mod_lt j hF
    have hi := g.ofPatch_lt hp hw _ _ ht hf
    simp only [unpatchify, patchify, Array.getElem_ofFn, Array.getD_eq_getD_getElem?,
      Array.getElem?_ofFn, hi, ↓reduceDIte, Option.getD_some]
    rw [g.toPatch_ofPatch hp hw _ _ ht, div_mix, Array.getElem?_eq_getElem h2, Option.getD_some]

end Grid

/-- info: 'LMProof.Vit.Grid.unpatchify_patchify' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Grid.unpatchify_patchify
/-- info: 'LMProof.Vit.Grid.patchify_unpatchify' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Grid.patchify_unpatchify

end Proofs

/-! ## The model -/

structure Config where
  imageSize : Nat
  patch : Nat
  channels : Nat
  dModel : Nat
  nLayers : Nat
  nHeads : Nat
  ffn : Nat
  eps : Float
  labels : Array String
  deriving Repr

def Config.grid (c : Config) : Grid :=
  { C := c.channels, Gh := c.imageSize / c.patch, Gw := c.imageSize / c.patch, p := c.patch }

def Config.headDim (c : Config) : Nat := c.dModel / c.nHeads

/-- Tokens per image: the class token and the patches. -/
def Config.seqLen (c : Config) : Nat := c.grid.N + 1

/-- An image's `C·H·W` pixels as `N × F` tokens (`Grid.patchify`). -/
def patchifyArr (g : Grid) (img : FloatArray) : FloatArray := ⟨g.patchify 0 img.data⟩

/-- Pixels in `[0, 255]` to the model's input: `(v/255 − 0.5)/0.5`. -/
def normalize (u8 : FloatArray) : FloatArray := Bert.mapArr (fun v => (v / 255 - 0.5) / 0.5) u8

/-- The embeddings of `batch` images (`pixels`, `batch · C·H·W`, normalised):
`(batch · n) × d` with `n = N + 1`: the class token, then each patch's
linear embedding, plus the position embeddings. -/
def embed (c : Config) (w : String → FloatArray) (batch : Nat) (pixels : FloatArray) : FloatArray := Id.run do
  let g := c.grid
  let d := c.dModel
  let px := g.C * g.H * g.W
  let cls := w "vit.embeddings.cls_token"
  let pos := w "vit.embeddings.position_embeddings"
  let mut x := FloatArray.emptyWithCapacity (batch * c.seqLen * d)
  for b in [0:batch] do
    let img : FloatArray := ⟨(pixels.data.extract (b * px) ((b + 1) * px))⟩
    let toks := Bert.dense g.N d g.F (patchifyArr g img) (w "vit.embeddings.patch_embeddings.projection.weight")
      (w "vit.embeddings.patch_embeddings.projection.bias")
    for j in [0:d] do x := x.push (cls[j]! + pos[j]!)
    for t in [0:g.N] do
      for j in [0:d] do x := x.push (toks[t * d + j]! + pos[(t + 1) * d + j]!)
  return x

/-- The encoder's output, LayerNormed (`vit.layernorm`), `(batch · n) × d`. -/
def encode (c : Config) (w : String → FloatArray) (batch : Nat) (pixels : FloatArray) : FloatArray := Id.run do
  let n := c.seqLen
  let rows := batch * n
  let d := c.dModel
  let mut x := embed c w batch pixels
  for i in [0:c.nLayers] do
    let p := s!"vit.encoder.layer.{i}."
    let lin (nm : String) (o inp : Nat) (h : FloatArray) :=
      Bert.dense rows o inp h (w (p ++ nm ++ ".weight")) (w (p ++ nm ++ ".bias"))
    let h := Bert.layerNorm c.eps rows d x (w (p ++ "layernorm_before.weight")) (w (p ++ "layernorm_before.bias"))
    let q := lin "attention.attention.query" d d h
    let k := lin "attention.attention.key" d d h
    let v := lin "attention.attention.value" d d h
    x := ProofFormer.AD.addArr (lin "attention.output.dense" d d (Bert.attention batch n c.nHeads c.headDim q k v)) x
    let h := Bert.layerNorm c.eps rows d x (w (p ++ "layernorm_after.weight")) (w (p ++ "layernorm_after.bias"))
    x := ProofFormer.AD.addArr (lin "output.dense" d c.ffn (Bert.mapArr Bert.gelu (lin "intermediate.dense" c.ffn d h))) x
  return Bert.layerNorm c.eps rows d x (w "vit.layernorm.weight") (w "vit.layernorm.bias")

/-- The class token's rows of `(batch · n) × d`. -/
def clsRows (n d batch : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (batch * d)
  for b in [0:batch] do
    for j in [0:d] do out := out.push x[b * n * d + j]!
  return out

/-- The classifier's logits, `batch × labels`. -/
def logits (c : Config) (w : String → FloatArray) (batch : Nat) (pixels : FloatArray) : FloatArray :=
  let x := clsRows c.seqLen c.dModel batch (encode c w batch pixels)
  Bert.dense batch c.labels.size c.dModel x (w "classifier.weight") (w "classifier.bias")

/-- Every weight `logits` reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let d := c.dModel
  let mut out := #[("vit.embeddings.cls_token", [1, 1, d]), ("vit.embeddings.position_embeddings", [1, c.seqLen, d]),
    ("vit.embeddings.patch_embeddings.projection.weight", [d, c.channels, c.patch, c.patch]),
    ("vit.embeddings.patch_embeddings.projection.bias", [d])]
  for i in [0:c.nLayers] do
    let p := s!"vit.encoder.layer.{i}."
    for (nm, o, inp) in [("attention.attention.query", d, d), ("attention.attention.key", d, d),
        ("attention.attention.value", d, d), ("attention.output.dense", d, d), ("intermediate.dense", c.ffn, d),
        ("output.dense", d, c.ffn)] do
      out := out ++ #[(p ++ nm ++ ".weight", [o, inp]), (p ++ nm ++ ".bias", [o])]
    for nm in ["layernorm_before", "layernorm_after"] do
      out := out ++ #[(p ++ nm ++ ".weight", [d]), (p ++ nm ++ ".bias", [d])]
  return out ++ #[("vit.layernorm.weight", [d]), ("vit.layernorm.bias", [d]),
    ("classifier.weight", [c.labels.size, d]), ("classifier.bias", [c.labels.size])]

open Lean (Json)

/-- A ViT `config.json` (`model_type` `vit`, `gelu`, biases on q/k/v), with
its `id2label` names. -/
def config (j : Json) : Except String Config := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let str (k : String) : Option String := (j.getObjVal? k >>= Json.getStr?).toOption
  if str "model_type" != some "vit" then throw "expected model_type vit"
  if (str "hidden_act").getD "gelu" != "gelu" then throw "only the erf GELU is supported"
  let eps := ((j.getObjVal? "layer_norm_eps" >>= Json.getNum?).toOption.map (·.toFloat)).getD 1e-12
  let imageSize ← nat "image_size"
  let patch ← nat "patch_size"
  let channels := (nat "num_channels").toOption.getD 3
  let dModel ← nat "hidden_size"
  let nLayers ← nat "num_hidden_layers"
  let nHeads ← nat "num_attention_heads"
  let ffn ← nat "intermediate_size"
  let id2 ← (j.getObjVal? "id2label").mapError ("id2label: " ++ ·)
  let some m := (id2.getObj?).toOption | throw "id2label: not an object"
  let mut labels := Array.replicate m.size ""
  for (k, v) in m.toArray do
    let some i := k.toNat? | throw s!"id2label: key {k}"
    if i ≥ labels.size then throw s!"id2label: {i} out of range"
    labels := labels.set! i ((v.getStr?).toOption.getD "")
  let c : Config := { imageSize, patch, channels, dModel, nLayers, nHeads, ffn, eps, labels }
  if c.dModel % c.nHeads != 0 then throw "hidden_size is not a multiple of the heads"
  if c.imageSize % c.patch != 0 then throw "image_size is not a multiple of patch_size"
  return c

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.Vit
