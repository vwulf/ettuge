import LMProof.Lora
import LMProof.Check
import LMProof.Hf
import LMProof.Decode

/-!
`lake exe lmproof-lora [--check | --smol [dir]]`: the LoRA checks CI runs.

`--check` (the default), on small random models:

1. **Gradients**: every adapter entry's gradient from the tape matches
   finite differences, with targets on attention only and on every projection,
   tied and untied heads.
2. **Fresh adapters change nothing**: with PEFT's initialisation (`B = 0`) the
   adapted model's logits are the base model's, bit for bit.
3. **Merge**: the merged model's logits (plain `forward`) match the adapted
   model's, and so does the KV cache run on the merged weights.
4. **Fine-tuning**: 40 steps on a new page lower the held-out loss; the base
   weights are not touched.
5. **Resume and save**: a run stopped halfway, saved, loaded and resumed ends
   bit for bit where the straight run ends; a PEFT adapter directory reads back
   bit for bit; a checkpoint for another rank is refused.

`--smol [dir]` compares LoRA on SmolLM2-135M with Hugging Face PEFT, as recorded
by `scripts/make-lora-fixtures.py` in `test/smollm2-lora.safetensors`: the loss,
logits and adapter gradients of a seeded adapter, and the logits after PEFT's
`merge_and_unload`. It also writes the adapter as a PEFT directory,
`out/smol-lora/`, which `scripts/make-lora-fixtures.py read` loads with
`PeftModel.from_pretrained`.

The fine-tuning demos are `lmproof-lora-demo`.
-/

open LMProof LMProof.Model LMProof.Lora LMProof.Bpe LMProof.Check
open LMProof.Train (Settings State batchAt evalLoss sameBits gradNorm)

/-! ## CI checks -/

def allProj : List String := Proj.all.map (·.name)


def tiny (tied : Bool) : Config :=
  { vocab := 11, dModel := 8, nLayers := 2, nHeads := 4, nKv := 2, headDim := 4, ffn := 12, tied }

def gradCheck (c : Config) (l : LoraConfig) (seed : Nat) : Float := Id.run do
  let (batch, n) := (2, 5)
  let ids := randTokens seed (batch * n) c.vocab
  let tgt := randTokens (seed + 1) (batch * n) c.vocab
  let base := (c.init seed).map fun a => ProofFormer.Flat.map (· * 20) a
  let ad := random c l seed 0.2
  let (_, g) := lossAndGrad c l base ad batch n ids tgt
  -- Fourth-order central differences with a small step, and errors measured on
  -- the scale of the largest gradient entry: with large base weights and
  -- adapters on the MLP the loss curves sharply (gradients near 90 next to
  -- entries near 1e-7), so a two-point quotient at 1e-5 is off by its h² term
  -- and a tiny entry's quotient is mostly the loss's rounding.
  let h := 1e-6
  let gmax := g.foldl (fun m a => max m (maxAbs a)) 0
  let mut worst := 0.0
  for pi in [0:ad.size] do
    let a := ad[pi]!
    for j in [0:a.size] do
      let f (dx : Float) := loss c l base (ad.set! pi (a.set! j (a[j]! + dx))) batch n ids tgt
      let fd := (8 * (f h - f (-h)) - (f (2 * h) - f (-2 * h))) / (12 * h)
      let an := g[pi]![j]!
      worst := max worst ((an - fd).abs / gmax)
  return worst

