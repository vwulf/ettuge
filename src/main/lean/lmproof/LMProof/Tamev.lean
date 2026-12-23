import LMProof.Bert

/-!
# TAMEV-Micro: a tiny decision model

[TAMEV-Micro](https://huggingface.co/Tamkimd/tamev-micro-minilm) (Apache 2.0,
22.8M parameters) picks one of a list of options for a context: "which queue
handles this ticket", "is this urgent: yes / no", "rate it 1 to 5". The
options are an argument of each call, not classes baked into the weights.

It is a MiniLM-L6 encoder (a 6-layer, 384-wide BERT, the backbone of
sentence-transformers' all-MiniLM-L6-v2, fine-tuned) and a bilinear pointer
head, as the model's `modeling_tamev.py` computes it:

* the context (the state, a newline and the question) and each option are
  tokenized alone (uncased WordPiece, at most 128 and 48 tokens), encoded
  alone and mean-pooled over their tokens, giving `c` and `oᵢ` (384 wide);
* option `i` scores `(W_q c) · (W_k oᵢ) / √64`, with `W_q, W_k : 64 × 384`;
* the probabilities are `softmax(scores / T)` with the checkpoint's
  temperature `T` (1.66, at least 0.05);
* `predict_decision` then calibrates per option count `K`: each probability
  to the power `δ_K` from `config.json`, renormalised.

The encoder is `Bert.encode` with the checkpoint's `encoder.` weight names;
the head and the calibration are new.

**Order of the options, proved.** Each option is encoded and scored on its
own, and both normalisations divide by a sum, which ignores order. So
reordering the options by any permutation reorders the decision's
probabilities the same way (`decide_reorder`): the model cannot prefer an
option for where it sits in the list. It holds over any commutative semiring
with any score, exponential, inverse and calibration maps; the key lemmas are
BERT's `sumL_perm` and `layer_reorder` (axioms `propext`, `Classical.choice`, `Quot.sound`). On `Float` a sum depends on its
order, so there it is tested (`lmproof-tamev`).
-/

namespace LMProof.Tamev

open LMProof.Model
open LMProof.Bert (sumL sumL_perm layer layer_reorder reorder map_reorder)

/-! ## Option order, proved -/

section Proofs
variable {α : Type} [Lean.Grind.CommSemiring α]

/-- `xs` weighted by `f` and normalised: each `f x · inv (Σ f x)`. With
`f = exp ∘ (· / T)` and `inv x = 1/x` it is the softmax; with `f = (·^δ)` it
is TAMEV's calibration. -/
def normalize (f : α → α) (inv : α → α) (xs : List α) : List α :=
  xs.map fun x => f x * inv (sumL (xs.map f))

theorem normalize_eq_layer (f : α → α) (inv : α → α) (xs : List α) :
    normalize f inv xs = layer f (fun x c => f x * inv (sumL c)) xs := rfl

theorem length_normalize (f : α → α) (inv : α → α) (xs : List α) :
    (normalize f inv xs).length = xs.length := by simp [normalize]

/-- Normalising reordered scores gives the normalised scores reordered. -/
theorem normalize_reorder [Inhabited α] (f : α → α) (inv : α → α) (π : List Nat) (xs : List α)
    (hπ : π.Perm (List.range xs.length)) :
    normalize f inv (reorder π xs) = reorder π (normalize f inv xs) := by
  rw [normalize_eq_layer, normalize_eq_layer]
  exact layer_reorder f _ (fun x _ _ h => by rw [sumL_perm h]) π xs hπ

/-- A decision over options `opts`: each option's `score` (the context is
fixed inside it), the softmax (`e`, then normalise) and the calibration
(`cal`, then normalise). -/
def decide {O : Type} (score : O → α) (e inv cal : α → α) (opts : List O) : List α :=
  normalize cal inv (normalize e inv (opts.map score))

