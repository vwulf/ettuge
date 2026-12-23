import LMProofJax
import LMProof.Lora
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.BackendCheck
import LMProof.Moe
import LMProof.MlaLower
import LMProofJax.Bert
import LMProof.ClipLower
import LMProofJax.Mamba
import LMProofJax.DeltaNet
import LMProofJax.Dit
import LMProofJax.Fno
import LMProofJax.Egnn
import LMProofJax.Evoformer

/-!
`lmproof-jax-check`: lmproof's models traced to StableHLO (`LMProof.Jax.ops`)
and run on XLA's CPU client, against lmproof's own kernels. Exits non-zero on
a failure.

1. **A1**: logits on random models (GQA, MHA, MQA, tied), over several seeds.
2. **Gradients**: the mean cross-entropy and the gradient of every parameter,
   traced as one program (`Jax.grad`), against lmproof's tape.
3. **LoRA**: logits with adapters and the adapters' gradients against
   `Lora.logits` and `Lora.lossAndGrad`; then **MoE** (A3): small random
   Mixtrals' logits and router logits against `Moe.logits` (forward only);
   **BERT** (A5): random encoders against `Bert.mlmLogits` and BERT-Tiny
   against PyTorch when `../lmproof/.lake/berttiny` exists; **ViT** (A6):
   random models against `Vit.logits` and ViT-Tiny against PyTorch when
   `../lmproof/.lake/vittiny` exists; **CLIP** (A7): both towers of random
   models against `Clip`'s and TinyCLIP against PyTorch when
   `../lmproof/.lake/tinyclip` exists; **Mamba** (A8): random models against
   `Mamba.logits` and Mamba-130M against PyTorch when
   `../lmproof/.lake/mamba130m` exists; **Gated DeltaNet** (A9): random
   Qwen3.5-style models against `Qwen35.logits` and the first 4 layers of
   Qwen3.5-0.8B-Base against PyTorch when `../lmproof/.lake/qwen35` exists;
   **SD3's transformer** (A10): a random 3-layer model and tiny-sd3-pipe
   against diffusers' float64 run (velocity, 4 guided steps, loss);
   the **FNO** (A11): a small random one and The Well's trained one against
   neuraloperator's float64 run, the DFT as matrices for the kept modes;
   owkin's **VN-EGNN** (A12) against owkin's code, the scatters as products;
   **ESMFold's first trunk block** (A13, the Evoformer) against transformers;
   and **MLA** (A4): random DeepSeek-style models against `Mla.logits`, and
   the tiny DeepSeek-V3.1 against PyTorch when `../lmproof/.lake/tinydeepseek`
   exists (forward only).
4. **SmolLM2-135M**, when `../lmproof/.lake/smollm2` exists: logits on a
   prompt against lmproof's forward pass, both timed; then
5. the ARC-Easy eval on XLA against PyTorch's recorded log-likelihoods.
-/

open LMProof LMProof.Model LMProof.Check LMProof.BackendCheck LMProof.Jax

def plain (c : Config) (ws : Array Val) : Lower.Net B Val := Lower.Net.ofParams c ws

/-- The logits of `batch` sequences of `n` tokens, as one XLA program. -/
def logitsOnXla (c : Config) (ps : Params) (batch n : Nat) (ids : Array Nat) : IO FloatArray := do
  let r ← run do
    let ws ← params c ps
    return [← Lower.forward c (plain c ws) batch n ids]
  return r.getD 0 .empty