def checks (corpus newCorpus out : String) : IO UInt32 := do
  let mut failures := 0
  -- 1. Gradients.
  let attn : LoraConfig := { rank := 2, alpha := 3 }
  let all : LoraConfig := { rank := 3, alpha := 6, targets := allProj }
  let mut worst := 0.0
  for tied in [false, true] do
    for l in [attn, all] do
      for seed in [0:2] do
        let w := gradCheck (tiny tied) l seed
        worst := max worst w
  IO.println s!"gradients: q,v and all seven projections, tied and untied, worst error vs finite differences {sci worst} of the largest gradient entry"
  if worst > 1e-7 then IO.println "FAIL: gradients"; failures := failures + 1
  -- 2. Fresh adapters change nothing.
  let mut same := true
  for tied in [false, true] do
    let c := tiny tied
    let base := c.init 4
    let ids := randTokens 5 12 c.vocab
    for l in [attn, all] do
      same := same && sameArr (Lora.logits c l base (init c l 1) 2 6 ids) (Model.logits c base 2 6 ids)
  IO.println s!"fresh adapters (B = 0): logits equal the base model's bit for bit: {same}"
  if !same then IO.println "FAIL: fresh adapters"; failures := failures + 1
  -- 3. Merge.
  let mut mWorst := 0.0
  let mut cacheWorst := 0.0
  for tied in [false, true] do
    let c := tiny tied
    let base := (c.init 6).map fun a => ProofFormer.Flat.map (· * 20) a
    let ids := randTokens 7 7 c.vocab
    for l in [attn, all] do
      let ad := random c l 8 0.5
      let la := Lora.logits c l base ad 1 7 ids
      let merged := merge c l base ad
      mWorst := max mWorst (maxDiff la (Model.logits c merged 1 7 ids) / maxAbs la)
      let (rows, _) := Decode.prefill c merged ids
      let cached := rows.foldl (fun acc r => acc ++ r.toList) []
      cacheWorst := max cacheWorst (maxDiff la ⟨cached.toArray⟩ / maxAbs la)
  IO.println s!"merge: merged model vs adapters, worst logit difference {sci mWorst} (relative); KV cache on merged weights {sci cacheWorst}"
  if mWorst > 1e-13 || cacheWorst > 1e-13 then IO.println "FAIL: merge"; failures := failures + 1
  -- 4. Fine-tuning: a small base trained briefly on one page, adapters on another.
  let (tok, baseIds, _) ← Check.corpus corpus 256
  let c : Config := { vocab := tok.vocabSize, dModel := 32, nLayers := 2, nHeads := 4, nKv := 2,
                      headDim := 8, ffn := 88 }
  let sb : Settings := { batch := 4, n := 16, steps := 60, warmup := 5 }
  let base := (← Train.run c sb baseIds (State.init c sb) sb.steps).params
  let newIds := (tok.encode (← IO.FS.readFile newCorpus).toUTF8.toList).toArray
  let cut := newIds.size * 9 / 10
  let (trainIds, valIds) := (newIds.extract 0 cut, newIds.extract cut newIds.size)
  let l : LoraConfig := { rank := 4, alpha := 8, targets := allProj }
  let s : Settings := { batch := 4, n := 16, steps := 40, warmup := 5, lr := 3e-2, minLr := 3e-3, weightDecay := 0 }
  let baseCopy := base.map id
  let st0 := start c l 0
  let before := evalLoss c s base valIds 8
  let lossesA ← IO.mkRef #[]
  let a ← run c l s base trainIds st0 s.steps fun _ x _ => lossesA.modify (·.push x)
  let after := evalLoss c s (merge c l base a.params) valIds 8
  IO.println s!"fine-tune: {numParams c l} adapter parameters on a {c.numParams}-parameter base; held-out loss on a new page {fmt before} → {fmt after} over {s.steps} steps"
  if !(after < before - 0.1) then IO.println "FAIL: fine-tuning did not lower the loss"; failures := failures + 1
  if !sameBits base baseCopy then IO.println "FAIL: base changed"; failures := failures + 1
  -- 5. Resume and save.
  IO.FS.createDirAll out
  let path := out ++ "/lora-check.safetensors"
  let lossesB ← IO.mkRef #[]
  let half ← run c l s base trainIds st0 (s.steps / 2) fun _ x _ => lossesB.modify (·.push x)
  save path c l s half
  let loaded ← load path c l s
  let b ← run c l s base trainIds loaded s.steps fun _ x _ => lossesB.modify (·.push x)
  let la ← lossesA.get
  let lb ← lossesB.get
  if !sameBits a.params b.params || !sameBits a.m b.m || !sameBits a.v b.v ||
      la.map Float.toBits != lb.map Float.toBits then
    IO.println "FAIL: resumed fine-tuning differs"; failures := failures + 1
  else
    IO.println s!"resume: {s.steps} steps straight vs {s.steps / 2} + save + load + {s.steps - s.steps / 2}: adapters, AdamW moments and all {la.size} losses identical bit for bit"
  saveDir (out ++ "/lora-check") c l a.params "lmproof-check"
  let back ← loadAdapter (out ++ "/lora-check/adapter_model.safetensors") c l
  let refused ← match ← (load path c { l with rank := 2 } s).toBaseIO with
    | .ok _ => pure false
    | .error _ => pure true
  IO.println s!"PEFT adapter directory reads back bit for bit: {sameBits back a.params}; checkpoint for another rank refused: {refused}"
  if !sameBits back a.params || !refused then failures := failures + 1
  if failures == 0 then IO.println "all LoRA checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1