/-- **Option order does not matter**: the decision on options reordered by
any permutation `π` is the decision reordered by `π`. -/
theorem decide_reorder [Inhabited α] {O : Type} [Inhabited O] (score : O → α) (e inv cal : α → α)
    (π : List Nat) (opts : List O) (hπ : π.Perm (List.range opts.length)) :
    decide score e inv cal (reorder π opts) = reorder π (decide score e inv cal opts) := by
  unfold decide
  have hlt : ∀ i ∈ π, i < opts.length := fun i hi => by
    simpa using hπ.mem_iff.mp hi
  rw [map_reorder score π opts hlt]
  have h1 : π.Perm (List.range (opts.map score).length) := by simpa using hπ
  rw [normalize_reorder e inv π _ h1]
  have h2 : π.Perm (List.range (normalize e inv (opts.map score)).length) := by
    simpa [length_normalize] using hπ
  rw [normalize_reorder cal inv π _ h2]

/-- info: 'LMProof.Tamev.decide_reorder' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms decide_reorder

end Proofs

/-! ## The model -/

structure Config where
  bert : Bert.Config
  proj : Nat
  maxCtx : Nat
  maxOpt : Nat
  /-- `calibration_by_k`: the power `δ_K` for `K` options (none: no calibration). -/
  calib : List (Nat × Float)

/-- A Hugging Face BERT weight name as the TAMEV checkpoint names it. -/
def rename (nm : String) : String :=
  if nm.startsWith "bert." then "encoder." ++ (nm.drop 5).toString else nm

/-- Every weight the decision reads, with its shape: the encoder's (not the
masked-LM head's), both projections and the temperature. -/
def Config.specs (c : Config) : Array (String × List Nat) :=
  let d := c.bert.dModel
  ((c.bert.specs.filter fun (nm, _) => nm.startsWith "bert.").map fun (nm, s) => (rename nm, s)) ++
    #[("pointer_head.q_proj.weight", [c.proj, d]), ("pointer_head.k_proj.weight", [c.proj, d]),
      ("pointer_head.temperature", [])]

open Lean (Json)

/-- TAMEV's `config.json` (an encoder tier with mean pooling and the bilinear
head) and its backbone's BERT `config.json`. -/
def config (j : Json) (bert : Bert.Config) : Except String Config := do
  HfJson.expectType j "tamev"
  if HfJson.str? j "architecture_type" != some "encoder" then throw "only the encoder tiers"
  if (HfJson.str? j "pooling").getD "cls" != "mean" then throw "only mean pooling"
  if (HfJson.str? j "option_fusion").getD "bilinear" != "bilinear" then throw "only the bilinear head"
  if HfJson.flag j "normalize" false then throw "only the unnormalised head"
  let hidden ← HfJson.nat j "hidden_dim"
  if hidden != bert.dModel then throw "hidden_dim is not the backbone's width"
  let calib := match j.getObjVal? "calibration_by_k" >>= Json.getObj? with
    | .ok kvs => kvs.toList.filterMap fun (k, v) =>
        match k.toNat?, v.getNum? with
        | some n, .ok x => some (n, x.toFloat)
        | _, _ => none
    | .error _ => []
  return { bert, proj := ← HfJson.nat j "projection_dim", maxCtx := HfJson.natD j "max_state_len" 128,
           maxOpt := HfJson.natD j "max_opt_len" 48, calib }

def loadConfig (dir : System.FilePath) : IO Config := do
  let bert ← Bert.loadConfig (dir / "backbone-config.json")
  HfJson.load (config · bert) (dir / "config.json")

/-- The tokenizer's vocabulary, from `tokenizer.json` (`model.vocab`). -/
def loadVocab (path : System.FilePath) : IO Bert.Vocab := do
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  let m ← IO.ofExcept ((j.getObjValD "model").getObjVal? "vocab" >>= Json.getObj?)
  let mut ids : Std.HashMap String Nat := {}
  let mut toks := Array.replicate m.size ""
  for (t, v) in m.toList do
    let i ← IO.ofExcept v.getNat?
    ids := ids.insert t i
    toks := toks.set! i t
  return { ids, toks }

