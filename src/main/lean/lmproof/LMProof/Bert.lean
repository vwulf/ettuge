import LMProof.Kernels
import LMProof.Hf
import Std.Data.HashMap

/-!
# BERT (Roadmap 6, A5)

A bidirectional encoder with a masked-LM head, as Hugging Face's
`BertForMaskedLM` computes it: word, position and token-type embeddings
summed and LayerNormed; each layer is multi-head attention over every token
(no causal mask) with biases, the output projection, a residual and
LayerNorm, then a GELU MLP (`erf` GELU), a residual and LayerNorm (post-LN);
the MLM head is a dense layer, GELU and LayerNorm, then the word embeddings
(tied) plus a bias. `wordpiece` is BERT's uncased tokenizer for ASCII text.

**Permutation equivariance, proved.** Without position embeddings nothing in
an encoder sees the order of its tokens: `attnLayer_reorder` proves that a
multi-head attention layer followed by any per-row map (output projection,
residuals, LayerNorm, MLP), on tokens reordered by any permutation, gives the
layer's output reordered the same way, over any commutative semiring
(`Lean.Grind.CommSemiring`), with any score map and normaliser. The key
lemma is that a sum ignores order (`sumL_perm`). `equivariant_encoder`
extends it to a per-row embedding followed by any stack of such layers. It is
the property Roadmap 6 names for A5; ProofFormer proves the single-head case
of its own block with Mathlib (`Block.run_perm`), and this is the core-Lean
multi-head version. On `Float` a sum depends on its order, so there the
property is tested (`lmproof-bert`: permuted outputs within 1e-15).

