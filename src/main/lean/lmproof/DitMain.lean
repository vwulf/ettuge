import LMProof.Dit
import LMProof.Check
import LMProof.Safetensors
import LMProof.BackendCheck

/-!
`lmproof-dit`: Stable Diffusion 3's transformer and the flow-matching sampler
(A10), checked against diffusers in float64 (`scripts/make-dit-fixtures.py`,
`test/dit.safetensors`). Exits non-zero on a failure.

1. **The schedule**: `Dit.schedule 4 3.0` against diffusers'
   `FlowMatchEulerDiscreteScheduler` sigmas (float32 there).
2. **The sampler on the exact field**, in Float: from noise, Euler steps along
   `ε − x₀` end at `x₀` up to rounding (`sample_exact_to_data` over rings).
3. **A random 3-layer SD3 transformer** (`test/sd3-random.safetensors`, patch
   2, two joint blocks and a last context-free one): one velocity, 4 guided
   Euler steps from noise (classifier-free guidance 3), and the flow-matching
   loss at `σ = 0.3`.
4. **hf-internal-testing/tiny-sd3-pipe**'s transformer (`.lake/sd3tiny`, from
   `scripts/fetch-sd3tiny.sh`): the same three.
-/

open LMProof LMProof.Check LMProof.Dit
open LMProof.BackendCheck (relDiff)
open LMProof.Model (sci)

def loadWeights (c : Dit.Config) (path : System.FilePath) : IO (String → FloatArray) := do
  let file ← Safetensors.load path
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"{path}: missing {nm}")
  return fun nm => ((file.get? nm).map (·.data)).getD .empty

/-- The three checks on one model against the fixture's `name.*` entries:
velocity, guided sample, loss (relative). -/
def checkModel (c : Dit.Config) (w : String → FloatArray) (fx : Safetensors.File) (name : String) (H : Nat) :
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
  let v0 := forward c w H H x ts[0]! ctxC pC
  let s := sampleF (guided c w H H 3.0 ts ctxU pU ctxC pC) x sig
  let loss := fmLoss (fun xs => forward c w H H xs (0.3 * 1000) ctxC pC) (get "x0") (get "eps") 0.3
  let want := (get "loss")[0]!
  return (relDiff v0 (get "v0"), relDiff s (get "sample"), (loss - want).abs / want.abs)

def main : IO UInt32 := do
  let mut failures := 0
  let fx ← Safetensors.load "test/dit.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  -- 1: the schedule.
  let (sig, ts) := schedule 4 3.0
  let eS := relDiff ⟨sig⟩ (get "random.sigmas")
  let eT := relDiff ⟨ts⟩ (get "random.timesteps")
  IO.println s!"the flow-matching schedule (4 steps, shift 3) vs diffusers' (float32): sigmas {sci eS}, timesteps {sci eT} (relative)"
  if !(eS < 1e-6 && eT < 1e-6) then IO.println "FAIL: schedule"; failures := failures + 1
  -- 2: the sampler along the exact field.
  let x0 := get "random.x0"
  let e := get "random.eps"
  let field := fun (_ : Nat) (_ : FloatArray) => (⟨(Array.range x0.size).map fun i => e[i]! - x0[i]!⟩ : FloatArray)
  let mut worstExact := 0.0
  for n in [1:9] do
    let (s, _) := schedule n 3.0
    worstExact := max worstExact (relDiff (sampleF field e s.toList) x0)
  IO.println s!"the sampler along the exact field ε − x₀, from noise, schedules of 1 to 8 steps: x₀ to {sci worstExact} (relative; exact over rings, sample_exact_to_data)"
  if !(worstExact < 1e-14) then IO.println "FAIL: exact field"; failures := failures + 1
  -- 3: a random 3-layer transformer.
  let cR : Dit.Config := { patch := 2, inC := 4, outC := 4, nLayers := 3, nHeads := 2, headDim := 8,
                           jointDim := 12, pooledDim := 10, posMax := 12 }
  let wR ← loadWeights cR "test/sd3-random.safetensors"
  let t0 ← IO.monoMsNow
  let (eV, eSm, eL) ← checkModel cR wR fx "random" 8
  IO.println s!"a random 3-layer SD3 transformer vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative); {(← IO.monoMsNow) - t0} ms"
  if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println "FAIL: random SD3"; failures := failures + 1
  -- 4: tiny-sd3-pipe.
  let dir := ".lake/sd3tiny"
  if ← System.FilePath.pathExists s!"{dir}/diffusion_pytorch_model.safetensors" then
    let c ← Dit.loadConfig s!"{dir}/config.json"
    let w ← loadWeights c s!"{dir}/diffusion_pytorch_model.safetensors"
    let (eV, eSm, eL) ← checkModel c w fx "tiny" 8
    IO.println s!"hf-internal-testing/tiny-sd3-pipe's transformer vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative)"
    if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println "FAIL: tiny-sd3-pipe"; failures := failures + 1
  else IO.println "tiny-sd3-pipe: skipped (run scripts/fetch-sd3tiny.sh to fetch it)"
  if failures == 0 then IO.println "all DiT checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