def main : IO UInt32 := do
  let mut failures := 0
  -- 1 and 2: logits, loss and gradients on random models.
  let mut worstLogits := 0.0
  let mut worstLoss := 0.0
  let mut worstGrad := 0.0
  for seed in [0:12] do
    let c := tiny (if seed % 3 == 0 then 4 else if seed % 3 == 1 then 2 else 1) (seed % 4 == 3)
    let ps := randParams c seed
    let (batch, n) := (2, 7)
    let ids := randTokens seed (batch * n) c.vocab
    let tgt := randTokens (seed + 1000) (batch * n) c.vocab
    worstLogits := max worstLogits (relDiff (← logitsOnXla c ps batch n ids) (logits c ps batch n ids))
    let (refLoss, refGrad) := lossAndGrad c ps batch n ids tgt
    let outs ← run do
      let ws ← params c ps
      let l ← Lower.loss c (plain c ws) batch n ids tgt
      return l :: (← grad l ws.toList)
    worstLoss := max worstLoss ((outs[0]![0]! - refLoss).abs / refLoss.abs)
    for (g, want) in (outs.extract 1 outs.size).zip refGrad do
      worstGrad := max worstGrad (relDiff g want)
  IO.println s!"A1 on XLA vs lmproof's kernels, 12 random models (MHA, GQA, MQA, tied): logits {sci worstLogits}, loss {sci worstLoss}, gradients {sci worstGrad} (relative)"
  if !(worstLogits < 1e-12 && worstLoss < 1e-12 && worstGrad < 1e-10) then
    IO.println "FAIL: A1 on XLA"; failures := failures + 1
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
    let ts := Lora.targets c l
    let outs ← run do
      let ws ← params c base
      let ats ← (Lora.specs c l).zip ad |>.mapM fun ((_, shape), a) => arg shape a
      let adapter := fun (i : Nat) (p : Proj) =>
        (ts.findIdx? (·.index == c.index (.proj i p))).map fun k => (ats[2 * k]!, ats[2 * k + 1]!)
      let net := (plain c ws).withAdapters l.rank l.scale adapter
      let y ← Lower.forward c net batch n ids
      let loss ← Lower.loss c net batch n ids tgt
      return y :: (← grad loss ats.toList)
    worstLora := max worstLora (relDiff outs[0]! ref)
    for (g, want) in (outs.extract 1 outs.size).zip refGrad do
      worstLoraGrad := max worstLoraGrad (relDiff g want)
  IO.println s!"LoRA on XLA vs lmproof (q,v and all seven projections, tied and untied): logits {sci worstLora}, adapter gradients {sci worstLoraGrad} (relative)"
  if !(worstLora < 1e-12 && worstLoraGrad < 1e-10) then
    IO.println "FAIL: LoRA on XLA"; failures := failures + 1
  -- MoE: small random Mixtrals against `Moe.logits`.
  let mut worstMoe := 0.0
  let mut worstRouter := 0.0
  for (nKv, E, k, seed) in [(4, 4, 2, 0), (2, 3, 1, 1), (1, 8, 2, 2), (2, 5, 3, 3)] do
    let (c, w) := tinyMoe nKv E k seed
    let ids := randTokens seed 14 c.base.vocab
    let (ref, refR) := Moe.logits c (fun nm => w.getD nm .empty) 2 7 ids
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in c.specs do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      let (l, rs) ← Lower.forwardRouted c.base (Lower.Net.mixtral c fun nm => vs.getD nm default) 2 7 ids
      return l :: rs.toList
    worstMoe := max worstMoe (relDiff (outs.getD 0 .empty) ref)
    for (r, want) in (outs.extract 1 outs.size).zip refR do
      worstRouter := max worstRouter (relDiff r want)
  IO.println s!"MoE (A3) on XLA vs lmproof, 4 small Mixtrals (3-8 experts, top 1-3): logits {sci worstMoe}, router logits {sci worstRouter} (relative)"
  if !(worstMoe < 1e-12 && worstRouter < 1e-12) then
    IO.println "FAIL: MoE on XLA"; failures := failures + 1
  -- MLA (A4): random DeepSeek-style models and the tiny DeepSeek-V3.1.
  let mlaFwd := fun (c : Mla.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in c.specs do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      let (l, rs) ← Lower.forwardMla c (fun nm => vs.getD nm default) batch n ids
      return l :: rs.toList
    return (outs.getD 0 .empty, outs.extract 1 outs.size)
  let worstMla ← mlaRandom mlaFwd
  IO.println s!"MLA (A4) on XLA vs lmproof, 6 random DeepSeek-style models (absorbed, as multi-query attention over latents; routing as ranks): {sci worstMla} (relative)"
  if !(worstMla < 1e-12) then IO.println "FAIL: MLA on XLA"; failures := failures + 1
  match ← tinyDeepseek "../lmproof" mlaFwd with
  | some (rl, lg, lse, same) =>
    IO.println s!"tiny DeepSeek-V3.1 on XLA vs PyTorch float64: router logits {sci rl}, logits {sci lg} (relative), log-sum-exp {sci lse}; 12 greedy tokens the same: {same}"
    if !(rl < 1e-12 && lg < 1e-12 && lse < 1e-11 && same) then
      IO.println "FAIL: tiny DeepSeek on XLA"; failures := failures + 1
  | none => IO.println "tiny DeepSeek-V3.1: skipped (run ../lmproof/scripts/fetch-tinydeepseek.sh to fetch it)"
  -- BERT (A5): random encoders and BERT-Tiny.
  let bertFwd := fun (c : Bert.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in c.specs do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      return [← Lower.forwardBert c (fun nm => vs.getD nm default) batch n ids]
    return outs.getD 0 .empty
  let worstBert ← bertRandom bertFwd
  IO.println s!"BERT (A5) on XLA vs lmproof, 6 random encoders: masked-LM logits {sci worstBert} (relative)"
  if !(worstBert < 1e-12) then IO.println "FAIL: BERT on XLA"; failures := failures + 1
  match ← bertTiny "../lmproof" bertFwd with
  | some (lg, lse, top) =>
    IO.println s!"BERT-Tiny on XLA vs PyTorch float64: logits {sci lg} (relative), log-sum-exp {sci lse}; top 5 at [MASK] the same: {top}"
    if !(lg < 1e-12 && lse < 1e-11 && top) then IO.println "FAIL: BERT-Tiny on XLA"; failures := failures + 1
  | none => IO.println "BERT-Tiny: skipped (run ../lmproof/scripts/fetch-berttiny.sh to fetch it)"
  -- ViT (A6): random models and ViT-Tiny.
  let vitFwd := fun (c : Vit.Config) (w : Std.HashMap String FloatArray) (batch : Nat) (px : FloatArray) => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in Lower.lowerSpecs c do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      let g := c.grid
      let pv ← arg [batch * g.C * g.H * g.Gw, g.p] px
      return [← Lower.forwardVit c (fun nm => vs.getD nm default) batch pv]
    return outs.getD 0 .empty
  let worstVit ← vitRandom vitFwd
  IO.println s!"ViT (A6) on XLA vs lmproof, 6 random models: logits {sci worstVit} (relative)"
  if !(worstVit < 1e-12) then IO.println "FAIL: ViT on XLA"; failures := failures + 1
  match ← vitTiny "../lmproof" vitFwd with
  | some (lg, top) =>
    IO.println s!"ViT-Tiny on XLA vs PyTorch float64: logits {sci lg} (relative); top 5 the same: {top}"
    if !(lg < 1e-12 && top) then IO.println "FAIL: ViT-Tiny on XLA"; failures := failures + 1
  | none => IO.println "ViT-Tiny: skipped (run ../lmproof/scripts/fetch-vittiny.sh to fetch it)"
  -- CLIP (A7): random models and TinyCLIP.
  let clipFwd : ClipFwd := fun c w batch px nt n ids => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in Lower.clipLowerSpecs c do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      let g := c.grid
      let pv ← arg [batch * g.C * g.H * g.Gw, g.p] px
      let wf := fun nm => vs.getD nm default
      return [← Lower.imageTower c wf batch pv, ← Lower.textTower c wf nt n ids]
    return (outs.getD 0 .empty, outs.getD 1 .empty)
  let (wi, wt) ← clipRandom clipFwd
  IO.println s!"CLIP (A7) on XLA vs lmproof, 6 random models: image embeddings {sci wi}, text embeddings {sci wt} (relative)"
  if !(wi < 1e-12 && wt < 1e-12) then IO.println "FAIL: CLIP on XLA"; failures := failures + 1
  match ← clipTiny "../lmproof" clipFwd with
  | some (ei, et, el, eloss, picks) =>
    IO.println s!"TinyCLIP on XLA vs PyTorch float64: image embeddings {sci ei}, text embeddings {sci et}, logits {sci el} (relative), loss {sci eloss} relative; each picture picks its caption: {picks}"
    if !(ei < 1e-12 && et < 1e-12 && el < 1e-12 && eloss < 1e-9 && picks) then
      IO.println "FAIL: TinyCLIP on XLA"; failures := failures + 1
  | none => IO.println "TinyCLIP: skipped (run ../lmproof/scripts/fetch-tinyclip.sh to fetch it)"
  -- Mamba (A8): random models and Mamba-130M.
  let mambaFwd := fun (c : Mamba.Config) (w : Std.HashMap String FloatArray) (ids : Array Nat) => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape) in Lower.mambaSpecs c do
        vs := vs.insert nm (← arg shape (w.getD nm .empty))
      return [← Lower.forwardMamba c (fun nm => vs.getD nm default) ids]
    return outs.getD 0 .empty
  let worstMamba ← mambaRandom mambaFwd
  IO.println s!"Mamba (A8) on XLA vs lmproof, 6 random models: logits {sci worstMamba} (relative)"
  if !(worstMamba < 1e-12) then IO.println "FAIL: Mamba on XLA"; failures := failures + 1
  match ← mamba130m "../lmproof" mambaFwd with
  | some e =>
    IO.println s!"Mamba-130M on XLA vs PyTorch float64: logits {sci e} (relative)"
    if !(e < 1e-12) then IO.println "FAIL: Mamba-130M on XLA"; failures := failures + 1
  | none => IO.println "Mamba-130M: skipped (run ../lmproof/scripts/fetch-mamba130m.sh to fetch it)"
  -- Gated DeltaNet (A9): random models and Qwen3.5-0.8B's first 4 layers.
  let qwenFwd := fun (c : Qwen35.Config) (pw : Array (String × List Nat × FloatArray)) (ids : Array Nat) => do
    let outs ← run do
      let mut vs : Std.HashMap String Val := {}
      for (nm, shape, v) in pw do
        vs := vs.insert nm (← arg shape v)
      return [← Lower.forwardQwen35 c (fun nm => vs.getD nm default) ids]
    return outs.getD 0 .empty
  let worstQwen ← qwenRandom qwenFwd Lower.qwenWeights
  IO.println s!"Gated DeltaNet (A9) on XLA vs lmproof, 6 random Qwen3.5-style models: logits {sci worstQwen} (relative)"
  if !(worstQwen < 1e-12) then IO.println "FAIL: Gated DeltaNet on XLA"; failures := failures + 1
  match ← qwen35Prefix "../lmproof" qwenFwd Lower.qwenWeights with
  | some e =>
    IO.println s!"Qwen3.5-0.8B-Base, first 4 layers, on XLA vs PyTorch float64: logits {sci e} (relative)"
    if !(e < 1e-12) then IO.println "FAIL: Qwen3.5 on XLA"; failures := failures + 1
  | none => IO.println "Qwen3.5: skipped (run ../lmproof/scripts/fetch-qwen35.sh to fetch it)"
  -- SD3's transformer (A10), against diffusers.
  for (what, eV, eSm, eL) in ← ditModels "../lmproof" fun c w => pure (Jax.ditRun c w) do
    IO.println s!"{what} on XLA vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative)"
    if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println s!"FAIL: {what} on XLA"; failures := failures + 1
  -- The FNO (A11), against neuraloperator.
  for (what, e) in ← fnoModels "../lmproof" Lower.fnoWeights Jax.fnoFwd do
    IO.println s!"FNO (A11) on XLA, {what}, vs neuraloperator float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: FNO on XLA ({what})"; failures := failures + 1
  -- The VN-EGNN (A12), against owkin's code.
  for (what, e) in ← egnnModels "../lmproof" Jax.egnnFwd do
    IO.println s!"owkin's VN-EGNN (A12) on XLA, {what}, vs owkin's code float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: VN-EGNN on XLA ({what})"; failures := failures + 1
  -- The Evoformer block (A13), against transformers.
  for (what, e) in ← evoModels "../lmproof" Lower.evoWeights Jax.evoFwd do
    IO.println s!"ESMFold's first trunk block (A13) on XLA, {what}, vs transformers float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: Evoformer block on XLA ({what})"; failures := failures + 1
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
    let out ← logitsOnXla c ps 1 ids.size ids
    let t2 ← IO.monoMsNow
    let _ ← logitsOnXla c ps 1 ids.size ids
    let t3 ← IO.monoMsNow
    let d := relDiff out ref
    IO.println s!"SmolLM2-135M on XLA, {ids.size} tokens: logits vs lmproof {sci d} (relative); lmproof {t1 - t0} ms, XLA {t2 - t1} ms with compiling, {t3 - t2} ms compiled"
    if !(d < 1e-12) then IO.println "FAIL: SmolLM2 on XLA"; failures := failures + 1
    -- 5: the ARC-Easy eval on XLA. Lengths round up to a multiple of 32, so
    -- a few programs are compiled, not one per question.
    let r ← arcEasy c tok "../lmproof" (logitsOnXla c ps) (pad := fun n => (n + 31) / 32 * 32)
    IO.println (r.summary "XLA")
    if !(r.worstLl < 1e-9) then IO.println "FAIL: eval on XLA"; failures := failures + 1
  else
    IO.println "SmolLM2-135M: skipped (run ../lmproof/scripts/fetch-smollm2.sh to fetch it)"
  if failures == 0 then IO.println "all lmproof-jax checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