`erf` is not in Lean's core: `erf` here is the Maclaurin series for `|x| < 1.5`
and the continued fraction for `erfc` beyond, accurate to about 1e-16
(checked against PyTorch's `erf` in `lmproof-bert`).
-/

namespace LMProof.Bert

open LMProof.Model

/-! ## Permutation equivariance, proved -/

section Proofs
variable {α : Type} [Lean.Grind.CommSemiring α]

def sumL : List α → α
  | [] => 0
  | a :: as => a + sumL as

theorem sumL_perm {l l' : List α} (h : l.Perm l') : sumL l = sumL l' := by
  induction h with
  | nil => rfl
  | cons x _ ih => simp [sumL, ih]
  | swap x y l => simp [sumL]; grind
  | trans _ _ ih1 ih2 => rw [ih1, ih2]

/-- One output coordinate of attention of query `q` over key/value pairs `kvs`:
`(Σⱼ e(q, kⱼ) · vⱼ) · inv (Σⱼ e(q, kⱼ))`, for any score map `e` (`exp` of the
scaled dot product) and any `inv`. -/
def attnCoord {Q K V : Type} (e : Q → K → α) (val : V → α) (inv : α → α) (q : Q) (kvs : List (K × V)) : α :=
  sumL (kvs.map fun kv => e q kv.1 * val kv.2) * inv (sumL (kvs.map fun kv => e q kv.1))

theorem attnCoord_perm {Q K V : Type} (e : Q → K → α) (val : V → α) (inv : α → α) (q : Q)
    {kvs kvs' : List (K × V)} (h : kvs.Perm kvs') :
    attnCoord e val inv q kvs = attnCoord e val inv q kvs' := by
  unfold attnCoord
  rw [sumL_perm (h.map _), sumL_perm (h.map _)]

/-- A layer without positions: every row `x` becomes `F x ctx`, where `ctx` is
what all rows contribute (`kv` of each); `F` may use `ctx` only through a map
that ignores its order. -/
def layer {R C : Type} (kv : R → C) (F : R → List C → R) (xs : List R) : List R :=
  xs.map fun x => F x (xs.map kv)

/-- `xs` reordered by the index list `π`. -/
def reorder {R : Type} [Inhabited R] (π : List Nat) (xs : List R) : List R := π.map (xs[·]!)

theorem map_range_getElem {R : Type} [Inhabited R] (xs : List R) :
    (List.range xs.length).map (xs[·]!) = xs := by
  apply List.ext_getElem
  · simp
  · intro i h1 h2; simp [List.getElem?_eq_getElem h2]

theorem reorder_perm {R : Type} [Inhabited R] (π : List Nat) (xs : List R)
    (hπ : π.Perm (List.range xs.length)) : (reorder π xs).Perm xs := by
  have := hπ.map (xs[·]!)
  rw [map_range_getElem] at this
  exact this

/-- **Permutation equivariance**: if `F` sees the context only up to order, the
layer on reordered rows is the layer's output reordered the same way. -/
theorem layer_reorder {R C : Type} [Inhabited R] (kv : R → C) (F : R → List C → R)
    (hF : ∀ x {c c' : List C}, c.Perm c' → F x c = F x c')
    (π : List Nat) (xs : List R) (hπ : π.Perm (List.range xs.length)) :
    layer kv F (reorder π xs) = reorder π (layer kv F xs) := by
  unfold layer reorder
  rw [List.map_map]
  have hc : ((π.map (xs[·]!)).map kv).Perm (xs.map kv) := (reorder_perm π xs hπ).map kv
  apply List.ext_getElem
  · simp
  · intro i h1 h2
    simp only [List.getElem_map, Function.comp]
    have hi : π[i]'(by simpa using h1) < xs.length := by
      have := hπ.mem_iff.mp (List.getElem_mem (by simpa using h1))
      simpa using this
    rw [hF _ hc]
    simp [hi]


theorem map_reorder {R S : Type} [Inhabited R] [Inhabited S] (f : R → S) (π : List Nat) (xs : List R)
    (hπ : ∀ i ∈ π, i < xs.length) : (reorder π xs).map f = reorder π (xs.map f) := by
  unfold reorder
  rw [List.map_map]
  apply List.map_congr_left
  intro i hi
  simp [hπ i hi]

/-- Multi-head attention without positions, then any per-row map `post` (the
output projection, residual, LayerNorm and MLP of a BERT layer): row `x` asks
each head `h` with query `qOf h x`; every row offers key `kOf h x` and value
`vOf h x` (`dv` wide). -/
def attnLayer {R Q K : Type} [Inhabited K] (H dv : Nat) (qOf : Nat → R → Q) (kOf : Nat → R → K)
    (vOf : Nat → R → List α) (e : Q → K → α) (inv : α → α) (post : R → List (List α) → R)
    (xs : List R) : List R :=
  layer (fun x => (List.range H).map fun h => (kOf h x, vOf h x))
    (fun x ctx => post x ((List.range H).map fun h => (List.range dv).map fun c =>
      attnCoord e (fun v => v.getD c 0) inv (qOf h x) (ctx.map fun hs => hs[h]!))) xs

/-- **A BERT layer is permutation-equivariant**: with no position embeddings,
reordering the tokens reorders the layer's output the same way. -/
theorem attnLayer_reorder {R Q K : Type} [Inhabited R] [Inhabited K] (H dv : Nat) (qOf : Nat → R → Q)
    (kOf : Nat → R → K) (vOf : Nat → R → List α) (e : Q → K → α) (inv : α → α)
    (post : R → List (List α) → R) (π : List Nat) (xs : List R) (hπ : π.Perm (List.range xs.length)) :
    attnLayer H dv qOf kOf vOf e inv post (reorder π xs) =
      reorder π (attnLayer H dv qOf kOf vOf e inv post xs) := by
  unfold attnLayer
  apply layer_reorder _ _ _ π xs hπ
  intro x c c' hc
  congr 1
  apply List.map_congr_left; intro h _
  apply List.map_congr_left; intro d _
  exact attnCoord_perm _ _ _ _ (hc.map _)

/-- Equivariance survives composition, so a whole encoder of such layers (and
any per-row maps between them) is permutation-equivariant. -/
def Equivariant {R : Type} [Inhabited R] (f : List R → List R) : Prop :=
  ∀ (π : List Nat) (xs : List R), π.Perm (List.range xs.length) →
    f (reorder π xs) = reorder π (f xs) ∧ (f xs).length = xs.length

theorem Equivariant.comp {R : Type} [Inhabited R] {f g : List R → List R}
    (hf : Equivariant f) (hg : Equivariant g) : Equivariant (g ∘ f) := by
  intro π xs hπ
  obtain ⟨h1, l1⟩ := hf π xs hπ
  obtain ⟨h2, l2⟩ := hg π (f xs) (by rw [l1]; exact hπ)
  exact ⟨by simp only [Function.comp, h1, h2], by simp only [Function.comp, l2, l1]⟩

theorem equivariant_attnLayer {R Q K : Type} [Inhabited R] [Inhabited K] (H dv : Nat) (qOf : Nat → R → Q)
    (kOf : Nat → R → K) (vOf : Nat → R → List α) (e : Q → K → α) (inv : α → α)
    (post : R → List (List α) → R) : Equivariant (attnLayer H dv qOf kOf vOf e inv post) :=
  fun π xs hπ => ⟨attnLayer_reorder H dv qOf kOf vOf e inv post π xs hπ, by simp [attnLayer, layer]⟩

theorem equivariant_map {R : Type} [Inhabited R] (f : R → R) : Equivariant (List.map f) := by
  intro π xs hπ
  refine ⟨map_reorder f π xs (fun i hi => ?_), by simp⟩
  simpa using hπ.mem_iff.mp hi

theorem equivariant_foldl {R : Type} [Inhabited R] (layers : List (List R → List R))
    (h : ∀ f ∈ layers, Equivariant f) :
    ∀ g : List R → List R, Equivariant g → Equivariant (fun xs => layers.foldl (fun acc f => f acc) (g xs)) := by
  induction layers with
  | nil => intro g hg; simpa using hg
  | cons f fs ih =>
    intro g hg
    have := ih (fun g' hg' => h g' (by simp [hg'])) (f ∘ g) (Equivariant.comp hg (h f (by simp)))
    simpa [Function.comp] using this

/-- An encoder: a per-row embedding (no positions), then layers that are each
equivariant. -/
theorem equivariant_encoder {R : Type} [Inhabited R] (embed : R → R) (layers : List (List R → List R))
    (h : ∀ f ∈ layers, Equivariant f) :
    Equivariant (fun xs => layers.foldl (fun acc f => f acc) (xs.map embed)) :=
  equivariant_foldl layers h _ (equivariant_map embed)


end Proofs

/-- info: 'LMProof.Bert.equivariant_encoder' depends on axioms: [propext, Quot.sound] -/
#guard_msgs in #print axioms equivariant_encoder

/-! ## erf and GELU -/

/-- `erfc x` for `x ≥ 2` by the continued fraction
`erfc x = e^(−x²)/√π · 1/(x + 1/2/(x + 1/(x + 3/2/(x + …))))`, evaluated
backwards from 200 terms. -/
def erfcLarge (x : Float) : Float := Id.run do
  let mut t := x
  for i in [0:200] do
    let k := (200 - i).toFloat
    t := x + (k / 2) / t
  return Float.exp (-x * x) / (Float.sqrt 3.141592653589793 * t)

/-- The error function: the Maclaurin series `2/√π Σ (−1)ⁿ x²ⁿ⁺¹ / (n! (2n+1))`
for `|x| < 1.5`, `1 − erfc` from the continued fraction beyond (the split
that keeps both within about one ulp of PyTorch's `erf` on `[-8, 8]`). -/
def erf (x : Float) : Float := Id.run do
  let a := x.abs
  if a ≥ 1.5 then
    let v := 1 - erfcLarge a
    return if x < 0 then -v else v
  let mut term := x
  let mut s := x
  let x2 := x * x
  for n in [1:80] do
    term := -term * x2 / n.toFloat
    s := s + term / (2 * n + 1).toFloat
  return 2 / Float.sqrt 3.141592653589793 * s

/-- `x · Φ(x) = x/2 · (1 + erf(x/√2))`; for `x ≤ −1.5√2`, `1 + erf` is
`erfc(|x|/√2)` from the continued fraction (no cancellation). -/
def gelu (x : Float) : Float :=
  let z := x / Float.sqrt 2
  if z ≤ -1.5 then 0.5 * x * erfcLarge (-z) else 0.5 * x * (1 + erf z)

/-! ## The model -/

structure Config where
  vocab : Nat
  dModel : Nat
  nLayers : Nat
  nHeads : Nat
  ffn : Nat
  maxPos : Nat
  typeVocab : Nat
  eps : Float
  deriving Repr

def Config.headDim (c : Config) : Nat := c.dModel / c.nHeads

/-- LayerNorm of `rows` rows of width `d`: `(x − mean) / √(var + ε) · w + b`,
the biased variance. -/
def layerNorm (eps : Float) (rows d : Nat) (X W B : FloatArray) : FloatArray := Id.run do
  let mut y := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    let mut s := 0.0
    for c in [0:d] do s := s + X[r * d + c]!
    let mean := s / d.toFloat
    let mut v := 0.0
    for c in [0:d] do
      let t := X[r * d + c]! - mean
      v := v + t * t
    let k := 1 / Float.sqrt (v / d.toFloat + eps)
    for c in [0:d] do y := y.push ((X[r * d + c]! - mean) * k * W[c]! + B[c]!)
  return y

/-- `x Wᵀ + b`. -/
def dense (rows o i : Nat) (x W b : FloatArray) : FloatArray := Id.run do
  let y := matNT rows o i x W
  let mut out := FloatArray.emptyWithCapacity y.size
  for r in [0:rows] do
    for j in [0:o] do out := out.push (y[r * o + j]! + b[j]!)
  return out

def mapArr (f : Float → Float) (a : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity a.size
  for v in a do out := out.push (f v)
  return out

/-- Bidirectional multi-head attention over `batch` sequences of `n` tokens
(every token sees every token of its sequence): softmax of `q kᵀ/√hd`, `@ v`. -/
def attention (batch n H hd : Nat) (q k v : FloatArray) : FloatArray := Id.run do
  let w := H * hd
  let scale := 1 / Float.sqrt hd.toFloat
  let mut out := zeros (batch * n * w)
  for b in [0:batch] do
    for h in [0:H] do
      for i in [0:n] do
        let qi := (b * n + i) * w + h * hd
        let mut s := FloatArray.emptyWithCapacity n
        let mut mx := -1.0e300
        for j in [0:n] do
          let kj := (b * n + j) * w + h * hd
          let mut acc := 0.0
          for l in [0:hd] do acc := acc + q[qi + l]! * k[kj + l]!
          s := s.push (acc * scale)
          if acc * scale > mx then mx := acc * scale
        let mut z := 0.0
        let mut e := FloatArray.emptyWithCapacity n
        for j in [0:n] do
          let x := Float.exp (s[j]! - mx)
          e := e.push x
          z := z + x
        for j in [0:n] do
          let vj := (b * n + j) * w + h * hd
          for l in [0:hd] do out := out.set! (qi + l) (out[qi + l]! + e[j]! / z * v[vj + l]!)
  return out

/-- The encoder's last hidden states, `(batch · n) × d`, for `ids` (token type
0). With `positions := false` the position embeddings are left out, which is
the model the equivariance theorem is about. -/
def encode (c : Config) (w : String → FloatArray) (batch n : Nat) (ids : Array Nat)
    (positions := true) : FloatArray := Id.run do
  let rows := batch * n
  let d := c.dModel
  let we := embedRows d ids (w "bert.embeddings.word_embeddings.weight")
  let pe := w "bert.embeddings.position_embeddings.weight"
  let te := w "bert.embeddings.token_type_embeddings.weight"
  let mut x := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    for j in [0:d] do
      let p := if positions then pe[(r % n) * d + j]! else 0
      x := x.push (we[r * d + j]! + p + te[j]!)
  x := layerNorm c.eps rows d x (w "bert.embeddings.LayerNorm.weight") (w "bert.embeddings.LayerNorm.bias")
  for i in [0:c.nLayers] do
    let p := s!"bert.encoder.layer.{i}."
    let lin (nm : String) (o inp : Nat) (h : FloatArray) :=
      dense rows o inp h (w (p ++ nm ++ ".weight")) (w (p ++ nm ++ ".bias"))
    let q := lin "attention.self.query" d d x
    let k := lin "attention.self.key" d d x
    let v := lin "attention.self.value" d d x
    let a := lin "attention.output.dense" d d (attention batch n c.nHeads c.headDim q k v)
    x := layerNorm c.eps rows d (ProofFormer.AD.addArr a x)
      (w (p ++ "attention.output.LayerNorm.weight")) (w (p ++ "attention.output.LayerNorm.bias"))
    let m := lin "output.dense" d c.ffn (mapArr gelu (lin "intermediate.dense" c.ffn d x))
    x := layerNorm c.eps rows d (ProofFormer.AD.addArr m x)
      (w (p ++ "output.LayerNorm.weight")) (w (p ++ "output.LayerNorm.bias"))
  return x

/-- The masked-LM logits, `(batch · n) × vocab`. -/
def mlmLogits (c : Config) (w : String → FloatArray) (batch n : Nat) (ids : Array Nat)
    (positions := true) : FloatArray :=
  let rows := batch * n
  let d := c.dModel
  let x := encode c w batch n ids positions
  let t := dense rows d d x (w "cls.predictions.transform.dense.weight") (w "cls.predictions.transform.dense.bias")
  let t := layerNorm c.eps rows d (mapArr gelu t)
    (w "cls.predictions.transform.LayerNorm.weight") (w "cls.predictions.transform.LayerNorm.bias")
  dense rows c.vocab d t (w "bert.embeddings.word_embeddings.weight") (w "cls.predictions.bias")

/-- Every weight `mlmLogits` reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let d := c.dModel
  let mut out := #[("bert.embeddings.word_embeddings.weight", [c.vocab, d]),
    ("bert.embeddings.position_embeddings.weight", [c.maxPos, d]),
    ("bert.embeddings.token_type_embeddings.weight", [c.typeVocab, d]),
    ("bert.embeddings.LayerNorm.weight", [d]), ("bert.embeddings.LayerNorm.bias", [d])]
  for i in [0:c.nLayers] do
    let p := s!"bert.encoder.layer.{i}."
    for (nm, o, inp) in [("attention.self.query", d, d), ("attention.self.key", d, d),
        ("attention.self.value", d, d), ("attention.output.dense", d, d), ("intermediate.dense", c.ffn, d),
        ("output.dense", d, c.ffn)] do
      out := out ++ #[(p ++ nm ++ ".weight", [o, inp]), (p ++ nm ++ ".bias", [o])]
    for nm in ["attention.output.LayerNorm", "output.LayerNorm"] do
      out := out ++ #[(p ++ nm ++ ".weight", [d]), (p ++ nm ++ ".bias", [d])]
  return out ++ #[("cls.predictions.transform.dense.weight", [d, d]), ("cls.predictions.transform.dense.bias", [d]),
    ("cls.predictions.transform.LayerNorm.weight", [d]), ("cls.predictions.transform.LayerNorm.bias", [d]),
    ("cls.predictions.bias", [c.vocab])]

