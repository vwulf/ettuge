import LMProof.Vit
import LMProof.VitLower
import LMProof.Check
import LMProof.Safetensors

/-!
`lmproof-vit`: the Vision Transformer (A6), checked. Exits non-zero on a
failure.

1. **Patchify.** `unpatchify_patchify` and `patchify_unpatchify` are proved;
   here, on random grids and images, `Grid.patchify` equals the
   convolution's layout written as six nested loops (token `(gy, gx)`,
   feature `(c, ky, kx)`), and both round trips give back their input bit
   for bit.
2. **ViT-Tiny**, when `scripts/fetch-vittiny.sh` has fetched it, against
   Hugging Face's `ViTForImageClassification` in float64 as recorded in
   `test/vittiny.safetensors` by `scripts/make-vit-fixtures.py`: the first
   four embeddings (class token and three patches), the final class-token
   state, all 1000 logits, and the top 5 labels.
-/

open LMProof LMProof.Check LMProof.Vit
open LMProof.Model (Rng sci)

def rel (a b : FloatArray) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

/-- Indices of the `k` largest, largest first (lower index on a tie). -/
def topIdx (v : Array Float) (k : Nat) : Array Nat := Id.run do
  let mut taken := Array.replicate v.size false
  let mut out := #[]
  for _ in [0:k] do
    let mut best := v.size
    for e in [0:v.size] do
      if !taken[e]! && (best == v.size || v[e]! > v[best]!) then best := e
    if best < v.size then
      taken := taken.set! best true
      out := out.push best
  return out

/-- The convolution's patch layout, written out: for each patch `(gy, gx)`
and each `(c, ky, kx)`, pixel `(c, gy·p + ky, gx·p + kx)`. -/
def patchLoops (g : Grid) (img : Array Float) : Array Float := Id.run do
  let mut out := #[]
  for gy in [0:g.Gh] do
    for gx in [0:g.Gw] do
      for c in [0:g.C] do
        for ky in [0:g.p] do
          for kx in [0:g.p] do
            out := out.push img[(c * g.H + gy * g.p + ky) * g.W + gx * g.p + kx]!
  return out

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: patchify.
  let mut g : Rng := ⟨2026⟩
  let mut sameLoops := true
  let mut roundTrips := true
  let mut sameGather := true
  for _ in [0:200] do
    let mut dims := #[]
    for top in [3, 4, 4, 5] do
      let (u, g') := g.uniform
      g := g'
      dims := dims.push (1 + (u * top.toFloat).floor.toUInt64.toNat)
    let grid : Grid := { C := dims[0]!, Gh := dims[1]!, Gw := dims[2]!, p := dims[3]! }
    let n := grid.C * grid.H * grid.W
    let mut img := #[]
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      img := img.push u
    let toks := grid.patchify 0 img
    sameLoops := sameLoops && toks == patchLoops grid img
    roundTrips := roundTrips && grid.unpatchify 0 toks == img
    let mut t := #[]
    for _ in [0:grid.N * grid.F] do
      let (u, g') := g.uniform
      g := g'
      t := t.push u
    roundTrips := roundTrips && grid.patchify 0 (grid.unpatchify 0 t) == t
    let gathered := (Lower.patchRows grid 1).foldl (fun acc r => acc ++ img.extract (r * grid.p) ((r + 1) * grid.p)) #[]
    sameGather := sameGather && gathered == toks
  IO.println s!"patchify on 200 random grids: the convolution's layout: {sameLoops}; both round trips exact: {roundTrips}; Lower.patchRows gathers the same tokens: {sameGather}"
  if !(sameLoops && roundTrips && sameGather) then IO.println "FAIL: patchify"; failures := failures + 1
  -- 2: ViT-Tiny.
  let dir := ".lake/vittiny"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Vit.loadConfig s!"{dir}/config.json"
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let fx ← Safetensors.load "test/vittiny.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let px := normalize (get "pixels")
    let t0 ← IO.monoMsNow
    let emb := embed c w 1 px
    let x := encode c w 1 px
    let l := Bert.dense 1 c.labels.size c.dModel (clsRows c.seqLen c.dModel 1 x) (w "classifier.weight")
      (w "classifier.bias")
    let ms := (← IO.monoMsNow) - t0
    let lAgain := logits c w 1 px
    let d := c.dModel
    let eEmb := rel ⟨emb.data.extract 0 (4 * d)⟩ (get "embeddings")
    let eCls := rel ⟨x.data.extract 0 d⟩ (get "cls")
    let eL := rel l (get "logits")
    let top := topIdx l.data 5
    let want := (get "top5").data.map (·.toUInt64.toNat)
    IO.println s!"ViT-Tiny ({c.nLayers} layers, {d} wide, {c.nHeads} heads, {c.seqLen} tokens) vs PyTorch float64 on one photo: embeddings {sci eEmb}, class token {sci eCls}, logits {sci eL} (relative); {ms} ms"
    IO.println s!"  top 5 {top.map (c.labels[·]!)} (same as PyTorch: {top == want})"
    let lLower : FloatArray := Lower.forwardVit (m := Id) c w 1 px
    let lowerSame := sameArr lLower l
    IO.println s!"  Lower.forwardVit on the reference instance = Vit.logits, bit for bit: {lowerSame}"
    if !(eEmb < 1e-13 && eCls < 1e-12 && eL < 1e-12 && top == want && sameArr lAgain l && lowerSame) then
      IO.println "FAIL: ViT-Tiny"; failures := failures + 1
  else IO.println "ViT-Tiny: skipped (run scripts/fetch-vittiny.sh to fetch it)"
  if failures == 0 then IO.println "all ViT checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
