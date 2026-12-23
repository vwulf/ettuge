import LMProofTile
import LMProof.Lora
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.BackendCheck
import LMProof.Moe
import LMProof.MlaLower
import LMProofTile.Bert
import LMProof.ClipLower
import LMProofTile.Mamba
import LMProofTile.DeltaNet
import LMProofTile.Dit
import LMProofTile.Fno
import LMProofTile.Egnn
import LMProofTile.Evoformer

/-!
`lmproof-tile-check`: lmproof's models as tileproof kernel launches
(`LMProof.Tile.ops`), run in tileproof's Lean interpreter, against lmproof's own
kernels. Exits non-zero on a failure.

1. **A1**: logits and loss on random models (GQA, MHA, MQA, tied).
2. **LoRA**: logits with adapters on q,v and on all seven projections; then
   **MoE** (A3): small random Mixtrals' logits and router logits against
   `Moe.logits`; and **MLA** (A4): random DeepSeek-style models against
   `Mla.logits`, and the tiny DeepSeek-V3.1 against PyTorch when
   `../lmproof/.lake/tinydeepseek` exists (two greedy tokens: the interpreter is slow);
   and **BERT** (A5): random encoders against `Bert.mlmLogits`, and BERT-Tiny
   against PyTorch when `../lmproof/.lake/berttiny` exists; and **ViT** (A6):
   random models against `Vit.logits`, and ViT-Tiny against PyTorch when
   `../lmproof/.lake/vittiny` exists and `LMPROOF_TILE_VITTINY=1` is set (197
   tokens through 12 layers take about 18 minutes in the interpreter, so CI
   leaves it out); and **CLIP** (A7): both towers of random models against
   `Clip`'s, and TinyCLIP with `LMPROOF_TILE_TINYCLIP=1`; **Mamba** (A8):
   random models against `Mamba.logits`, and Mamba-130M against PyTorch when
   `../lmproof/.lake/mamba130m` exists; **Gated DeltaNet** (A9): random
   Qwen3.5-style models against `Qwen35.logits`, and the first 4 layers of
   Qwen3.5-0.8B-Base against PyTorch when `../lmproof/.lake/qwen35` exists;
   **SD3's transformer** (A10): a random 3-layer model and tiny-sd3-pipe
   against diffusers' float64 run (velocity, 4 guided steps, loss); the
   **FNO** (A11): a small random one against neuraloperator's float64 run
   (The Well's 128-channel one with `LMPROOF_TILE_FNO=1`), the DFT as
   matrix products; owkin's **VN-EGNN** (A12) against owkin's code when
   `../lmproof/.lake/egnn` exists; **ESMFold's first trunk block** (A13, the
   Evoformer) against transformers when `../lmproof/.lake/esmfold` exists.
3. When `../lmproof/.lake/smollm2` exists: **SmolLM2-135M**'s logits on a
   short prompt, timed (about a minute: the interpreter is a model of the
   kernels, not a fast way to run them).
-/

open LMProof LMProof.Model LMProof.Check LMProof.BackendCheck

