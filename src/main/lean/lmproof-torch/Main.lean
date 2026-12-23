import LMProofTorch
import LMProof.Lora
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.Check
import LMProof.Eval
import LMProof.BackendCheck

/-!
`lmproof-torch-check`: lmproof's models on libtorch (`LMProof.Torch.ops`)
against lmproof's own kernels. Exits non-zero on a failure.

1. **A1**: logits on random models (GQA, MHA, tied), over several seeds.
2. **Gradients**: the mean cross-entropy, differentiated by torch's autograd,
   against lmproof's tape (`Model.lossAndGrad`), every parameter.
3. **LoRA**: logits with adapters and the adapters' gradients against
   `Lora.logits` and `Lora.lossAndGrad`.
4. **SmolLM2-135M**, when `../lmproof/.lake/smollm2` exists: logits on a
   prompt against lmproof's forward pass, and both timed.
-/

open LMProof LMProof.Model LMProof.Check LMProof.BackendCheck TorchProof

/-- The plain `Net` over torch tensors. -/
def netOf (c : Config) (ts : Array Tensor) (z : Tensor) : Lower.Net IO Tensor :=
  .plain fun p => ts.getD (c.index p) z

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
  if failures == 0 then IO.println "all lmproof-torch checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
