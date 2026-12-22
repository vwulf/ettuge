import LMProofTorch
import LMProof.Lora
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.Check
import LMProof.Eval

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

open LMProof LMProof.Model LMProof.Check TorchProof

/-- The largest entrywise difference, relative to the largest entry of `b`. -/
def relDiff (a b : FloatArray) : Float := Id.run do
  let mut d : Float := 0
  let mut m : Float := 1e-300
  for i in [0:b.size] do
    d := max d (Float.abs (a[i]! - b[i]!))
    m := max m (Float.abs b[i]!)
  return if a.size == b.size then d / m else 1e300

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
    let items ← Eval.loadItems "../lmproof/test/evals/arc-easy-100.jsonl"
    let fx ← Safetensors.load "../lmproof/test/evals/smollm2-scores.safetensors"
    let some want := (fx.get? "loglik").map (·.data) | throw (IO.userError "no loglik")
    let z ← Torch.ofArr ⟨#[0]⟩ #[1]
    let t4 ← IO.monoMsNow
    let mut off := 0
    let mut worstLl := 0.0
    let mut acc := 0
    let mut accNorm := 0
    for it in items do
      let some ctx := tok.encode it.context | throw (IO.userError "context does not encode")
      let mut lls := #[]
      for ch in it.choices do
        let some whole := tok.encode (it.context ++ ch) | throw (IO.userError "choice does not encode")
        let whole := whole.toArray
        let ls ← (← Lower.forward c (netOf c ts z) 1 whole.size whole).toFloatArray
        let mut ll := 0.0
        for k in [ctx.length:whole.size] do
          ll := ll + Eval.logProb ⟨ls.data.extract ((k - 1) * c.vocab) (k * c.vocab)⟩ whole[k]!
        lls := lls.push ll
      for (a, j) in lls.zipIdx do worstLl := max worstLl (a - want[off + j]!).abs
      off := off + lls.size
      let (a, b) := Eval.judge it lls
      if a then acc := acc + 1
      if b then accNorm := accNorm + 1
    let t5 ← IO.monoMsNow
    IO.println s!"ARC-Easy, {items.size} questions on libtorch: acc {fmt (acc.toFloat / items.size.toFloat)}, acc_norm {fmt (accNorm.toFloat / items.size.toFloat)}, log-likelihoods vs PyTorch {sci worstLl}, in {t5 - t4} ms"
    if !(worstLl < 1e-9) then IO.println "FAIL: eval on libtorch"; failures := failures + 1
  else
    IO.println "SmolLM2-135M: skipped (run ../lmproof/scripts/fetch-smollm2.sh to fetch it)"
  if failures == 0 then IO.println "all lmproof-torch checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
