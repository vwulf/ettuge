import LMProofTorch
import LMProof.Lora
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.Check
import LMProof.Eval
import LMProof.BackendCheck
import LMProof.Moe
import LMProof.MlaLower
import LMProof.BertLower
import LMProof.VitLower
import LMProof.ClipLower
import LMProof.MambaLower
import LMProof.Qwen35Lower
import LMProof.DitLower
import LMProof.FnoLower
import LMProof.EgnnLower
import LMProof.EvoformerLower

/-!
`lmproof-torch-check`: lmproof's models on libtorch (`LMProof.Torch.ops`)
against lmproof's own kernels. Exits non-zero on a failure.

1. **A1**: logits on random models (GQA, MHA, tied), over several seeds.
2. **Gradients**: the mean cross-entropy, differentiated by torch's autograd,
   against lmproof's tape (`Model.lossAndGrad`), every parameter.
3. **LoRA**: logits with adapters and the adapters' gradients against
   `Lora.logits` and `Lora.lossAndGrad`; then **MoE** (A3): small random
   Mixtrals' logits and router logits against `Moe.logits`; and **MLA** (A4):
   random DeepSeek-style models against `Mla.logits`, and the tiny
   DeepSeek-V3.1 against PyTorch when `../lmproof/.lake/tinydeepseek` exists;
   and **BERT** (A5): random encoders against `Bert.mlmLogits`, and BERT-Tiny
   against PyTorch when `../lmproof/.lake/berttiny` exists; and **ViT** (A6):
   random models against `Vit.logits`, and ViT-Tiny against PyTorch when
   `../lmproof/.lake/vittiny` exists; and **CLIP** (A7): both towers of
   random models against `Clip`'s, and TinyCLIP against PyTorch when
   `../lmproof/.lake/tinyclip` exists; and **Mamba** (A8): random models
   against `Mamba.logits`, and Mamba-130M against PyTorch when
   `../lmproof/.lake/mamba130m` exists; and **Gated DeltaNet** (A9): random
   Qwen3.5-style models against `Qwen35.logits`, and the first 4 layers of
   Qwen3.5-0.8B-Base against PyTorch when `../lmproof/.lake/qwen35` exists;
   and **SD3's transformer** (A10): velocity, guided sampling and loss for a
   random 3-layer model and tiny-sd3-pipe against diffusers' float64 run;
   then **flow-matching training** on torch's autograd: the loss's gradient
   against finite differences of `Dit.forward`, and SGD steps that lower it;
   and the **FNO** (A11): a small random one and The Well's trained one
   against neuraloperator's float64 run, the spectral convolution by
   `rfftn`/`irfftn`; and owkin's **VN-EGNN** (A12) against owkin's code,
   the scatters by `index_add`; and **ESMFold's first trunk block** (A13,
   the Evoformer) against transformers.
4. **SmolLM2-135M**, when `../lmproof/.lake/smollm2` exists: logits on a
   prompt against lmproof's forward pass, and both timed.
5. **TinyMixtral-4x248M-MoE**, when `../lmproof/.lake/tinymixtral` exists (it
   needs ~12 GB: the f32 weights widened twice): router logits, logits and
   greedy tokens against PyTorch's, recorded in `../lmproof/test/tinymixtral.safetensors`.
-/

open LMProof LMProof.Model LMProof.Check LMProof.BackendCheck TorchProof

/-- The plain `Net` over torch tensors. -/
def netOf (c : Config) (ts : Array Tensor) (z : Tensor) : Lower.Net IO Tensor :=
  .plain fun p => ts.getD (c.index p) z

/-- The flow-matching loss on libtorch, `mean((v(x_σ) − (ε − x₀))²)` over
latents `x₀` with noise `ε` at levels `σ` (one per latent), the conditioning
text fixed. Keeps autograd's graph. -/
def ditLoss (c : Dit.Config) (ts : Std.HashMap String TorchProof.Tensor) (H : Nat) (data : Array (FloatArray × FloatArray × Float))
    (ctx pooled : FloatArray) : IO TorchProof.Tensor := do
  let mut total ← Torch.ofArr ⟨#[0]⟩ #[]
  let mut count := 0
  for (x0, e, s) in data do
    let xs : FloatArray := ⟨(Array.range x0.size).map fun i => ((1 : Float) - s) * x0[i]! + s * e[i]!⟩
    let v ← Torch.ditVelocity c ts H xs (s * 1000) ctx pooled
    let tgt ← Torch.ofArr ⟨(Array.range x0.size).map fun i => e[i]! - x0[i]!⟩ #[c.outC * H, H]
    let d ← TorchProof.Tensor.sub v tgt
    total ← TorchProof.Tensor.add total (← TorchProof.Tensor.sum (← TorchProof.Tensor.mul d d))
    count := count + x0.size
  TorchProof.Tensor.mulScalar total (1 / count.toFloat)