/-- `[CLS] … [SEP]` ids of `text`, cut to `max` tokens as Hugging Face
truncates (the text's tokens, then `[SEP]`). -/
def tokenize (v : Bert.Vocab) (max : Nat) (text : String) : Option (Array Nat) :=
  (v.encode text).map fun ids =>
    if ids.size ≤ max then ids else (ids.extract 0 (max - 1)).push (v.ids.getD "[SEP]" 102)

/-- The mean over the tokens of one text's last hidden states. -/
def pooled (c : Config) (w : String → FloatArray) (ids : Array Nat) : FloatArray := Id.run do
  let d := c.bert.dModel
  let n := ids.size
  let h := Bert.encode c.bert (w ∘ rename) 1 n ids
  let mut out := FloatArray.emptyWithCapacity d
  for j in [0:d] do
    let mut s := 0.0
    for r in [0:n] do s := s + h[r * d + j]!
    out := out.push (s / n.toFloat)
  return out

/-- `softmax(xs / t)`, the maximum subtracted first. -/
def softmaxT (t : Float) (xs : Array Float) : Array Float :=
  let ys := xs.map (· / t)
  let m := ys.foldl max (-1e300)
  let es := ys.map fun y => Float.exp (y - m)
  let z := es.foldl (· + ·) 0
  es.map (· / z)

/-- `predict_decision`'s calibration: `p^δ`, renormalised, with `p` at least
`1e-12`. -/
def calibrate (δ : Float) (ps : Array Float) : Array Float :=
  let qs := ps.map fun p => Float.pow (max p 1e-12) δ
  let z := qs.foldl (· + ·) 0
  qs.map (· / z)

structure Decision where
  ctx : FloatArray
  opts : Array FloatArray
  logits : Array Float
  probs : Array Float
  calibrated : Array Float

/-- The decision for a tokenized context and options. -/
def decideIds (c : Config) (w : String → FloatArray) (ctx : Array Nat) (opts : Array (Array Nat)) :
    Decision :=
  let d := c.bert.dModel
  let cv := pooled c w ctx
  let ovs := opts.map (pooled c w)
  let q := matNT 1 c.proj d cv (w "pointer_head.q_proj.weight")
  let wk := w "pointer_head.k_proj.weight"
  let scale := 1 / Float.sqrt c.proj.toFloat
  let logits := ovs.map fun o => Id.run do
    let k := matNT 1 c.proj d o wk
    let mut acc := 0.0
    for l in [0:c.proj] do acc := acc + q[l]! * k[l]!
    return acc * scale
  let t := max (w "pointer_head.temperature")[0]! 0.05
  let probs := softmaxT t logits
  let calibrated := match c.calib.lookup opts.size with
    | some δ => if δ == 1 then probs else calibrate δ probs
    | none => probs
  { ctx := cv, opts := ovs, logits, probs, calibrated }

/-- The decision for a state, a question (may be empty) and the options, as
`predict_decision` builds the context; `none` if a text is not ASCII. -/
def decideText (c : Config) (w : String → FloatArray) (v : Bert.Vocab) (state question : String)
    (options : Array String) : Option Decision := do
  let text := if question.isEmpty then state else (state ++ "\n" ++ question).trimAscii.toString
  let ctx ← tokenize v c.maxCtx text
  let opts ← options.mapM (tokenize v c.maxOpt)
  return decideIds c w ctx opts

/-- The index of the largest entry (the first on a tie). -/
def argmax (xs : Array Float) : Nat := Id.run do
  let mut best := 0
  for i in [0:xs.size] do
    if xs[i]! > xs[best]! then best := i
  return best

end LMProof.Tamev