open Lean (Json)

/-- A BERT `config.json` (`model_type` `bert`, `gelu` activation, absolute
positions). -/
def config (j : Json) : Except String Config := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let str (k : String) : Option String := (j.getObjVal? k >>= Json.getStr?).toOption
  if str "model_type" != some "bert" then throw "expected model_type bert"
  if (str "hidden_act").getD "gelu" != "gelu" then throw "only the erf GELU is supported"
  if (str "position_embedding_type").getD "absolute" != "absolute" then throw "only absolute positions"
  let eps := ((j.getObjVal? "layer_norm_eps" >>= Json.getNum?).toOption.map (·.toFloat)).getD 1e-12
  let vocab ← nat "vocab_size"
  let dModel ← nat "hidden_size"
  let nLayers ← nat "num_hidden_layers"
  let nHeads ← nat "num_attention_heads"
  let ffn ← nat "intermediate_size"
  let maxPos ← nat "max_position_embeddings"
  let typeVocab := (nat "type_vocab_size").toOption.getD 2
  let c : Config := { vocab, dModel, nLayers, nHeads, ffn, maxPos, typeVocab, eps }
  if c.dModel % c.nHeads != 0 then throw "hidden_size is not a multiple of the heads"
  return c

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

/-! ## WordPiece -/

