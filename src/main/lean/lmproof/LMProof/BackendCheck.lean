import LMProof.Check
import LMProof.Eval
import LMProof.Safetensors
import LMProof.Moe
import LMProof.Mla
import LMProof.Bert
import LMProof.Vit
import LMProof.Clip
import LMProof.Mamba
import LMProof.Qwen35
import LMProof.Dit
import LMProof.Fno
import LMProof.Egnn
import LMProof.Evoformer
import Std.Data.HashMap
import Std.Data.HashSet

/-!
# Helpers for checking a backend against lmproof's kernels

Shared by the executables that run `LMProof.Lower` on another framework
(`lmproof-torch-check`, `lmproof-jax-check`): small random models, a relative
difference, and the ARC-Easy eval over any batched forward pass, scored against
PyTorch's recorded log-likelihoods.
-/

namespace LMProof.BackendCheck

open LMProof.Model LMProof.Check

/-- The largest entrywise difference, relative to the largest entry of `b`. -/
def relDiff (a b : FloatArray) : Float := Id.run do
  let mut d : Float := 0
  let mut m : Float := 1e-300
  for i in [0:b.size] do
    d := max d (Float.abs (a[i]! - b[i]!))
    m := max m (Float.abs b[i]!)
  return if a.size == b.size then d / m else 1e300

/-- A small model: `nKv` key/value heads for 4 query heads. -/
def tiny (nKv : Nat) (tied : Bool) : Config :=
  { vocab := 37, dModel := 16, nLayers := 2, nHeads := 4, nKv, headDim := 4, ffn := 24,
    ropeTheta := 10000, eps := 1e-5, tied }

/-- Random parameters, norm weights near 1 so norms matter. -/
def randParams (c : Config) (seed : Nat) : Params := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 13⟩
  let mut out := #[]
  for (p, (_, shape)) in c.params.zip c.specs do
    let mut a := FloatArray.emptyWithCapacity (numel shape)
    for _ in [0:numel shape] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if p.isNorm then 0.5 + u else 0.6 * (2 * u - 1))
    out := out.push a
  return out

/-- A small Mixtral: `experts` experts of width 24, top `k`, on `tiny nKv`, with
random weights by Hugging Face name (norms near 1, routers wide enough that
rows prefer different experts). -/
def tinyMoe (nKv experts k seed : Nat) : Moe.Config × Std.HashMap String FloatArray := Id.run do
  let c : Moe.Config := { base := tiny nKv false, experts, topK := k, auxCoef := 0.02 }
  let mut g : Rng := ⟨seed.toUInt64 * 104729 + 7⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let norm := name.endsWith "norm.weight"
    let s := if (name.splitOn "gate.weight").length > 1 then 2.0 else 0.6
    let mut a := FloatArray.emptyWithCapacity (numel shape)
    for _ in [0:numel shape] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then 0.5 + u else s * (2 * u - 1))
    w := w.insert name a
  return (c, w)

/-- A small random DeepSeek-style MLA config (A4): one or two to three heads, with
and without a query rank, YaRN and interleaved RoPE; a dense layer, then MoE. -/
def tinyMla (seed : Nat) : Mla.Config :=
  { vocab := 37, dModel := 12, nLayers := 2, nHeads := 1 + seed % 3,
    qLora := if seed % 2 == 0 then some 6 else none, kvLora := 5 + seed % 3, nope := 4, rope := 4,
    vDim := 3 + seed % 2, ffn := 20, eps := 1e-6, ropeTheta := 10000,
    yarn := if seed % 3 == 0 then none else some { factor := 40, mscale := 1, mscaleAllDim := 1, origMax := 64 },
    interleave := seed % 2 == 1, firstDense := 1, experts := 8, topK := 3, nGroup := 4, topKGroup := 2,
    moeFfn := 6, nShared := 1, routedScale := 2.5, normTopK := true }

