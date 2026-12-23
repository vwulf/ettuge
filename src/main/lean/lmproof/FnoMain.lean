import LMProof.Fno
import LMProof.Check
import LMProof.Safetensors
import LMProof.BackendCheck
import LMProof.FnoLower

/-!
`lmproof-fno`: the Fourier neural operator (A11) against neuraloperator 0.3.0
in float64 (`scripts/make-fno-fixtures.py`, `test/fno.safetensors`). Exits
non-zero on a failure.

1. **A small random FNO** (`test/fno-random.safetensors`: 3 blocks of 8
   channels, 6 × 6 modes) on a 16 × 20 grid.
2. **polymathic-ai/FNO-turbulent_radiative_layer_2D** (`.lake/fno`, from
   `scripts/fetch-fno.sh`), trained on The Well, on a 32 × 48 grid (it was
   trained on 128 × 384; an FNO runs on any grid).
3. **Discretisation invariance**: a spectral convolution of a band-limited
   function sampled on a 16 × 20 grid and on a 32 × 40 grid; the coarse output
   is the fine output at the shared points.
4. **The lowering**: `Lower.forwardFno` on the reference instances is
   `Fno.forward`, bit for bit, on both models.
-/

open LMProof LMProof.Check LMProof.Fno
open LMProof.BackendCheck (relDiff)
open LMProof.Model (sci Rng)

def loadFno (c : Fno.Config) (path : System.FilePath) : IO (String → FloatArray) := do
  let file ← Safetensors.load path
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"{path}: missing {nm}")
  return fun nm => ((file.get? nm).map (·.data)).getD .empty

def smallConfig : Fno.Config :=
  { inC := 3, outC := 2, width := 8, liftC := 16, projC := 16, layers := 3, m1 := 6, m2 := 6 }

/-- `C` channels of a band-limited function on an `N × M` grid: random
coefficients on the frequencies `−2 … 2` (rows) and `0 … 2` (columns), real
parts taken, evaluated at the grid points. -/
def bandLimited (C N M : Nat) (seed : UInt64) : FloatArray := Id.run do
  let mut r : Rng := ⟨seed⟩
  let mut coef : Array (Int × Nat × Float × Float) := #[]
  for _ in [0:C] do
    for a in [0:5] do
      for b in [0:3] do
        let (u, r1) := r.uniform
        let (v, r2) := r1.uniform
        r := r2
        coef := coef.push ((a : Int) - 2, b, 2 * u - 1, 2 * v - 1)
  let mut out := FloatArray.emptyWithCapacity (C * N * M)
  for c in [0:C] do
    for n in [0:N] do
      for m in [0:M] do
        let mut s := 0.0
        for k in [0:15] do
          let (a, b, cr, ci) := coef[c * 15 + k]!
          let ang := Fno.twoPi * (a.toFloat * n.toFloat / N.toFloat + b.toFloat * m.toFloat / M.toFloat)
          s := s + cr * Float.cos ang - ci * Float.sin ang
        out := out.push s
  return out

def main : IO UInt32 := do
  let mut failures := 0
  let fx ← Safetensors.load "test/fno.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  -- 1: the small random FNO.
  let c := smallConfig
  let w ← loadFno c "test/fno-random.safetensors"
  let e := relDiff (forward c w 16 20 (get "random.x")) (get "random.y")
  IO.println s!"a small random FNO (3 blocks, 8 channels, 6 × 6 modes), 16 × 20 grid, vs neuraloperator float64: {sci e} (relative)"
  if !(e < 1e-12) then IO.println "FAIL: random FNO"; failures := failures + 1
  -- 2: the trained checkpoint.
  let dir := ".lake/fno"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let cfg ← match Lean.Json.parse (← IO.FS.readFile s!"{dir}/config.json") >>= ofWell with
      | .ok c => pure c
      | .error err => throw (IO.userError err)
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    let wt := fun nm => ((file.get? s!"model.{nm}").map (·.data)).getD .empty
    for (nm, shape) in cfg.specs do
      match file.get? s!"model.{nm}" with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"missing model.{nm}")
    let t0 ← IO.monoMsNow
    let e := relDiff (forward cfg wt 32 48 (get "trl.x")) (get "trl.y")
    IO.println s!"polymathic-ai/FNO-turbulent_radiative_layer_2D (4 blocks, 128 channels, 16 × 16 modes), 32 × 48 grid, vs neuraloperator float64: {sci e} (relative); {(← IO.monoMsNow) - t0} ms"
    if !(e < 1e-12) then IO.println "FAIL: The Well's FNO"; failures := failures + 1
  else IO.println "FNO-turbulent_radiative_layer_2D: skipped (run scripts/fetch-fno.sh to fetch it)"
  -- 3: discretisation invariance of the spectral convolution.
  let W := w "fno_blocks.convs.weight.0.tensor"
  let coarse := spectralConv 8 8 16 20 6 4 W (bandLimited 8 16 20 7)
  let fine := spectralConv 8 8 32 40 6 4 W (bandLimited 8 32 40 7)
  let shared : FloatArray := ⟨(Array.range (8 * 16 * 20)).map fun i =>
    let ch := i / 320
    let n := (i % 320) / 20
    let m := i % 20
    fine[(ch * 32 + 2 * n) * 40 + 2 * m]!⟩
  let eD := relDiff coarse shared
  IO.println s!"discretisation invariance: a spectral convolution of a band-limited function on 16 × 20 and on 32 × 40, at the shared points: {sci eD} (relative)"
  if !(eD < 1e-13) then IO.println "FAIL: discretisation invariance"; failures := failures + 1
  -- 4: the lowering on the reference instances.
  let mut exact := true
  let wS ← BackendCheck.fnoWeightsOf smallConfig "test/fno-random.safetensors"
  let a := Lower.referenceFnoForward smallConfig wS 16 20 (get "random.x")
  let b := forward smallConfig wS 16 20 (get "random.x")
  exact := exact && a.size == b.size && (Array.range a.size).all fun i => a[i]! == b[i]!
  if ← System.FilePath.pathExists ".lake/fno/model.safetensors" then
    let cfg ← match Lean.Json.parse (← IO.FS.readFile ".lake/fno/config.json") >>= ofWell with
      | .ok c => pure c
      | .error err => throw (IO.userError err)
    let wt ← BackendCheck.fnoWeightsOf cfg ".lake/fno/model.safetensors" "model."
    let a := Lower.referenceFnoForward cfg wt 32 48 (get "trl.x")
    let b := forward cfg wt 32 48 (get "trl.x")
    exact := exact && a.size == b.size && (Array.range a.size).all fun i => a[i]! == b[i]!
  IO.println s!"the lowering (Lower.forwardFno) on the reference instances vs Fno.forward, bit for bit: {exact}"
  if !exact then IO.println "FAIL: FNO lowering"; failures := failures + 1
  if failures == 0 then IO.println "all FNO checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