/-- An uncased WordPiece vocabulary (`vocab.txt`, one token per line). -/
structure Vocab where
  ids : Std.HashMap String Nat
  toks : Array String

def Vocab.load (path : System.FilePath) : IO Vocab := do
  let lines := (← IO.FS.readFile path).splitOn "\n" |>.filter (· ≠ "") |>.toArray
  let mut ids : Std.HashMap String Nat := {}
  for (t, i) in lines.zipIdx do ids := ids.insert t i
  return { ids, toks := lines }

def isPunct (ch : Char) : Bool :=
  let n := ch.toNat
  (33 ≤ n && n ≤ 47) || (58 ≤ n && n ≤ 64) || (91 ≤ n && n ≤ 96) || (123 ≤ n && n ≤ 126)

/-- One word's WordPiece ids: the longest prefix in the vocabulary, then the
longest `##`-continuation, and so on; `[UNK]` for the whole word if any step
finds none (or the word is over 100 characters). -/
def Vocab.word (v : Vocab) (w : String) : Array Nat := Id.run do
  let unk := v.ids.getD "[UNK]" 100
  let cs := w.toList.toArray
  if cs.size > 100 then return #[unk]
  let mut out := #[]
  let mut start := 0
  while start < cs.size do
    let mut stop := cs.size
    let mut found : Option Nat := none
    while stop > start && found.isNone do
      let piece := String.ofList (cs.extract start stop).toList
      let piece := if start > 0 then "##" ++ piece else piece
      match v.ids[piece]? with
      | some i => found := some i
      | none => stop := stop - 1
    match found with
    | some i => out := out.push i; start := stop
    | none => return #[unk]
  return out