def randMlaWeights (c : Mla.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 3⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let norm := name.endsWith "norm.weight"
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then 0.5 + u else if name.endsWith "bias" then 0.2 * (2 * u - 1) else 0.7 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's MLA decoder (A4) on random models: the worst relative
difference of its logits and router logits from `Mla.logits`. `fwd c w batch n ids`
runs the backend on weights `w` by name. -/
def mlaRandom (fwd : Mla.Config → Std.HashMap String FloatArray → Nat → Nat → Array Nat →
    IO (FloatArray × Array FloatArray)) (seeds : Nat := 6) : IO Float := do
  let mut worst := 0.0
  for seed in [0:seeds] do
    let c := tinyMla seed
    let w := randMlaWeights c seed
    let ids := randTokens seed 14 c.vocab
    let (ref, refR) := Mla.logits c (fun nm => w.getD nm .empty) 2 7 ids
    let (l, rs) ← fwd c w 2 7 ids
    worst := max worst (relDiff l ref)
    for (r, want) in rs.zip refR do worst := max worst (relDiff r want)
  return worst

/-- The tiny DeepSeek-V3.1 (`../lmproof/.lake/tinydeepseek`) on a backend against
PyTorch's float64 run (`../lmproof/test/tinydeepseek.safetensors`): router
logits and logits at the recorded entries, relative; the worst log-sum-exp
difference; and whether `greedy` tokens decoded with it match. `none` when the
checkpoint is not fetched. -/
def tinyDeepseek (dir : String) (fwd : Mla.Config → Std.HashMap String FloatArray → Nat → Nat → Array Nat →
    IO (FloatArray × Array FloatArray)) (greedy : Nat := 12) : IO (Option (Float × Float × Float × Bool)) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/tinydeepseek/model.safetensors") then return none
  let c ← Mla.loadConfig s!"{dir}/.lake/tinydeepseek/config.json"
  let file ← Safetensors.load s!"{dir}/.lake/tinydeepseek/model.safetensors"
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, _) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"tiny DeepSeek: missing {nm}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/tinydeepseek.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let ids := (get "ids").data.map (·.toUInt64.toNat)
  let (l, rs) ← fwd c w 1 ids.size ids
  let rl := relDiff (rs.getD 0 .empty) (get "router_logits")
  let cols := (get "cols").data.map (·.toUInt64.toNat)
  let want := get "logits"
  let lse := get "lse"
  let mut worstL := 0.0
  let mut scale := 1e-300
  let mut worstLse := 0.0
  for r in [0:ids.size] do
    for (col, j) in cols.zipIdx do
      worstL := max worstL (l[r * c.vocab + col]! - want[r * cols.size + j]!).abs
      scale := max scale want[r * cols.size + j]!.abs
    let mut mx := -1e300
    for v in [0:c.vocab] do mx := max mx l[r * c.vocab + v]!
    let mut z := 0.0
    for v in [0:c.vocab] do z := z + Float.exp (l[r * c.vocab + v]! - mx)
    worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
  let recorded := (get "greedy").data.map (·.toUInt64.toNat)
  let target := recorded.extract 0 (min recorded.size (ids.size + greedy))
  let mut seq := ids
  while seq.size < target.size do
    let (l, _) ← fwd c w 1 seq.size seq
    let r := seq.size - 1
    let mut best := 0
    for v in [0:c.vocab] do
      if l[r * c.vocab + v]! > l[r * c.vocab + best]! then best := v
    seq := seq.push best
  return some (rl, worstL / scale, worstLse, seq == target)

/-- A small random BERT (A5): 2 layers, 1 to 3 heads. -/
def tinyBert (seed : Nat) : Bert.Config :=
  let H := 1 + seed % 3
  { vocab := 41, dModel := 4 * H, nLayers := 2, nHeads := H, ffn := 20, maxPos := 16, typeVocab := 2, eps := 1e-12 }

def randBertWeights (c : Bert.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 6151 + 11⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let ln := (name.splitOn "LayerNorm.weight").length > 1
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if ln then 0.5 + u else 0.8 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's BERT on random models: the worst relative difference of its
masked-LM logits from `Bert.mlmLogits`. -/
def bertRandom (fwd : Bert.Config → Std.HashMap String FloatArray → Nat → Nat → Array Nat → IO FloatArray)
    (seeds : Nat := 6) : IO Float := do
  let mut worst := 0.0
  for seed in [0:seeds] do
    let c := tinyBert seed
    let w := randBertWeights c seed
    let ids := randTokens seed 14 c.vocab
    let ref := Bert.mlmLogits c (fun nm => w.getD nm .empty) 2 7 ids
    worst := max worst (relDiff (← fwd c w 2 7 ids) ref)
  return worst

/-- BERT-Tiny (`dir/.lake/berttiny`) on a backend against PyTorch's float64 run
(`dir/test/berttiny.safetensors`): the logits at the recorded entries
(relative), the worst log-sum-exp difference, and whether the top 5 at
`[MASK]` match. `none` when the checkpoint is not fetched. -/
def bertTiny (dir : String) (fwd : Bert.Config → Std.HashMap String FloatArray → Nat → Nat → Array Nat →
    IO FloatArray) : IO (Option (Float × Float × Bool)) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/berttiny/model.safetensors") then return none
  let c ← Bert.loadConfig s!"{dir}/.lake/berttiny/config.json"
  let file ← Safetensors.load s!"{dir}/.lake/berttiny/model.safetensors"
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, _) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"BERT-Tiny: missing {nm}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/berttiny.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let ids := (get "ids").data.map (·.toUInt64.toNat)
  let n := ids.size
  let l ← fwd c w 1 n ids
  let cols := (get "cols").data.map (·.toUInt64.toNat)
  let want := get "logits"
  let lse := get "lse"
  let mut worstL := 0.0
  let mut scale := 1e-300
  let mut worstLse := 0.0
  for r in [0:n] do
    for (col, j) in cols.zipIdx do
      worstL := max worstL (l[r * c.vocab + col]! - want[r * cols.size + j]!).abs
      scale := max scale want[r * cols.size + j]!.abs
    let mut mx := -1e300
    for t in [0:c.vocab] do mx := max mx l[r * c.vocab + t]!
    let mut z := 0.0
    for t in [0:c.vocab] do z := z + Float.exp (l[r * c.vocab + t]! - mx)
    worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
  let mpos := (ids.findIdx? (· == 103)).getD 0
  let top := (Moe.topK ((Array.range c.vocab).map fun t => l[mpos * c.vocab + t]!) 5).map (·.1)
  return some (worstL / scale, worstLse, top.toArray == (get "top5").data.map (·.toUInt64.toNat))