/-! ## SmolLM2-135M against PEFT -/

def smol (dir : String) : IO UInt32 := do
  let c ← Hf.loadConfig s!"{dir}/config.json"
  let base ← Hf.loadWeights c s!"{dir}/model.safetensors"
  let fx ← Safetensors.load "test/smollm2-lora.safetensors"
  let get (k : String) : IO FloatArray := do
    match fx.get? k with
    | some t => pure t.data
    | none => throw (IO.userError s!"fixture has no {k}")
  let num (k : String) : IO Nat := do
    match (fx.meta? k).bind String.toNat? with
    | some n => pure n
    | none => throw (IO.userError s!"fixture has no {k}")
  let l : LoraConfig := { rank := ← num "r", alpha := (← num "alpha").toFloat,
                          targets := ((fx.meta? "targets").getD "").splitOn "," }
  let ad := random c l (← num "seed") ((← get "bound")[0]!)
  let ids := (← get "ids").toList.toArray.map (·.toUInt64.toNat)
  let tgt := (← get "targets").toList.toArray.map (·.toUInt64.toNat)
  let cols := (← get "cols").toList.toArray.map (·.toUInt64.toNat)
  let n := ids.size
  IO.println s!"SmolLM2-135M with LoRA rank {l.rank}, α {l.alpha.toUInt64} on {l.targets}: {numParams c l} adapter parameters; {n} tokens"
  let mut failures := 0
  let pick (lg : FloatArray) : FloatArray := Id.run do
    let mut o := FloatArray.emptyWithCapacity (n * cols.size)
    for r in [0:n] do
      for k in cols do o := o.push lg[r * c.vocab + k]!
    return o
  let t0 ← IO.monoMsNow
  let (lossL, g) := lossAndGrad c l base ad 1 n ids tgt
  let t1 ← IO.monoMsNow
  let lossP := (← get "loss")[0]!
  IO.println s!"loss: Lean {lossL}, PEFT {lossP}, difference {sci (lossL - lossP).abs} (loss and gradient in {(t1 - t0) / 1000} s)"
  if (lossL - lossP).abs > 1e-10 then failures := failures + 1
  let la := Lora.logits c l base ad 1 n ids
  let dl := maxDiff (pick la) (← get "logits")
  IO.println s!"logits with adapters, {n} × {cols.size} entries: worst difference {sci dl}"
  if dl > 1e-9 then failures := failures + 1
  let sp := specs c l
  let mut gWorst := 0.0
  let mut checked := 0
  for i in [0:sp.size] do
    if let some t := fx.get? ("grad." ++ sp[i]!.1) then
      gWorst := max gWorst (maxDiff g[i]! t.data / max 1e-300 (maxAbs t.data))
      checked := checked + 1
  let gn := gradNorm g
  let gnP := (← get "grad_norm")[0]!
  IO.println s!"gradients: {checked} adapter tensors compared entry by entry, worst difference {sci gWorst} (relative to the tensor's largest entry); global norm Lean {gn}, PEFT {gnP}"
  if checked == 0 || gWorst > 1e-8 || (gn - gnP).abs / gnP > 1e-10 then failures := failures + 1
  let merged := merge c l base ad
  let dm := maxDiff (pick (Model.logits c merged 1 n ids)) (← get "merged_logits")
  let da := maxDiff (pick (Model.logits c merged 1 n ids)) (pick la)
  IO.println s!"merge: Lean's merged model vs PEFT's merge_and_unload, worst logit difference {sci dm}; vs Lean's adapter model {sci da}"
  if dm > 1e-9 || da > 1e-9 then failures := failures + 1
  saveDir "out/smol-lora" c l ad "HuggingFaceTB/SmolLM2-135M"
  IO.println "wrote the adapter to out/smol-lora/ (scripts/make-lora-fixtures.py read out/smol-lora loads it with PEFT)"
  if failures == 0 then IO.println "SmolLM2 LoRA matches PEFT"; return 0
  else IO.println s!"{failures} failures"; return 1

/-- Fine-tune SmolLM2-135M with LoRA on one short text on CPU, then merge and
continue a prompt with the KV cache, before and after. -/
def main (args : List String) : IO UInt32 := do
  match args with
  | [] | ["--check"] =>
    checks "test/corpus/lean-stack-why.md" "test/corpus/madhava-read-the-verse.md" "out"
  | "--smol" :: rest => smol (rest.headD ".lake/smollm2")
  | _ => IO.eprintln "usage: lmproof-lora [--check | --smol [dir]]"; return 2
