import LMProof.Dit
import LMProof.Check
import LMProof.Safetensors
import LMProof.BackendCheck
import LMProof.DitLower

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
5. **The lowering**: `Lower.forwardDit` and `Lower.guidedDit` on the
   reference instances are `Dit.forward` and `Dit.guided`, bit for bit.
-/

open LMProof LMProof.Check LMProof.Dit
open LMProof.BackendCheck
open LMProof.Model (sci)

/-- The lowering (`Lower.forwardDit`, `Lower.guidedDit` on the reference
instances) against `Dit.forward` and `Dit.guided`: the largest absolute
difference, which must be 0. -/
def lowerDiff (c : Dit.Config) (w : String → FloatArray) (fx : Safetensors.File) (name : String) (H : Nat) : Float :=
  let get := fun k => ((fx.get? s!"{name}.{k}").map (·.data)).getD .empty
  let x := get "x"
  let ctx := get "ctx"
  let pooled := get "pooled"
  let half := ctx.size / 2
  let ctxU : FloatArray := ⟨ctx.data.extract 0 half⟩
  let ctxC : FloatArray := ⟨ctx.data.extract half ctx.size⟩
  let pU : FloatArray := ⟨pooled.data.extract 0 c.pooledDim⟩
  let pC : FloatArray := ⟨pooled.data.extract c.pooledDim (2 * c.pooledDim)⟩
  let t := (get "timesteps")[1]!
  let m := half / c.jointDim
  let d (a b : FloatArray) : Float :=
    if a.size != b.size then 1e300 else
      (Array.range a.size).foldl (fun acc i => max acc (a[i]! - b[i]!).abs) 0
  let v := Lower.referenceDitForward c w H H x t ctxC pC
  let g := Lower.guidedDit (m := Id) c w H H m 3.0 x (timestepEmb t) ctxU pU ctxC pC
  max (d v (forward c w H H x t ctxC pC)) (d g (guided c w H H 3.0 #[t] ctxU pU ctxC pC 0 x))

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
  -- 3, 4: a random 3-layer transformer and tiny-sd3-pipe, against diffusers.
  let t0 ← IO.monoMsNow
  for (what, eV, eSm, eL) in ← ditModels "." fun c w => pure (ditReference c fun nm => w.getD nm .empty) do
    IO.println s!"{what} vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative)"
    if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println s!"FAIL: {what}"; failures := failures + 1
  IO.println s!"  ({(← IO.monoMsNow) - t0} ms)"
  if !(← System.FilePath.pathExists ".lake/sd3tiny/diffusion_pytorch_model.safetensors") then
    IO.println "tiny-sd3-pipe: skipped (run scripts/fetch-sd3tiny.sh to fetch it)"
  -- 5: the lowering on the reference instances is the model, bit for bit.
  let cR := ditRandomConfig
  let wR ← ditWeights cR "test/sd3-random.safetensors"
  let mut dL := lowerDiff cR (fun nm => wR.getD nm .empty) fx "random" 8
  if ← System.FilePath.pathExists ".lake/sd3tiny/diffusion_pytorch_model.safetensors" then
    let c ← Dit.loadConfig ".lake/sd3tiny/config.json"
    let w ← ditWeights c ".lake/sd3tiny/diffusion_pytorch_model.safetensors"
    dL := max dL (lowerDiff c (fun nm => w.getD nm .empty) fx "tiny" 8)
  IO.println s!"the lowering (Lower.forwardDit, Lower.guidedDit) on the reference instances vs Dit.forward, Dit.guided: largest difference {dL} (must be 0)"
  if dL != 0 then IO.println "FAIL: lowering"; failures := failures + 1
  if failures == 0 then IO.println "all DiT checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