def ok {α : Type} : Except String α → IO α
  | .ok a => pure a
  | .error e => throw (IO.userError e)

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: logits and loss on random models.
  let mut worstLogits := 0.0
  let mut worstLoss := 0.0
  for seed in [0:12] do
    let c := tiny (if seed % 3 == 0 then 4 else if seed % 3 == 1 then 2 else 1) (seed % 4 == 3)
    let ps := randParams c seed
    let (batch, n) := (2, 7)
    let ids := randTokens seed (batch * n) c.vocab
    let tgt := randTokens (seed + 1000) (batch * n) c.vocab
    let net := Lower.Net.ofParams (m := Except String) c ps
    let l ← ok (Lower.forward c net batch n ids)
    worstLogits := max worstLogits (relDiff l (logits c ps batch n ids))
    let (refLoss, _) := lossAndGrad c ps batch n ids tgt
    let loss ← ok (Lower.loss c net batch n ids tgt)
    worstLoss := max worstLoss ((loss[0]! - refLoss).abs / refLoss.abs)
  IO.println s!"A1 as tileproof kernels vs lmproof's kernels, 12 random models (MHA, GQA, MQA, tied): logits {sci worstLogits}, loss {sci worstLoss} (relative)"
  if !(worstLogits < 1e-12 && worstLoss < 1e-12) then
    IO.println "FAIL: A1 as tileproof kernels"; failures := failures + 1
  -- 2: LoRA.
  let mut worstLora := 0.0
  for seed in [0:4] do
    let c := tiny 2 (seed % 2 == 1)
    let tgts := if seed < 2 then ["q_proj", "v_proj"] else Proj.all.map (·.name)
    let l : Lora.LoraConfig := { rank := 3, alpha := 6, targets := tgts }
    let base := randParams c seed
    let ad := Lora.random c l (seed + 7) 0.3
    let (batch, n) := (2, 5)
    let ids := randTokens seed (batch * n) c.vocab
    let ts := Lora.targets c l
    let adapter := fun (i : Nat) (p : Proj) =>
      (ts.findIdx? (·.index == c.index (.proj i p))).map fun k => (ad[2 * k]!, ad[2 * k + 1]!)
    let net := (Lower.Net.ofParams (m := Except String) c base).withAdapters l.rank l.scale adapter
    let y ← ok (Lower.forward c net batch n ids)
    worstLora := max worstLora (relDiff y (Lora.logits c l base ad batch n ids))
  IO.println s!"LoRA as tileproof kernels vs lmproof (q,v and all seven projections, tied and untied): logits {sci worstLora} (relative)"
  if !(worstLora < 1e-12) then
    IO.println "FAIL: LoRA as tileproof kernels"; failures := failures + 1
  -- MoE: small random Mixtrals against `Moe.logits`.
  let mut worstMoe := 0.0
  let mut worstRouter := 0.0
  for (nKv, E, k, seed) in [(4, 4, 2, 0), (2, 3, 1, 1), (1, 8, 2, 2), (2, 5, 3, 3)] do
    let (c, w) := tinyMoe nKv E k seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 14 c.base.vocab
    let (ref, refR) := Moe.logits c get 2 7 ids
    let (l, rs) ← ok (Lower.forwardRouted c.base (Lower.Net.mixtral (m := Except String) c get) 2 7 ids)
    worstMoe := max worstMoe (relDiff l ref)
    for (r, want) in rs.zip refR do
      worstRouter := max worstRouter (relDiff r want)
  IO.println s!"MoE (A3) as tileproof kernels vs lmproof, 4 small Mixtrals (3-8 experts, top 1-3): logits {sci worstMoe}, router logits {sci worstRouter} (relative)"
  if !(worstMoe < 1e-12 && worstRouter < 1e-12) then
    IO.println "FAIL: MoE as tileproof kernels"; failures := failures + 1
  -- MLA (A4): random DeepSeek-style models and the tiny DeepSeek-V3.1.
  let mlaFwd := fun (c : Mla.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) =>
    ok (Lower.forwardMla (m := Except String) c (fun nm => w.getD nm .empty) batch n ids)
  let worstMla ← mlaRandom mlaFwd
  IO.println s!"MLA (A4) as tileproof kernels vs lmproof, 6 random DeepSeek-style models (absorbed: causalAttention over latents): {sci worstMla} (relative)"
  if !(worstMla < 1e-12) then IO.println "FAIL: MLA as tileproof kernels"; failures := failures + 1
  let t0 ← IO.monoMsNow
  match ← tinyDeepseek "../lmproof" mlaFwd (greedy := 2) with
  | some (rl, lg, lse, same) =>
    IO.println s!"tiny DeepSeek-V3.1 as tileproof kernels vs PyTorch float64: router logits {sci rl}, logits {sci lg} (relative), log-sum-exp {sci lse}; first 2 greedy tokens the same: {same} ({(← IO.monoMsNow) - t0} ms)"
    if !(rl < 1e-12 && lg < 1e-12 && lse < 1e-11 && same) then
      IO.println "FAIL: tiny DeepSeek as tileproof kernels"; failures := failures + 1
  | none => IO.println "tiny DeepSeek-V3.1: skipped (run ../lmproof/scripts/fetch-tinydeepseek.sh to fetch it)"
  -- BERT (A5): random encoders and BERT-Tiny.
  let bertFwd := fun (c : Bert.Config) (w : Std.HashMap String FloatArray) (batch n : Nat) (ids : Array Nat) =>
    ok (Lower.forwardBert (m := Except String) c (fun nm => w.getD nm .empty) batch n ids)
  let worstBert ← bertRandom bertFwd
  IO.println s!"BERT (A5) as tileproof kernels vs lmproof, 6 random encoders: masked-LM logits {sci worstBert} (relative)"
  if !(worstBert < 1e-12) then IO.println "FAIL: BERT as tileproof kernels"; failures := failures + 1
  let t0 ← IO.monoMsNow
  match ← bertTiny "../lmproof" bertFwd with
  | some (lg, lse, top) =>
    IO.println s!"BERT-Tiny as tileproof kernels vs PyTorch float64: logits {sci lg} (relative), log-sum-exp {sci lse}; top 5 at [MASK] the same: {top} ({(← IO.monoMsNow) - t0} ms)"
    if !(lg < 1e-12 && lse < 1e-11 && top) then IO.println "FAIL: BERT-Tiny as tileproof kernels"; failures := failures + 1
  | none => IO.println "BERT-Tiny: skipped (run ../lmproof/scripts/fetch-berttiny.sh to fetch it)"
  -- ViT (A6): random models and ViT-Tiny.
  let vitFwd := fun (c : Vit.Config) (w : Std.HashMap String FloatArray) (batch : Nat) (px : FloatArray) =>
    ok (Lower.forwardVit (m := Except String) c (fun nm => w.getD nm .empty) batch px)
  let worstVit ← vitRandom vitFwd
  IO.println s!"ViT (A6) as tileproof kernels vs lmproof, 6 random models: logits {sci worstVit} (relative)"
  if !(worstVit < 1e-12) then IO.println "FAIL: ViT as tileproof kernels"; failures := failures + 1
  let t0 ← IO.monoMsNow
  let wantVit := (← IO.getEnv "LMPROOF_TILE_VITTINY") == some "1"
  match ← (if wantVit then vitTiny "../lmproof" vitFwd else pure none) with
  | some (lg, top) =>
    IO.println s!"ViT-Tiny as tileproof kernels vs PyTorch float64: logits {sci lg} (relative); top 5 the same: {top} ({(← IO.monoMsNow) - t0} ms)"
    if !(lg < 1e-12 && top) then IO.println "FAIL: ViT-Tiny as tileproof kernels"; failures := failures + 1
  | none => IO.println "ViT-Tiny: skipped (fetch it with ../lmproof/scripts/fetch-vittiny.sh and set LMPROOF_TILE_VITTINY=1; about 18 minutes)"
  -- CLIP (A7): random models (TinyCLIP's 197-token image tower is too slow
  -- for the interpreter in CI, like ViT-Tiny: LMPROOF_TILE_TINYCLIP=1).
  let clipFwd : ClipFwd := fun c w batch px nt n ids => do
    let wf := fun nm => w.getD nm .empty
    let i ← ok (Lower.imageTower (m := Except String) c wf batch px)
    let t ← ok (Lower.textTower (m := Except String) c wf nt n ids)
    return (i, t)
  let (wi, wt) ← clipRandom clipFwd
  IO.println s!"CLIP (A7) as tileproof kernels vs lmproof, 6 random models: image embeddings {sci wi}, text embeddings {sci wt} (relative)"
  if !(wi < 1e-12 && wt < 1e-12) then IO.println "FAIL: CLIP as tileproof kernels"; failures := failures + 1
  let wantClip := (← IO.getEnv "LMPROOF_TILE_TINYCLIP") == some "1"
  match ← (if wantClip then clipTiny "../lmproof" clipFwd else pure none) with
  | some (ei, et, el, eloss, picks) =>
    IO.println s!"TinyCLIP as tileproof kernels vs PyTorch float64: image embeddings {sci ei}, text embeddings {sci et}, logits {sci el} (relative), loss {sci eloss} relative; each picture picks its caption: {picks}"
    if !(ei < 1e-12 && et < 1e-12 && el < 1e-12 && eloss < 1e-9 && picks) then
      IO.println "FAIL: TinyCLIP as tileproof kernels"; failures := failures + 1
  | none => IO.println "TinyCLIP: skipped (fetch it with ../lmproof/scripts/fetch-tinyclip.sh and set LMPROOF_TILE_TINYCLIP=1)"
  -- Mamba (A8): random models and Mamba-130M.
  let mambaFwd := fun (c : Mamba.Config) (w : Std.HashMap String FloatArray) (ids : Array Nat) =>
    ok (Lower.forwardMamba (m := Except String) c (fun nm => w.getD nm .empty) ids)
  let worstMamba ← mambaRandom mambaFwd
  IO.println s!"Mamba (A8) as tileproof kernels vs lmproof, 6 random models: logits {sci worstMamba} (relative)"
  if !(worstMamba < 1e-12) then IO.println "FAIL: Mamba as tileproof kernels"; failures := failures + 1
  let t0 ← IO.monoMsNow
  match ← mamba130m "../lmproof" mambaFwd with
  | some e =>
    IO.println s!"Mamba-130M as tileproof kernels vs PyTorch float64: logits {sci e} (relative) ({(← IO.monoMsNow) - t0} ms)"
    if !(e < 1e-12) then IO.println "FAIL: Mamba-130M as tileproof kernels"; failures := failures + 1
  | none => IO.println "Mamba-130M: skipped (run ../lmproof/scripts/fetch-mamba130m.sh to fetch it)"
  -- Gated DeltaNet (A9): random models and Qwen3.5-0.8B's first 4 layers.
  let qwenFwd := fun (c : Qwen35.Config) (pw : Array (String × List Nat × FloatArray)) (ids : Array Nat) =>
    let m := Std.HashMap.ofList (pw.toList.map fun (nm, _, v) => (nm, v))
    ok (Lower.forwardQwen35 (m := Except String) c (fun nm => m.getD nm .empty) ids)
  let worstQwen ← qwenRandom qwenFwd Lower.qwenWeights
  IO.println s!"Gated DeltaNet (A9) as tileproof kernels vs lmproof, 6 random Qwen3.5-style models: logits {sci worstQwen} (relative)"
  if !(worstQwen < 1e-12) then IO.println "FAIL: Gated DeltaNet as tileproof kernels"; failures := failures + 1
  let t0 ← IO.monoMsNow
  match ← qwen35Prefix "../lmproof" qwenFwd Lower.qwenWeights with
  | some e =>
    IO.println s!"Qwen3.5-0.8B-Base, first 4 layers, as tileproof kernels vs PyTorch float64: logits {sci e} (relative), {(← IO.monoMsNow) - t0} ms"
    if !(e < 1e-12) then IO.println "FAIL: Qwen3.5 as tileproof kernels"; failures := failures + 1
  | none => IO.println "Qwen3.5: skipped (run ../lmproof/scripts/fetch-qwen35.sh to fetch it)"
  -- SD3's transformer (A10), against diffusers.
  let t0 ← IO.monoMsNow
  for (what, eV, eSm, eL) in ← ditModels "../lmproof" fun c w => pure (Tile.ditRun c w) do
    IO.println s!"{what} as tileproof kernels vs diffusers float64: velocity {sci eV}, 4 guided Euler steps {sci eSm}, flow-matching loss {sci eL} (relative)"
    if !(eV < 1e-12 && eSm < 1e-12 && eL < 1e-12) then IO.println s!"FAIL: {what} as tileproof kernels"; failures := failures + 1
  IO.println s!"  ({(← IO.monoMsNow) - t0} ms)"
  -- The FNO (A11), against neuraloperator.
  let t0 ← IO.monoMsNow
  let wantFno := (← IO.getEnv "LMPROOF_TILE_FNO") == some "1"
  for (what, e) in ← fnoModels "../lmproof" Lower.fnoWeights Tile.fnoFwd (big := wantFno) do
    IO.println s!"FNO (A11) as tileproof kernels, {what}, vs neuraloperator float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: FNO as tileproof kernels ({what})"; failures := failures + 1
  IO.println s!"  ({(← IO.monoMsNow) - t0} ms)"
  if !wantFno then IO.println "The Well's FNO as tileproof kernels: skipped (set LMPROOF_TILE_FNO=1)"
  -- The VN-EGNN (A12), against owkin's code.
  let t0 ← IO.monoMsNow
  for (what, e) in ← egnnModels "../lmproof" Tile.egnnFwd do
    IO.println s!"owkin's VN-EGNN (A12) as tileproof kernels, {what}, vs owkin's code float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: VN-EGNN as tileproof kernels ({what})"; failures := failures + 1
  IO.println s!"  ({(← IO.monoMsNow) - t0} ms)"
  -- The Evoformer block (A13), against transformers.
  let t0 ← IO.monoMsNow
  for (what, e) in ← evoModels "../lmproof" Lower.evoWeights Tile.evoFwd do
    IO.println s!"ESMFold's first trunk block (A13) as tileproof kernels, {what}, vs transformers float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: Evoformer block as tileproof kernels ({what})"; failures := failures + 1
  IO.println s!"  ({(← IO.monoMsNow) - t0} ms)"
  -- 3: SmolLM2-135M.
  let dir := "../lmproof/.lake/smollm2"
  do
    if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
      let c ← Hf.loadConfig s!"{dir}/config.json"
      let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
      let ps ← Hf.loadWeights c s!"{dir}/model.safetensors"
      let some ids := tok.encode "The Lean theorem prover" | throw (IO.userError "prompt does not encode")
      let ids := ids.toArray
      let t0 ← IO.monoMsNow
      let ref := logits c ps 1 ids.size ids
      let t1 ← IO.monoMsNow
      let out ← ok (Lower.forward c (Lower.Net.ofParams (m := Except String) c ps) 1 ids.size ids)
      let t2 ← IO.monoMsNow
      let d := relDiff out ref
      IO.println s!"SmolLM2-135M as tileproof kernels, {ids.size} tokens: logits vs lmproof {sci d} (relative); lmproof {t1 - t0} ms, interpreter {t2 - t1} ms"
      if !(d < 1e-12) then IO.println "FAIL: SmolLM2 as tileproof kernels"; failures := failures + 1
    else
      IO.println "SmolLM2-135M: not fetched (run ../lmproof/scripts/fetch-smollm2.sh)"
  if failures == 0 then IO.println "all lmproof-tile checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