/-- `[CLS] … [SEP]` ids of ASCII text, as Hugging Face's `BertTokenizer` with
`do_lower_case`: lowercase, split on whitespace, every punctuation character
its own word, then WordPiece; `[MASK]` is kept whole. `none` for text with a
non-ASCII or control character (the accent stripping and CJK splitting that
need Unicode tables are not written). -/
def Vocab.encode (v : Vocab) (text : String) : Option (Array Nat) := Id.run do
  if text.any fun ch => ch.toNat > 126 || (ch.toNat < 32 && ch != ' ' && ch != '\n' && ch != '\t') then
    return none
  let mut out := #[v.ids.getD "[CLS]" 101]
  for chunk in text.split (fun ch => ch == ' ' || ch == '\n' || ch == '\t') do
    let chunk := chunk.toString
    if chunk.isEmpty then continue
    -- `[MASK]` stays one token (it is a special token, not split on punctuation).
    let pieces := chunk.splitOn "[MASK]"
    for (piece, pi) in pieces.zipIdx do
      if pi > 0 then out := out.push (v.ids.getD "[MASK]" 103)
      let mut word := ""
      for ch in piece.toLower.toList do
        if isPunct ch then
          if !word.isEmpty then out := out ++ v.word word
          word := ""
          out := out ++ v.word ch.toString
        else word := word.push ch
      if !word.isEmpty then out := out ++ v.word word
  return some (out.push (v.ids.getD "[SEP]" 102))

end LMProof.Bert