/-- A small random ViT (A6): 8 × 8 images, patches of 2 or 4, 1 or 3 channels, 1 to 3 heads. -/
def tinyVit (seed : Nat) : Vit.Config :=
  let H := 1 + seed % 3
  { imageSize := 8, patch := if seed % 2 == 0 then 4 else 2, channels := if seed % 4 < 2 then 3 else 1,
    dModel := 4 * H, nLayers := 2, nHeads := H, ffn := 20, eps := 1e-12,
    labels := (Array.range 7).map toString }

def randVitWeights (c : Vit.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 5⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let ln := (name.splitOn "layernorm").length > 1 && (name.splitOn ".weight").length > 1
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if ln then 0.5 + u else 0.8 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's ViT on random models, two images each: the worst relative
difference of its logits from `Vit.logits`. The pixels are `C·H·W` per image,
the same numbers as the `(batch·C·H·Gw) × p` matrix `Lower.forwardVit` reads. -/
def vitRandom (fwd : Vit.Config → Std.HashMap String FloatArray → Nat → FloatArray → IO FloatArray)
    (seeds : Nat := 6) : IO Float := do
  let mut worst := 0.0
  for seed in [0:seeds] do
    let c := tinyVit seed
    let w := randVitWeights c seed
    let g := c.grid
    let mut r : Rng := ⟨seed.toUInt64 + 31⟩
    let mut px := FloatArray.emptyWithCapacity (2 * g.C * g.H * g.W)
    for _ in [0:2 * g.C * g.H * g.W] do
      let (u, r') := r.uniform
      r := r'
      px := px.push (2 * u - 1)
    let ref := Vit.logits c (fun nm => w.getD nm .empty) 2 px
    worst := max worst (relDiff (← fwd c w 2 px) ref)
  return worst

/-- ViT-Tiny (`dir/.lake/vittiny`) on a backend against PyTorch's float64 run
(`dir/test/vittiny.safetensors`): the logits (relative) and whether the top 5
match. `none` when the checkpoint is not fetched. -/
def vitTiny (dir : String) (fwd : Vit.Config → Std.HashMap String FloatArray → Nat → FloatArray → IO FloatArray) :
    IO (Option (Float × Bool)) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/vittiny/model.safetensors") then return none
  let c ← Vit.loadConfig s!"{dir}/.lake/vittiny/config.json"
  let file ← Safetensors.load s!"{dir}/.lake/vittiny/model.safetensors"
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, _) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"ViT-Tiny: missing {nm}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/vittiny.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let l ← fwd c w 1 (Vit.normalize (get "pixels"))
  let top := (Moe.topK l.data 5).map (·.1)
  return some (relDiff l (get "logits"), top.toArray == (get "top5").data.map (·.toUInt64.toNat))

/-- A backend's CLIP towers: image embeddings of `batch` pictures, text
embeddings of `nt` captions of `n` tokens. -/
abbrev ClipFwd := Clip.Config → Std.HashMap String FloatArray → Nat → FloatArray → Nat → Nat → Array Nat →
  IO (FloatArray × FloatArray)

/-- A small random CLIP (A7): 8 × 8 pictures, patches of 2 or 4, towers 1 to 3 heads wide. -/
def tinyClip (seed : Nat) : Clip.Config :=
  let hv := 1 + seed % 3
  let ht := 1 + (seed + 1) % 3
  { vision := { dModel := 4 * hv, nLayers := 2, nHeads := hv, ffn := 16, eps := 1e-5, quick := false },
    text := { dModel := 4 * ht, nLayers := 2, nHeads := ht, ffn := 12, eps := 1e-5, quick := false },
    vocab := 30, maxPos := 9, imageSize := 8, patch := if seed % 2 == 0 then 4 else 2, channels := 3,
    projDim := 5, mean := #[0.4, 0.5, 0.6], std := #[0.2, 0.3, 0.25] }

def randClipWeights (c : Clip.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 104729 + 3⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let ln := ((name.splitOn "norm").length > 1) && (name.splitOn ".weight").length > 1
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if ln then 0.5 + u else 0.8 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's CLIP towers on random models (two pictures, three captions of
seven tokens): the worst relative differences of the image and text
embeddings from `Clip.imageEmbeds` and `Clip.textEmbed`. -/
def clipRandom (fwd : ClipFwd) (seeds : Nat := 6) : IO (Float × Float) := do
  let mut worstI := 0.0
  let mut worstT := 0.0
  for seed in [0:seeds] do
    let c := tinyClip seed
    let w := randClipWeights c seed
    let g := c.grid
    let mut r : Rng := ⟨seed.toUInt64 + 17⟩
    let mut px := FloatArray.emptyWithCapacity (2 * g.C * g.H * g.W)
    for _ in [0:2 * g.C * g.H * g.W] do
      let (u, r') := r.uniform
      r := r'
      px := px.push (2 * u - 1)
    let ids := randTokens seed 21 c.vocab
    let wf := fun nm => w.getD nm .empty
    let refI := Clip.imageEmbeds c wf 2 px
    let mut refT := FloatArray.empty
    for b in [0:3] do refT := ⟨refT.data ++ (Clip.textEmbed c wf (ids.extract (b * 7) ((b + 1) * 7))).data⟩
    let (i, t) ← fwd c w 2 px 3 7 ids
    worstI := max worstI (relDiff i refI)
    worstT := max worstT (relDiff t refT)
  return (worstI, worstT)

/-- TinyCLIP (`dir/.lake/tinyclip`) on a backend against PyTorch's float64 run
(`dir/test/tinyclip.safetensors`): image and text embeddings, logits (all
relative), the loss's relative difference, and whether each picture picks
its caption. `none` when the checkpoint is not fetched. -/
def clipTiny (dir : String) (fwd : ClipFwd) : IO (Option (Float × Float × Float × Float × Bool)) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/tinyclip/model.safetensors") then return none
  let c ← Clip.loadConfig s!"{dir}/.lake/tinyclip"
  let file ← Safetensors.load s!"{dir}/.lake/tinyclip/model.safetensors"
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, _) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"TinyCLIP: missing {nm}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/tinyclip.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let ids := (get "ids").data.map (·.toUInt64.toNat)
  let lens := (get "lens").data.map (·.toUInt64.toNat)
  let n := lens[0]!
  if !(lens.all (· == n)) then throw (IO.userError "TinyCLIP: captions of different lengths")
  let (img, txt) ← fwd c w 2 (Clip.normalize c 2 (get "pixels")) lens.size n ids
  let lg := Clip.logitsPerText (w.getD "logit_scale" .empty)[0]! lens.size 2 c.projDim txt img
  let l := Clip.loss 2 ⟨lg.data.extract 0 4⟩
  let wantL := (get "loss")[0]!
  let best := fun (j : Nat) => Id.run do
    let mut b := 0
    for i in [0:lens.size] do
      if lg[i * 2 + j]! > lg[b * 2 + j]! then b := i
    return b
  return some (relDiff img (get "image_embeds"), relDiff txt (get "text_embeds"), relDiff lg (get "logits_per_text"),
    (l - wantL).abs / wantL.abs, best 0 == 0 && best 1 == 1)

structure ArcResult where
  questions : Nat
  acc : Float
  accNorm : Float
  /-- The largest difference from PyTorch's log-likelihoods. -/
  worstLl : Float
  ms : Nat

/-- The ARC-Easy questions in `dir/test/evals`, scored with `fwd batch n ids`
(the `(batch · n) × vocab` logits): a question's choices run as one batch,
each `context ++ choice` padded with token 0 to `pad` of the longest. The
decoder is causal, so padding after a sequence leaves its logits alone. -/
def arcEasy (c : Config) (tok : HfTokenizer.Tokenizer) (dir : String)
    (fwd : Nat → Nat → Array Nat → IO FloatArray) (pad : Nat → Nat := id) : IO ArcResult := do
  let items ← Eval.loadItems s!"{dir}/test/evals/arc-easy-100.jsonl"
  let fx ← Safetensors.load s!"{dir}/test/evals/smollm2-scores.safetensors"
  let some want := (fx.get? "loglik").map (·.data) | throw (IO.userError "no loglik")
  let t0 ← IO.monoMsNow
  let mut off := 0
  let mut worst := 0.0
  let mut acc := 0
  let mut accNorm := 0
  for it in items do
    let some ctx := tok.encode it.context | throw (IO.userError "context does not encode")
    let mut wholes := #[]
    for ch in it.choices do
      let some w := tok.encode (it.context ++ ch) | throw (IO.userError "choice does not encode")
      wholes := wholes.push w.toArray
    let n := pad (wholes.foldl (fun m w => max m w.size) 0)
    let ids := wholes.foldl (fun acc w => acc ++ w ++ Array.replicate (n - w.size) 0) #[]
    let ls ← fwd wholes.size n ids
    let mut lls := #[]
    for (w, j) in wholes.zipIdx do
      let mut ll := 0.0
      for k in [ctx.length:w.size] do
        let r := j * n + k - 1
        ll := ll + Eval.logProb ⟨ls.data.extract (r * c.vocab) ((r + 1) * c.vocab)⟩ w[k]!
      lls := lls.push ll
    for (a, j) in lls.zipIdx do worst := max worst (a - want[off + j]!).abs
    off := off + lls.size
    let (a, b) := Eval.judge it lls
    if a then acc := acc + 1
    if b then accNorm := accNorm + 1
  let t1 ← IO.monoMsNow
  let q := items.size.toFloat
  return { questions := items.size, acc := acc.toFloat / q, accNorm := accNorm.toFloat / q,
           worstLl := worst, ms := t1 - t0 }

def ArcResult.summary (r : ArcResult) (on : String) : String :=
  s!"ARC-Easy, {r.questions} questions on {on}: acc {fmt r.acc}, acc_norm {fmt r.accNorm}, \
    log-likelihoods vs PyTorch {sci r.worstLl}, in {r.ms} ms"


/-! ## Mamba (A8) -/

/-- A small random Mamba: 2 layers, 6 wide, 1 to 3 states, convolution of
width 2 to 4, step rank 1 or 2. -/
def tinyMamba (seed : Nat) : Mamba.Config :=
  { vocab := 19, dModel := 6, nLayers := 2, dInner := 8 + 2 * (seed % 3), nState := 1 + seed % 3,
    dtRank := 1 + seed % 2, convK := 2 + seed % 3, eps := 1e-5 }

def randMambaWeights (c : Mamba.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 6151 + 11⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let norm := name.endsWith "norm.weight" || name.endsWith "norm_f.weight"
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then 0.5 + u else if name.endsWith "A_log" then 2 * u - 1 else 0.8 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's Mamba (`ids ↦ logits`) on random models, 7 tokens each: the
worst relative difference from `Mamba.logits`. -/
def mambaRandom (fwd : Mamba.Config → Std.HashMap String FloatArray → Array Nat → IO FloatArray)
    (seeds : Nat := 6) : IO Float := do
  let mut worst := 0.0
  for seed in [0:seeds] do
    let c := tinyMamba seed
    let w := randMambaWeights c seed
    let ids := (Array.range 7).map fun t => (t * 7 + seed * 3) % c.vocab
    let ref := Mamba.logits c (fun nm => w.getD nm .empty) ids
    worst := max worst (relDiff (← fwd c w ids) ref)
  return worst

/-- Mamba-130M (`dir/.lake/mamba130m`) on a backend against PyTorch's float64
logits (`dir/test/mamba130m.safetensors`, `cols` of each row), relative.
`none` when the checkpoint is not fetched. -/
def mamba130m (dir : String) (fwd : Mamba.Config → Std.HashMap String FloatArray → Array Nat → IO FloatArray) :
    IO (Option Float) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/mamba130m/model.safetensors") then return none
  let c ← Mamba.loadConfig s!"{dir}/.lake/mamba130m/config.json"
  let file ← Safetensors.load s!"{dir}/.lake/mamba130m/model.safetensors"
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, _) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"Mamba-130M: missing {nm}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/mamba130m.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let ids := (get "ids").data.map (·.toUInt64.toNat)
  let cols := (get "cols").data.map (·.toUInt64.toNat)
  let l ← fwd c w ids
  let picked : FloatArray := ⟨(Array.range (ids.size * cols.size)).map fun i =>
    l[(i / cols.size) * c.vocab + cols[i % cols.size]!]!⟩
  return some (relDiff picked (get "logits"))


/-! ## Gated DeltaNet (A9) -/

/-- A small random Qwen3.5: 4 layers (three Gated DeltaNet, then gated
attention), 8 wide; RoPE on 2, 4 or all 8 of each head's entries, one or two
value heads per key head, convolutions of width 2 to 4. -/
def tinyQwen (seed : Nat) : Qwen35.Config :=
  { vocab := 23, dModel := 8, nLayers := 4, ffn := 12, full := #[false, false, false, true],
    nHeads := 2, nKv := 1, headDim := 8, rotary := #[2, 4, 8][seed % 3]!, theta := 10000,
    kHeads := 1, vHeads := 1 + seed % 2, dk := 4, dv := 3 + seed % 2, convK := 2 + seed % 3, eps := 1e-6 }

def randQwenWeights (c : Qwen35.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 5⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let norm := name.endsWith "norm.weight"
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then u - 0.5 else 0.8 * (2 * u - 1))
    w := w.insert name a
  return w

/-- A backend's Qwen3.5 (`ids ↦ logits`, from the prepared weights
`Lower.qwenWeights`) on random models, 7 tokens each: the worst relative
difference from `Qwen35.logits`. -/
def qwenRandom (fwd : Qwen35.Config → Array (String × List Nat × FloatArray) → Array Nat → IO FloatArray)
    (prep : Qwen35.Config → (String → FloatArray) → Array (String × List Nat × FloatArray))
    (seeds : Nat := 6) : IO Float := do
  let mut worst := 0.0
  for seed in [0:seeds] do
    let c := tinyQwen seed
    let w := randQwenWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := (Array.range 7).map fun t => (t * 5 + seed * 3) % c.vocab
    worst := max worst (relDiff (← fwd c (prep c get) ids) (Qwen35.logits c get ids))
  return worst

/-- The first `layers` layers of Qwen3.5-0.8B-Base (`dir/.lake/qwen35`; three
Gated DeltaNet and one gated attention for 4), then the final norm and head,
on a backend against PyTorch's float64 logits of the same truncated model
(`dir/test/qwen35-4layers.safetensors`, `cols` of each row), relative. Only
those layers' weights are decoded. `none` when the checkpoint is not fetched. -/
def qwen35Prefix (dir : String) (fwd : Qwen35.Config → Array (String × List Nat × FloatArray) → Array Nat → IO FloatArray)
    (prep : Qwen35.Config → (String → FloatArray) → Array (String × List Nat × FloatArray))
    (layers : Nat := 4) : IO (Option Float) := do
  if !(← System.FilePath.pathExists s!"{dir}/.lake/qwen35/model.safetensors") then return none
  let c0 ← Qwen35.loadConfig s!"{dir}/.lake/qwen35/config.json"
  let c := { c0 with nLayers := layers, full := c0.full.extract 0 layers }
  let names := Std.HashSet.ofArray (c.specs.map (·.1))
  let file ← Safetensors.load s!"{dir}/.lake/qwen35/model.safetensors" names.contains
  let mut w : Std.HashMap String FloatArray := {}
  for (nm, shape) in c.specs do
    let some t := file.get? nm | throw (IO.userError s!"Qwen3.5: missing {nm}")
    if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    w := w.insert nm t.data
  let fx ← Safetensors.load s!"{dir}/test/qwen35-{layers}layers.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let ids := (get "ids").data.map (·.toUInt64.toNat)
  let cols := (get "cols").data.map (·.toUInt64.toNat)
  let l ← fwd c (prep c fun nm => w.getD nm .empty) ids
  let picked : FloatArray := ⟨(Array.range (ids.size * cols.size)).map fun i =>
    l[(i / cols.size) * c.vocab + cols[i % cols.size]!]!⟩
  return some (relDiff picked (get "logits"))

/-! ## Stable Diffusion 3's transformer (A10) -/

/-- A backend's SD3 transformer with its weights loaded: the velocity for a
square `H × H` latent, and classifier-free guidance (`Dit.guided`) on the
backend. -/
structure DitRun where
  /-- `H x t ctx pooled ↦ v`. -/
  velocity : Nat → FloatArray → Float → FloatArray → FloatArray → IO FloatArray
  /-- `H g x t ctxU pooledU ctxC pooledC ↦ v_u + g (v_c − v_u)`. -/
  guided : Nat → Float → FloatArray → Float → FloatArray → FloatArray → FloatArray → FloatArray → IO FloatArray

/-- `Dit.forward` and `Dit.guided` as a `DitRun`. -/
def ditReference (c : Dit.Config) (w : String → FloatArray) : DitRun where
  velocity H x t ctx pooled := pure (Dit.forward c w H H x t ctx pooled)
  guided H g x t cU pU cC pC := pure (Dit.guided c w H H g #[t] cU pU cC pC 0 x)

/-- A model's three checks against the fixture's `name.*` entries
(`scripts/make-dit-fixtures.py`, diffusers in float64): one velocity, 4 Euler
steps with guidance 3 from the fixture's noise (`Dit.sampleM`, on the host),
and the flow-matching loss at `σ = 0.3`. All relative. -/
def ditCheck (run : DitRun) (c : Dit.Config) (fx : Safetensors.File) (name : String) (H : Nat) :
    IO (Float × Float × Float) := do
  let get := fun k => ((fx.get? s!"{name}.{k}").map (·.data)).getD .empty
  let x := get "x"
  let ctx := get "ctx"
  let pooled := get "pooled"
  let half := ctx.size / 2
  let ctxU : FloatArray := ⟨ctx.data.extract 0 half⟩
  let ctxC : FloatArray := ⟨ctx.data.extract half ctx.size⟩
  let pU : FloatArray := ⟨pooled.data.extract 0 c.pooledDim⟩
  let pC : FloatArray := ⟨pooled.data.extract c.pooledDim (2 * c.pooledDim)⟩
  let sig := (get "sigmas").data.toList
  let ts := (get "timesteps").data
  let v0 ← run.velocity H x ts[0]! ctxC pC
  let s ← Dit.sampleM Dit.axpyF (fun i x => run.guided H 3.0 x ts[i]! ctxU pU ctxC pC) 0 x sig
  let x0 := get "x0"
  let e := get "eps"
  let xs : FloatArray := ⟨(Array.range x0.size).map fun i => (1 - 0.3 : Float) * x0[i]! + 0.3 * e[i]!⟩
  let p ← run.velocity H xs (0.3 * 1000) ctxC pC
  let loss := Dit.fmLoss (fun _ => p) x0 e 0.3
  let want := (get "loss")[0]!
  return (relDiff v0 (get "v0"), relDiff s (get "sample"), (loss - want).abs / want.abs)

/-- The random 3-layer SD3 transformer of `test/sd3-random.safetensors`. -/
def ditRandomConfig : Dit.Config :=
  { patch := 2, inC := 4, outC := 4, nLayers := 3, nHeads := 2, headDim := 8,
    jointDim := 12, pooledDim := 10, posMax := 12 }

/-- A diffusers SD3 transformer's weights, every one checked against `c.specs`. -/
def ditWeights (c : Dit.Config) (path : System.FilePath) : IO (Std.HashMap String FloatArray) := do
  let file ← Safetensors.load path
  let mut out : Std.HashMap String FloatArray := {}
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t =>
      if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      out := out.insert nm t.data
    | none => throw (IO.userError s!"{path}: missing {nm}")
  return out

/-- A backend's run on the random 3-layer model and on tiny-sd3-pipe
(`dir/.lake/sd3tiny`, if fetched), each against diffusers' float64 fixture
(`dir/test/dit.safetensors`). -/
def ditModels (dir : String) (mk : Dit.Config → Std.HashMap String FloatArray → IO DitRun) :
    IO (Array (String × Float × Float × Float)) := do
  let fx ← Safetensors.load s!"{dir}/test/dit.safetensors"
  let cR := ditRandomConfig
  let wR ← ditWeights cR s!"{dir}/test/sd3-random.safetensors"
  let mut out := #[("a random 3-layer SD3 transformer", ← ditCheck (← mk cR wR) cR fx "random" 8)]
  let td := s!"{dir}/.lake/sd3tiny"
  if ← System.FilePath.pathExists s!"{td}/diffusion_pytorch_model.safetensors" then
    let c ← Dit.loadConfig s!"{td}/config.json"
    let w ← ditWeights c s!"{td}/diffusion_pytorch_model.safetensors"
    out := out.push ("hf-internal-testing/tiny-sd3-pipe's transformer", ← ditCheck (← mk c w) c fx "tiny" 8)
  return out

/-! ## The Fourier neural operator (A11) -/

/-- A backend's FNO: the config, the weights as `Lower.fnoWeights` prepares
them, the grid `N × M`, and the input `inC × (N·M)`; returns `outC × (N·M)`. -/
abbrev FnoFwd := Fno.Config → Array (String × List Nat × FloatArray) → Nat → Nat → FloatArray → IO FloatArray

/-- The small random FNO of `test/fno-random.safetensors`. -/
def fnoSmallConfig : Fno.Config :=
  { inC := 3, outC := 2, width := 8, liftC := 16, projC := 16, layers := 3, m1 := 6, m2 := 6 }

/-- An FNO's weights from a safetensors file, every one checked against `c.specs`
(names after `pre`). -/
def fnoWeightsOf (c : Fno.Config) (path : System.FilePath) (pre : String := "") : IO (String → FloatArray) := do
  let file ← Safetensors.load path
  for (nm, shape) in c.specs do
    match file.get? (pre ++ nm) with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"{path}: missing {pre ++ nm}")
  return fun nm => ((file.get? (pre ++ nm)).map (·.data)).getD .empty

/-- A backend's run of the small random FNO (16 × 20) and, if fetched and
`big`, The Well's FNO (`dir/.lake/fno`, 32 × 48), each against
neuraloperator's float64 output (`dir/test/fno.safetensors`). -/
def fnoModels (dir : String) (prep : Fno.Config → (String → FloatArray) → Array (String × List Nat × FloatArray))
    (fwd : FnoFwd) (big : Bool := true) : IO (Array (String × Float)) := do
  let fx ← Safetensors.load s!"{dir}/test/fno.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  let c := fnoSmallConfig
  let w ← fnoWeightsOf c s!"{dir}/test/fno-random.safetensors"
  let mut out := #[("a small random FNO, 16 × 20", relDiff (← fwd c (prep c w) 16 20 (get "random.x")) (get "random.y"))]
  let fd := s!"{dir}/.lake/fno"
  if big && (← System.FilePath.pathExists s!"{fd}/model.safetensors") then
    let cfg ← match Lean.Json.parse (← IO.FS.readFile s!"{fd}/config.json") >>= Fno.ofWell with
      | .ok c => pure c
      | .error e => throw (IO.userError e)
    let wt ← fnoWeightsOf cfg s!"{fd}/model.safetensors" "model."
    out := out.push ("The Well's FNO-turbulent_radiative_layer_2D, 32 × 48",
      relDiff (← fwd cfg (prep cfg wt) 32 48 (get "trl.x")) (get "trl.y"))
  return out

/-! ## The VN-EGNN (A12) -/

/-- A backend's VN-EGNN: the weights, the numbers of atoms and virtual nodes,
their features and positions, the atom-atom edges; returns the binding-site
logits, the virtual nodes' positions and features, and their confidence. -/
abbrev EgnnFwd := Array (String × List Nat × FloatArray) → Nat → Nat → FloatArray → FloatArray →
  FloatArray → FloatArray → Egnn.Edges → IO Egnn.Out

/-- A backend's run of owkin/apholo8-egnn (`dir/.lake/egnn`, if fetched) on
the made-up protein of `dir/test/egnn.safetensors`, each output against
owkin's float64 code. -/
def egnnModels (dir : String) (fwd : EgnnFwd) : IO (Array (String × Float)) := do
  let fd := s!"{dir}/.lake/egnn"
  unless ← System.FilePath.pathExists s!"{fd}/model.safetensors" do return #[]
  let c := Egnn.apholo
  let file ← Safetensors.load s!"{fd}/model.safetensors"
  let mut ws := #[]
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
                else ws := ws.push (nm, shape, t.data)
    | none => throw (IO.userError s!"missing {nm}")
  let fx ← Safetensors.load s!"{dir}/test/egnn.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  let e2 := get "edge_aa"
  let E := e2.size / 2
  let aa : Egnn.Edges := (Array.range E).map fun k => (e2[k]!.toUInt64.toNat, e2[E + k]!.toUInt64.toNat)
  let o ← fwd ws 32 8 (get "x_atom") (get "pos_atom") (get "x_gn") (get "pos_gn") aa
  return #[("binding-site logits", relDiff o.segmentation (get "segmentation")),
    ("virtual-node positions", relDiff o.posV (get "pos_gn_out")),
    ("virtual-node features", relDiff o.xV (get "x_gn_out")),
    ("confidence logits", relDiff o.confidence (get "confidence"))]

/-! ## The Evoformer block (A13) -/

/-- A backend's Evoformer block: the weights as `Lower.evoWeights` prepares
them, the number of residues, the residue and pair states; returns both new states. -/
abbrev EvoFwd := Array (String × List Nat × FloatArray) → Nat → FloatArray → FloatArray → IO (FloatArray × FloatArray)

/-- A backend's run of ESMFold's first trunk block (`dir/.lake/esmfold`, if
fetched) on the 10 residues of `dir/test/evoformer.safetensors`, against
transformers' float64 output. -/
def evoModels (dir : String) (prep : Evoformer.Config → (String → FloatArray) → Array (String × List Nat × FloatArray))
    (fwd : EvoFwd) : IO (Array (String × Float)) := do
  let path := s!"{dir}/.lake/esmfold/block0.safetensors"
  unless ← System.FilePath.pathExists path do return #[]
  let c := Evoformer.esmfold
  let file ← Safetensors.load path
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"missing {nm}")
  let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
  let fx ← Safetensors.load s!"{dir}/test/evoformer.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  let (s, z) ← fwd (prep c w) 10 (get "s") (get "z")
  return #[("residue state", relDiff s (get "s_out")), ("pair state", relDiff z (get "z_out"))]

end LMProof.BackendCheck
