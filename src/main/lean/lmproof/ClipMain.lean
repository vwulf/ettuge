import LMProof.Clip
import LMProof.ClipLower
import LMProof.Check
import LMProof.Safetensors

/-!
`lmproof-clip`: CLIP (A7), checked. Exits non-zero on a failure.

1. **The swap, on `Float`.** `clipLoss_swap` is proved for any commuting
   dot product and addition; IEEE `+` and `·` commute, so on random
   embeddings the loss with the towers swapped is the same bit for bit (and
   the similarity matrix of the swap is the transpose, bit for bit).
2. **TinyCLIP**, when `scripts/fetch-tinyclip.sh` has fetched it, against
   Hugging Face's `CLIPModel` in float64 as recorded in
   `test/tinyclip.safetensors` by `scripts/make-clip-fixtures.py`: both
   towers' embeddings for two pictures and three captions, the logits, the
   contrastive loss, and which caption each picture picks.
-/

open LMProof LMProof.Check LMProof.Clip
open LMProof.Model (Rng sci)

def rel (a b : FloatArray) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

def dotF (a b : Array Float) : Float := Id.run do
  let mut s := 0.0
  for i in [0:a.size] do s := s + a[i]! * b[i]!
  return s

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: the swap on Float.
  let mut g : Rng := ⟨77⟩
  let mut swapSame := true
  let mut trSame := true
  for trial in [0:100] do
    let n := 2 + trial % 7
    let dim := 3 + trial % 5
    let mut img : Array (Array Float) := #[]
    let mut txt : Array (Array Float) := #[]
    for _ in [0:n] do
      let mut a := #[]
      let mut b := #[]
      for _ in [0:dim] do
        let (u, g1) := g.uniform
        let (v, g2) := g1.uniform
        g := g2
        a := a.push (8 * u - 4)
        b := b.push (8 * v - 4)
      img := img.push a
      txt := txt.push b
    let I := fun i => img.getD i #[]
    let T := fun i => txt.getD i #[]
    let l1 := clipLoss (ceRows n) (sim dotF I T)
    let l2 := clipLoss (ceRows n) (sim dotF T I)
    swapSame := swapSame && l1.toBits == l2.toBits
    for i in [0:n] do
      for j in [0:n] do
        trSame := trSame && (sim dotF T I i j).toBits == (tr (sim dotF I T) i j).toBits
  IO.println s!"the swap on Float, 100 random batches: the similarity matrix is the transpose bit for bit: {trSame}; the loss is the same bit for bit: {swapSame}"
  if !(swapSame && trSame) then IO.println "FAIL: swap on Float"; failures := failures + 1
  -- 2: TinyCLIP.
  let dir := ".lake/tinyclip"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Clip.loadConfig dir
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let fx ← Safetensors.load "test/tinyclip.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let t0 ← IO.monoMsNow
    let img := imageEmbeds c w 2 (normalize c 2 (get "pixels"))
    let allIds := (get "ids").data.map (·.toUInt64.toNat)
    let lens := (get "lens").data.map (·.toUInt64.toNat)
    let mut txt := FloatArray.emptyWithCapacity (lens.size * c.projDim)
    let mut off := 0
    for len in lens do
      txt := ⟨txt.data ++ (textEmbed c w (allIds.extract off (off + len))).data⟩
      off := off + len
    let ms := (← IO.monoMsNow) - t0
    let scale := (w "logit_scale")[0]!
    let lg := logitsPerText scale lens.size 2 c.projDim txt img
    let pairs : FloatArray := ⟨lg.data.extract 0 4⟩
    let l := loss 2 pairs
    let wantL := (get "loss")[0]!
    let eI := rel img (get "image_embeds")
    let eT := rel txt (get "text_embeds")
    let eL := rel lg (get "logits_per_text")
    let eLoss := (l - wantL).abs / wantL.abs
    -- Each picture's best caption.
    let pick := fun (j : Nat) => Id.run do
      let mut best := 0
      for i in [0:lens.size] do
        if lg[i * 2 + j]! > lg[best * 2 + j]! then best := i
      return best
    let picks := #[pick 0, pick 1]
    IO.println s!"TinyCLIP (image tower {c.vision.nLayers} layers, text tower {c.text.nLayers}) vs PyTorch float64, 2 pictures and 3 captions: image embeddings {sci eI}, text embeddings {sci eT}, logits {sci eL} (relative), loss {sci l} ({sci eLoss} relative); {ms} ms"
    IO.println s!"  best caption for the puppy, the car: {picks} (0 = \"a photo of a dog\", 1 = \"a photo of a car\")"
    let px := normalize c 2 (get "pixels")
    let imgL : FloatArray := Lower.imageTower (m := Id) c w 2 px
    let txtL : FloatArray := Id.run do
      let mut out := FloatArray.empty
      let mut off := 0
      for len in lens do
        out := ⟨out.data ++ (Lower.textTower (m := Id) c w 1 len (allIds.extract off (off + len))).data⟩
        off := off + len
      return out
    let lowerSame := sameArr imgL img && sameArr txtL txt
    IO.println s!"  Lower.imageTower, Lower.textTower on the reference instance = Clip's towers, bit for bit: {lowerSame}"
    if !(lowerSame && eI < 1e-12 && eT < 1e-12 && eL < 1e-12 && eLoss < 1e-9 && picks == #[0, 1]) then
      IO.println "FAIL: TinyCLIP"; failures := failures + 1
  else IO.println "TinyCLIP: skipped (run scripts/fetch-tinyclip.sh to fetch it)"
  if failures == 0 then IO.println "all CLIP checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