/-- The same loss with `Dit.forward` on the host. -/
def ditLossRef (c : Dit.Config) (w : String → FloatArray) (H : Nat) (data : Array (FloatArray × FloatArray × Float))
    (ctx pooled : FloatArray) : Float := Id.run do
  let mut total := 0.0
  let mut count := 0
  for (x0, e, s) in data do
    total := total + Dit.fmLoss (fun xs => Dit.forward c w H H xs (s * 1000) ctx pooled) x0 e s * x0.size.toFloat
    count := count + x0.size
  return total / count.toFloat

/-- Train the random 3-layer SD3 transformer on autograd: the gradient of the
flow-matching loss against 5-point finite differences of `Dit.forward` for
24 weights spread over every tensor kind, then 100 steps of SGD (rate 0.3)
on 4 random latents at fixed noise and levels. Returns the gradient's error (relative to its largest
entry) and the loss before and after. -/
def ditTrain : IO (Float × Float × Float) := do
  let c := ditRandomConfig
  -- The fixture's weights are 4 times an initialisation's; train at the usual scale.
  let w0 := (← ditWeights c "../lmproof/test/sd3-random.safetensors").map fun _ a => (⟨a.data.map (· * 0.25)⟩ : FloatArray)
  let H := 8
  let n := c.inC * H * H
  let mut r : Model.Rng := ⟨77⟩
  let mut data := #[]
  for k in [0:4] do
    let mut x0 := FloatArray.emptyWithCapacity n
    let mut e := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, r1) := r.uniform
      let (u2, r2) := r1.uniform
      r := r2
      x0 := x0.push (2 * u - 1)
      e := e.push (2 * u2 - 1)
    data := data.push (x0, e, 0.2 + 0.2 * k.toFloat)
  let mut ctx := FloatArray.emptyWithCapacity (3 * c.jointDim)
  for _ in [0:3 * c.jointDim] do
    let (u, r1) := r.uniform
    r := r1
    ctx := ctx.push (2 * u - 1)
  let pooled : FloatArray := ⟨(Array.range c.pooledDim).map fun i => (i.toFloat - 4) / 5⟩
  -- The gradient against finite differences.
  let ts ← Torch.ditParams c (fun nm => w0.getD nm .empty) (grad := true)
  let loss ← ditLoss c ts H data ctx pooled
  loss.backward
  let names := (Lower.ditSpecs c).map (·.1)
  let mut errs := 0.0
  let mut big := 1e-300
  for k in [0:24] do
    let nm := names[(k * 7) % names.size]!
    let g ← (← (ts.getD nm (← Torch.ofArr ⟨#[0]⟩ #[1])).grad).toFloatArray
    let j := (k * 131) % g.size
    let base := w0.getD nm .empty
    let lossAt (dlt : Float) : Float :=
      let w' := w0.insert nm (base.set! j (base[j]! + dlt))
      ditLossRef c (fun nm => w'.getD nm .empty) H data ctx pooled
    let h := 1e-3
    let fd := (8 * (lossAt h - lossAt (-h)) - (lossAt (2 * h) - lossAt (-2 * h))) / (12 * h)
    errs := max errs (g[j]! - fd).abs
    big := max big g[j]!.abs
  -- SGD.
  let mut w := w0
  let l0 := ditLossRef c (fun nm => w0.getD nm .empty) H data ctx pooled
  for _ in [0:100] do
    let ts ← Torch.ditParams c (fun nm => w.getD nm .empty) (grad := true)
    (← ditLoss c ts H data ctx pooled).backward
    let mut w' := w
    for nm in names do
      let g ← (← (ts.getD nm (← Torch.ofArr ⟨#[0]⟩ #[1])).grad).toFloatArray
      let p := w.getD nm .empty
      w' := w'.insert nm ⟨(Array.range p.size).map fun i => p[i]! - 0.3 * g[i]!⟩
    w := w'
  let l1 := ditLossRef c (fun nm => w.getD nm .empty) H data ctx pooled
  return (errs / big, l0, l1)

def main : IO UInt32 := do
  let mut failures := 0
  -- 1 and 2: logits and gradients on random models.
  let mut worstLogits := 0.0
  let mut worstLoss := 0.0
  let mut worstGrad := 0.0
  for seed in [0:12] do
    let c := tiny (if seed % 3 == 0 then 4 else if seed % 3 == 1 then 2 else 1) (seed % 4 == 3)
    let ps := randParams c seed
    let (batch, n) := (2, 7)
    let ids := randTokens seed (batch * n) c.vocab
    let tgt := randTokens (seed + 1000) (batch * n) c.vocab
    let ref := logits c ps batch n ids
    let ts ← Torch.params c ps (grad := true)
    let l ← Lower.forward c (netOf c ts (← Torch.ofArr ⟨#[0]⟩ #[1])) batch n ids
    worstLogits := max worstLogits (relDiff (← l.toFloatArray) ref)
    let (refLoss, refGrad) := lossAndGrad c ps batch n ids tgt
    let loss ← Lower.loss c (netOf c ts (← Torch.ofArr ⟨#[0]⟩ #[1])) batch n ids tgt
    worstLoss := max worstLoss ((((← loss.toFloatArray)[0]!) - refLoss).abs / refLoss.abs)
    loss.backward
    for (t, g) in ts.zip refGrad do
      worstGrad := max worstGrad (relDiff (← (← t.grad).toFloatArray) g)
  IO.println s!"A1 on libtorch vs lmproof's kernels, 12 random models (MHA, GQA, MQA, tied): logits {sci worstLogits}, loss {sci worstLoss}, gradients {sci worstGrad} (relative)"
  if !(worstLogits < 1e-12 && worstLoss < 1e-12 && worstGrad < 1e-10) then
    IO.println "FAIL: A1 on libtorch"; failures := failures + 1
  -- 3: LoRA.
  let mut worstLora := 0.0
  let mut worstLoraGrad := 0.0
  for seed in [0:4] do
    let c := tiny 2 (seed % 2 == 1)
    let tgts := if seed < 2 then ["q_proj", "v_proj"] else Proj.all.map (·.name)
    let l : Lora.LoraConfig := { rank := 3, alpha := 6, targets := tgts }
    let base := randParams c seed
    let ad := Lora.random c l (seed + 7) 0.3
    let (batch, n) := (2, 5)
    let ids := randTokens seed (batch * n) c.vocab
    let tgt := randTokens (seed + 500) (batch * n) c.vocab
    let ref := Lora.logits c l base ad batch n ids
    let (_, refGrad) := Lora.lossAndGrad c l base ad batch n ids tgt
    let bt ← Torch.params c base
    let ats ← (Lora.specs c l).zip ad |>.mapM fun ((_, shape), a) => do
      (← Torch.ofArr a shape.toArray).setRequiresGrad true
    let ts := Lora.targets c l
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let adapter := fun (i : Nat) (p : Proj) =>
      (ts.findIdx? (·.index == c.index (.proj i p))).map fun k => (ats.getD (2 * k) z, ats.getD (2 * k + 1) z)
    let net := (netOf c bt (← Torch.ofArr ⟨#[0]⟩ #[1])).withAdapters l.rank l.scale adapter
    worstLora := max worstLora (relDiff (← (← Lower.forward c net batch n ids).toFloatArray) ref)
    (← Lower.loss c net batch n ids tgt).backward
    for (t, g) in ats.zip refGrad do
      worstLoraGrad := max worstLoraGrad (relDiff (← (← t.grad).toFloatArray) g)
  IO.println s!"LoRA on libtorch vs lmproof (q,v and all seven projections, tied and untied): logits {sci worstLora}, adapter gradients {sci worstLoraGrad} (relative)"
  if !(worstLora < 1e-12 && worstLoraGrad < 1e-10) then
    IO.println "FAIL: LoRA on libtorch"; failures := failures + 1
  -- MoE: small random Mixtrals against `Moe.logits`.
  let mut worstMoe := 0.0
  let mut worstRouter := 0.0
  for (nKv, E, k, seed) in [(4, 4, 2, 0), (2, 3, 1, 1), (1, 8, 2, 2), (2, 5, 3, 3)] do
    let (c, w) := tinyMoe nKv E k seed
    let ids := randTokens seed 14 c.base.vocab
    let (ref, refR) := Moe.logits c (fun nm => w.getD nm .empty) 2 7 ids
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in c.specs do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let (l, rs) ← Lower.forwardRouted c.base (Lower.Net.mixtral (m := IO) c fun nm => ts.getD nm z) 2 7 ids
    worstMoe := max worstMoe (relDiff (← l.toFloatArray) ref)
    for (r, want) in rs.zip refR do
      worstRouter := max worstRouter (relDiff (← r.toFloatArray) want)
  IO.println s!"MoE (A3) on libtorch vs lmproof, 4 small Mixtrals (3-8 experts, top 1-3): logits {sci worstMoe}, router logits {sci worstRouter} (relative)"
  if !(worstMoe < 1e-12 && worstRouter < 1e-12) then
    IO.println "FAIL: MoE on libtorch"; failures := failures + 1
  -- MLA (A4): random DeepSeek-style models and the tiny DeepSeek-V3.1.
  let mlaFwd := fun (c : Mla.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in c.specs do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let (l, rs) ← Lower.forwardMla c (fun nm => ts.getD nm z) batch n ids
    return (← l.toFloatArray, ← rs.mapM (·.toFloatArray))
  let worstMla ← mlaRandom mlaFwd
  IO.println s!"MLA (A4) on libtorch vs lmproof, 6 random DeepSeek-style models (absorbed, as multi-query attention over latents): {sci worstMla} (relative)"
  if !(worstMla < 1e-12) then IO.println "FAIL: MLA on libtorch"; failures := failures + 1
  match ← tinyDeepseek "../lmproof" mlaFwd with
  | some (rl, lg, lse, same) =>
    IO.println s!"tiny DeepSeek-V3.1 on libtorch vs PyTorch float64: router logits {sci rl}, logits {sci lg} (relative), log-sum-exp {sci lse}; 12 greedy tokens the same: {same}"
    if !(rl < 1e-12 && lg < 1e-12 && lse < 1e-11 && same) then
      IO.println "FAIL: tiny DeepSeek on libtorch"; failures := failures + 1
  | none => IO.println "tiny DeepSeek-V3.1: skipped (run ../lmproof/scripts/fetch-tinydeepseek.sh to fetch it)"
  -- BERT (A5): random models and BERT-Tiny.
  let bertFwd := fun (c : Bert.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in c.specs do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    (← Lower.forwardBert c (fun nm => ts.getD nm z) batch n ids).toFloatArray
  let worstBert ← bertRandom bertFwd
  IO.println s!"BERT (A5) on libtorch vs lmproof, 6 random encoders: masked-LM logits {sci worstBert} (relative)"
  if !(worstBert < 1e-12) then IO.println "FAIL: BERT on libtorch"; failures := failures + 1
  match ← bertTiny "../lmproof" bertFwd with
  | some (lg, lse, top) =>
    IO.println s!"BERT-Tiny on libtorch vs PyTorch float64: logits {sci lg} (relative), log-sum-exp {sci lse}; top 5 at [MASK] the same: {top}"
    if !(lg < 1e-12 && lse < 1e-11 && top) then IO.println "FAIL: BERT-Tiny on libtorch"; failures := failures + 1
  | none => IO.println "BERT-Tiny: skipped (run ../lmproof/scripts/fetch-berttiny.sh to fetch it)"
  -- ViT (A6): random models and ViT-Tiny.
  let vitFwd := fun (c : Vit.Config) (w : Std.HashMap String FloatArray) (batch : Nat) (px : FloatArray) => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in Lower.lowerSpecs c do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let g := c.grid
    let pt ← Torch.ofArr px #[batch * g.C * g.H * g.Gw, g.p]
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    (← Lower.forwardVit c (fun nm => ts.getD nm z) batch pt).toFloatArray
  let worstVit ← vitRandom vitFwd
  IO.println s!"ViT (A6) on libtorch vs lmproof, 6 random models: logits {sci worstVit} (relative)"
  if !(worstVit < 1e-12) then IO.println "FAIL: ViT on libtorch"; failures := failures + 1
  match ← vitTiny "../lmproof" vitFwd with
  | some (lg, top) =>
    IO.println s!"ViT-Tiny on libtorch vs PyTorch float64: logits {sci lg} (relative); top 5 the same: {top}"
    if !(lg < 1e-12 && top) then IO.println "FAIL: ViT-Tiny on libtorch"; failures := failures + 1
  | none => IO.println "ViT-Tiny: skipped (run ../lmproof/scripts/fetch-vittiny.sh to fetch it)"
  -- CLIP (A7): random models and TinyCLIP.
  let clipFwd : ClipFwd := fun c w batch px nt n ids => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in Lower.clipLowerSpecs c do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let g := c.grid
    let pt ← Torch.ofArr px #[batch * g.C * g.H * g.Gw, g.p]
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let wf := fun nm => ts.getD nm z
    let i ← (← Lower.imageTower c wf batch pt).toFloatArray
    let t ← (← Lower.textTower c wf nt n ids).toFloatArray
    return (i, t)
  let (wi, wt) ← clipRandom clipFwd
  IO.println s!"CLIP (A7) on libtorch vs lmproof, 6 random models: image embeddings {sci wi}, text embeddings {sci wt} (relative)"
  if !(wi < 1e-12 && wt < 1e-12) then IO.println "FAIL: CLIP on libtorch"; failures := failures + 1
  match ← clipTiny "../lmproof" clipFwd with
  | some (ei, et, el, eloss, picks) =>
    IO.println s!"TinyCLIP on libtorch vs PyTorch float64: image embeddings {sci ei}, text embeddings {sci et}, logits {sci el} (relative), loss {sci eloss} relative; each picture picks its caption: {picks}"
    if !(ei < 1e-12 && et < 1e-12 && el < 1e-12 && eloss < 1e-9 && picks) then
      IO.println "FAIL: TinyCLIP on libtorch"; failures := failures + 1
  | none => IO.println "TinyCLIP: skipped (run ../lmproof/scripts/fetch-tinyclip.sh to fetch it)"
  -- Mamba (A8): random models and Mamba-130M.
  let mambaFwd := fun (c : Mamba.Config) (w : Std.HashMap String FloatArray) (ids : Array Nat) => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape) in Lower.mambaSpecs c do
      ts := ts.insert nm (← Torch.ofArr (w.getD nm .empty) shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    (← Lower.forwardMamba c (fun nm => ts.getD nm z) ids).toFloatArray
  let worstMamba ← mambaRandom mambaFwd
  IO.println s!"Mamba (A8) on libtorch vs lmproof, 6 random models: logits {sci worstMamba} (relative)"
  if !(worstMamba < 1e-12) then IO.println "FAIL: Mamba on libtorch"; failures := failures + 1
  match ← mamba130m "../lmproof" mambaFwd with
  | some e =>
    IO.println s!"Mamba-130M on libtorch vs PyTorch float64: logits {sci e} (relative)"
    if !(e < 1e-12) then IO.println "FAIL: Mamba-130M on libtorch"; failures := failures + 1
  | none => IO.println "Mamba-130M: skipped (run ../lmproof/scripts/fetch-mamba130m.sh to fetch it)"
  -- Gated DeltaNet (A9): random models and Qwen3.5-0.8B's first 4 layers.
  let qwenFwd := fun (c : Qwen35.Config) (pw : Array (String × List Nat × FloatArray)) (ids : Array Nat) => do
    let mut ts : Std.HashMap String Tensor := {}
    for (nm, shape, v) in pw do
      ts := ts.insert nm (← Torch.ofArr v shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    (← Lower.forwardQwen35 c (fun nm => ts.getD nm z) ids).toFloatArray
  let worstQwen ← qwenRandom qwenFwd Lower.qwenWeights
  IO.println s!"Gated DeltaNet (A9) on libtorch vs lmproof, 6 random Qwen3.5-style models: logits {sci worstQwen} (relative)"
  if !(worstQwen < 1e-12) then IO.println "FAIL: Gated DeltaNet on libtorch"; failures := failures + 1
  match ← qwen35Prefix "../lmproof" qwenFwd Lower.qwenWeights with
  | some e =>
    IO.println s!"Qwen3.5-0.8B-Base, first 4 layers, on libtorch vs PyTorch float64: logits {sci e} (relative)"
    if !(e < 1e-12) then IO.println "FAIL: Qwen3.5 on libtorch"; failures := failures + 1
  | none => IO.println "Qwen3.5: skipped (run ../lmproof/scripts/fetch-qwen35.sh to fetch it)"
  -- SD3's transformer (A10), against diffusers.
  let ditMk := fun (c : Dit.Config) (w : Std.HashMap String FloatArray) => do
    let ts ← Torch.ditParams c (fun nm => w.getD nm .empty)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let run : DitRun := {
      velocity := fun H x t ctx pooled => do (← Torch.ditVelocity c ts H x t ctx pooled).toFloatArray
      guided := fun H g x t cU pU cC pC => do
        let m := cU.size / c.jointDim
        let p := c.patch
        let r ← Lower.guidedDit c (fun nm => ts.getD nm z) H H m g (← Torch.ofArr x #[c.inC * H * (H / p), p])
          (← Torch.ofArr (Dit.timestepEmb t) #[1, 256]) (← Torch.ofArr cU #[m, c.jointDim])
          (← Torch.ofArr pU #[1, c.pooledDim]) (← Torch.ofArr cC #[m, c.jointDim]) (← Torch.ofArr pC #[1, c.pooledDim])
        r.toFloatArray }
    pure run
  for (what, eV, eSm, eL) in ← ditModels "../lmproof" ditMk do
    IO.println s!"{what} on libtorch vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative)"
    if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println s!"FAIL: {what} on libtorch"; failures := failures + 1
  -- Flow-matching training (A10) on autograd.
  let (eG, l0, l1) ← ditTrain
  IO.println s!"flow-matching training on libtorch's autograd, the random 3-layer SD3 transformer: gradient vs finite differences of Dit.forward {sci eG} (relative to the largest); 100 SGD steps on 4 latents: loss {sci l0} → {sci l1}"
  if !(eG < 1e-7 && l1 < 0.5 * l0) then IO.println "FAIL: DiT training on libtorch"; failures := failures + 1
  -- The FNO (A11), against neuraloperator.
  let fnoFwd : FnoFwd := fun c pw N M x => do
    let mut ts : Std.HashMap String TorchProof.Tensor := {}
    for (nm, shape, v) in pw do ts := ts.insert nm (← Torch.ofArr v shape.toArray)
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let xt ← Torch.ofArr (Lower.transposeArr c.inC (N * M) x) #[N * M, c.inC]
    (← Lower.forwardFno c (fun nm => ts.getD nm z) N M xt).toFloatArray
  for (what, e) in ← fnoModels "../lmproof" Lower.fnoWeights fnoFwd do
    IO.println s!"FNO (A11) on libtorch, {what}, vs neuraloperator float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: FNO on libtorch ({what})"; failures := failures + 1
  -- The VN-EGNN (A12), against owkin's code.
  for (what, e) in ← egnnModels "../lmproof" Torch.egnnForward do
    IO.println s!"owkin's VN-EGNN (A12) on libtorch, {what}, vs owkin's code float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: VN-EGNN on libtorch ({what})"; failures := failures + 1
  -- The Evoformer block (A13), against transformers.
  for (what, e) in ← evoModels "../lmproof" Lower.evoWeights Torch.evoForward do
    IO.println s!"ESMFold's first trunk block (A13) on libtorch, {what}, vs transformers float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: Evoformer block on libtorch ({what})"; failures := failures + 1
  -- 4: SmolLM2-135M.
  let dir := "../lmproof/.lake/smollm2"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Hf.loadConfig s!"{dir}/config.json"
    let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
    let ps ← Hf.loadWeights c s!"{dir}/model.safetensors"
    let some ids := tok.encode "The Lean theorem prover is a programming language and"
      | throw (IO.userError "prompt does not encode")
    let ids := ids.toArray
    let t0 ← IO.monoMsNow
    let ref := logits c ps 1 ids.size ids
    let t1 ← IO.monoMsNow
    let ts ← Torch.params c ps
    let t2 ← IO.monoMsNow
    let out ← (← Lower.forward c (netOf c ts (← Torch.ofArr ⟨#[0]⟩ #[1])) 1 ids.size ids).toFloatArray
    let t3 ← IO.monoMsNow
    let d := relDiff out ref
    IO.println s!"SmolLM2-135M on libtorch, {ids.size} tokens: logits vs lmproof {sci d} (relative); lmproof {t1 - t0} ms, libtorch {t3 - t2} ms"
    if !(d < 1e-12) then IO.println "FAIL: SmolLM2 on libtorch"; failures := failures + 1
    -- 5: the ARC-Easy eval on libtorch, against PyTorch's recorded scores.
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let r ← arcEasy c tok "../lmproof" fun batch n ids => do
      (← Lower.forward c (netOf c ts z) batch n ids).toFloatArray
    IO.println (r.summary "libtorch")
    if !(r.worstLl < 1e-9) then IO.println "FAIL: eval on libtorch"; failures := failures + 1
  else
    IO.println "SmolLM2-135M: skipped (run ../lmproof/scripts/fetch-smollm2.sh to fetch it)"
  -- 5: TinyMixtral-4x248M-MoE.
  let dir := "../lmproof/.lake/tinymixtral"
  if ← System.FilePath.pathExists s!"{dir}/model-00001-of-00001.safetensors" then
    let c ← Moe.loadConfig s!"{dir}/config.json"
    let ts ← do
      let file ← Safetensors.load s!"{dir}/model-00001-of-00001.safetensors"
      let mut ts : Std.HashMap String Tensor := {}
      for (nm, shape) in c.specs do
        let some t := file.get? nm | throw (IO.userError s!"TinyMixtral has no {nm}")
        ts := ts.insert nm (← Torch.ofArr t.data shape.toArray)
      pure ts
    let fx ← Safetensors.load "../lmproof/test/tinymixtral.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let ids := (get "ids").data.map (·.toUInt64.toNat)
    let b := c.base
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let net := Lower.Net.mixtral (m := IO) c fun nm => ts.getD nm z
    let t0 ← IO.monoMsNow
    let (lt, rs) ← Lower.forwardRouted b net 1 ids.size ids
    let l ← lt.toFloatArray
    let t1 ← IO.monoMsNow
    let wantRl := get "router_logits"
    let mut worstRl := 0.0
    for (r, i) in rs.zipIdx do
      let seg : FloatArray := ⟨wantRl.data.extract (i * ids.size * c.experts) ((i + 1) * ids.size * c.experts)⟩
      worstRl := max worstRl (relDiff (← r.toFloatArray) seg)
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let want := get "logits"
    let lse := get "lse"
    let mut worstL := 0.0
    let mut scale := 1e-300
    let mut worstLse := 0.0
    for r in [0:ids.size] do
      for (col, j) in cols.zipIdx do
        worstL := max worstL (l[r * b.vocab + col]! - want[r * cols.size + j]!).abs
        scale := max scale want[r * cols.size + j]!.abs
      let mut mx := -1e300
      for v in [0:b.vocab] do mx := max mx l[r * b.vocab + v]!
      let mut zs := 0.0
      for v in [0:b.vocab] do zs := zs + Float.exp (l[r * b.vocab + v]! - mx)
      worstLse := max worstLse ((mx + Float.log zs) - lse[r]!).abs
    let greedy := (get "greedy").data.map (·.toUInt64.toNat)
    let mut seq := ids
    while seq.size < greedy.size do
      let l ← (← Lower.forward b net 1 seq.size seq).toFloatArray
      let r := seq.size - 1
      let mut best := 0
      for v in [0:b.vocab] do
        if l[r * b.vocab + v]! > l[r * b.vocab + best]! then best := v
      seq := seq.push best
    let t2 ← IO.monoMsNow
    IO.println s!"TinyMixtral-4x248M-MoE on libtorch, {ids.size} tokens, vs PyTorch float64: router logits {sci worstRl}, logits {sci (worstL / scale)} (relative), log-sum-exp {sci worstLse}; {t1 - t0} ms; greedy {greedy.size - ids.size} tokens same: {seq == greedy} ({t2 - t1} ms)"
    if !(worstRl < 1e-12 && worstL / scale < 1e-12 && worstLse < 1e-11 && seq == greedy) then
      IO.println "FAIL: TinyMixtral on libtorch"; failures := failures + 1
  else
    IO.println "TinyMixtral-4x248M-MoE: skipped (run ../lmproof/scripts/fetch-tinymixtral.sh to fetch it)"
  if failures == 0 then IO.println "all lmproof-torch checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
