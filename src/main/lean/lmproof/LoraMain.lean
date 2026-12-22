import LMProof.Lora
import LMProof.Hf
import LMProof.Decode
import LMProof.HfTokenizer

/-!
`lake exe lmproof-lora [options]`: LoRA fine-tuning and merge.

`--check` runs the CI checks on small random models:

1. **Gradients**: every adapter entry's gradient from the tape matches central
   finite differences, with targets on attention only and on every projection,
   tied and untied heads.
2. **Fresh adapters change nothing**: with PEFT's initialisation (`B = 0`) the
   adapted model's logits are the base model's, bit for bit.
3. **Merge**: the merged model's logits (plain `forward`) match the adapted
   model's, and so does the KV cache run on the merged weights.
4. **Fine-tuning**: 40 steps on the corpus lower the held-out loss; the base
   weights are not touched.
5. **Resume and save**: a run stopped halfway, saved, loaded and resumed ends
   bit for bit where the straight run ends; a PEFT adapter directory reads back
   bit for bit; a checkpoint for another rank is refused.

Without `--check`: load the base model trained by `lmproof-train`
(`<out>/checkpoint.safetensors`, 600 steps on `lean-stack-why.md`), fine-tune
adapters on another page (`--corpus`), report held-out losses on both pages
before and after, merge, check the merge, and write the adapter as a PEFT
directory (`<out>/lora/`) and the merged model as a checkpoint.

`--smol [dir]` compares LoRA on SmolLM2-135M with Hugging Face PEFT, as recorded
by `scripts/make-lora-fixtures.py` in `test/smollm2-lora.safetensors`: the loss,
logits and adapter gradients of a seeded adapter, and the logits after PEFT's
`merge_and_unload`. It also writes the adapter as a PEFT directory,
`out/smol-lora/`, which `scripts/make-lora-fixtures.py read` loads with
`PeftModel.from_pretrained`.

`--smol-tune [steps]` fine-tunes SmolLM2-135M's adapters on one short text, on
CPU, and shows a greedy continuation before and after the merge.
-/

open LMProof LMProof.Model LMProof.Lora LMProof.Bpe
open LMProof.Train (Settings State batchAt evalLoss sameBits gradNorm)

def fmt (x : Float) : String :=
  let r := (Float.round (x * 10000)).toUInt64.toNat
  s!"{r / 10000}.{(toString (10000 + r % 10000)).drop 1}"

def randTokens (seed count vocab : Nat) : Array Nat := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 + 99⟩
  let mut out := #[]
  for _ in [0:count] do
    let (x, g') := g.next
    out := out.push (x % vocab.toUInt64).toNat
    g := g'
  return out

def maxDiff (a b : FloatArray) : Float :=
  (List.range (min a.size b.size)).foldl (fun m i => max m (a[i]! - b[i]!).abs) 0

def maxAbs (a : FloatArray) : Float := a.foldl (fun m x => max m x.abs) 0

def sameArr (a b : FloatArray) : Bool :=
  a.size == b.size && (List.range a.size).all fun i => a[i]!.toBits == b[i]!.toBits

/-! ## CI checks -/

def allProj : List String :=
  ["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"]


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

def prepare (path : String) (merges : Nat) : IO (Tokenizer × Array Nat × Array Nat) := do
  let bytes := (← IO.FS.readFile path).toUTF8.toList
  let tok := train bytes merges
  let ids := (tok.encode bytes).toArray
  let cut := ids.size * 9 / 10
  return (tok, ids.extract 0 cut, ids.extract cut ids.size)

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
  let (tok, baseIds, _) ← prepare corpus 256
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

/-! ## Fine-tuning the model `lmproof-train` trained -/

/-- A token sequence as text, with bytes that do not form UTF-8 shown as `?`. -/
def lossy (tok : Tokenizer) (ids : Array Nat) : String :=
  let bs := tok.decode ids.toList
  (String.fromUTF8? ⟨bs.toArray⟩).getD (String.ofList (bs.map fun b => if b < 128 then Char.ofNat b.toNat else '?'))

def baseConfig (vocab : Nat) : Config :=
  { vocab, dModel := 64, nLayers := 2, nHeads := 4, nKv := 2, headDim := 16, ffn := 176 }

def demo (corpus out : String) (steps rank : Nat) : IO UInt32 := do
  let (tok, _, baseVal) ← prepare "../../md/pl/lean-stack-why.md" 256
  let c := baseConfig tok.vocabSize
  let ckpt := out ++ "/checkpoint.safetensors"
  let base := (← Train.load ckpt c { steps := 600 } tok).params
  let bytes := (← IO.FS.readFile corpus).toUTF8.toList
  let ids := (tok.encode bytes).toArray
  let cut := ids.size * 9 / 10
  let (trainIds, valIds) := (ids.extract 0 cut, ids.extract cut ids.size)
  let l : LoraConfig := { rank, alpha := 2 * rank.toFloat, targets := allProj }
  let s : Settings := { steps, warmup := 20, lr := 3e-3, minLr := 3e-4, weightDecay := 0 }
  IO.println s!"base: {ckpt}, {c.numParams} parameters; LoRA rank {l.rank}, α {l.alpha.toUInt64}, on {l.targets}: {numParams c l} trainable parameters ({fmt (100 * (numParams c l).toFloat / c.numParams.toFloat)}%)"
  IO.println s!"new corpus {corpus}: {trainIds.size} training + {valIds.size} held-out tokens"
  let ev (ps : Params) := (evalLoss c s ps valIds 16, evalLoss c s ps baseVal 16)
  let (n0, o0) := ev base
  IO.println s!"before: held-out loss {fmt n0} on the new page, {fmt o0} on the base page"
  let t0 ← IO.monoMsNow
  let st ← run c l s base trainIds (start c l 0) steps fun st x gn => do
    if st.step % 25 == 0 then
      let (nv, _) := ev (merge c l base st.params)
      IO.println s!"step {st.step}: loss {fmt x}, grad norm {fmt gn}, held-out {fmt nv}"
      (← IO.getStdout).flush
  let t1 ← IO.monoMsNow
  IO.println s!"fine-tuned {steps} steps in {(t1 - t0) / 1000} s ({(t1 - t0) / max 1 steps} ms per step)"
  let merged := merge c l base st.params
  let (n1, o1) := ev merged
  IO.println s!"after: held-out loss {fmt n1} on the new page, {fmt o1} on the base page"
  let probe := valIds.extract 0 s.n
  let diff := maxDiff (Lora.logits c l base st.params 1 s.n probe) (Model.logits c merged 1 s.n probe)
  IO.println s!"merge: merged vs adapter logits on {s.n} held-out tokens, worst difference {sci diff}"
  saveDir (out ++ "/lora") c l st.params "lmproof-a1"
  Train.save (out ++ "/merged.safetensors") c { steps := 600 } tok { st with params := merged, step := 0, m := merged.map (zeros ·.size), v := merged.map (zeros ·.size) }
  IO.println s!"wrote {out}/lora/ (PEFT adapter) and {out}/merged.safetensors"
  let prompt := (tok.encodeString "The ").toArray
  IO.println s!"base greedy:   {lossy tok (generate c base s.n prompt 40)}"
  IO.println s!"merged greedy: {lossy tok (generate c merged s.n prompt 40)}"
  -- For comparison: every weight trained, same steps and schedule.
  let zero := base.map (zeros ·.size)
  let t2 ← IO.monoMsNow
  let full ← Train.run c s trainIds { step := 0, params := base, m := zero, v := zero } steps
  let t3 ← IO.monoMsNow
  let (n2, o2) := ev full.params
  IO.println s!"full fine-tune for comparison ({c.numParams} trainable, {(t3 - t2) / max 1 steps} ms per step): held-out loss {fmt n2} on the new page, {fmt o2} on the base page"
  return 0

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
def smolTune (dir : String) (steps : Nat) : IO UInt32 := do
  let c ← Hf.loadConfig s!"{dir}/config.json"
  let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
  let base ← Hf.loadWeights c s!"{dir}/model.safetensors"
  let text := "The lmproof package trains, fine-tunes and serves Llama-style models in Lean 4 with no Python: its tokenizer, safetensors reader, KV cache and LoRA adapters are all written in Lean."
  let prompt := "The lmproof package"
  let some ids := tok.encode text | throw (IO.userError "text does not encode")
  let some pids := tok.encode prompt | throw (IO.userError "prompt does not encode")
  let ids := ids.toArray
  let l : LoraConfig := {}
  let s : Settings := { batch := 1, n := ids.size - 1, steps, warmup := 2, lr := 2e-3, minLr := 2e-4,
                        weightDecay := 0 }
  let (x, y) := (ids.extract 0 (ids.size - 1), ids.extract 1 ids.size)
  let cont (ps : Params) : String :=
    (tok.decodeString? (pids ++ (Decode.generate c ps pids.toArray 24 {} 0 [0]).toList)).getD "?"
  IO.println s!"SmolLM2-135M, LoRA rank {l.rank} α {l.alpha.toUInt64} on {l.targets}: {numParams c l} trainable parameters; one text of {ids.size} tokens"
  IO.println s!"before: loss {fmt (Model.loss c base 1 s.n x y)}; greedy: {cont base}"
  let mut st := start c l 0
  let t0 ← IO.monoMsNow
  while st.step < steps do
    let (lv, g) := lossAndGrad c l base st.params 1 s.n x y
    st := Train.adamStep s (fun _ => 0) st g
    IO.println s!"step {st.step}: loss {fmt lv}, grad norm {fmt (gradNorm g)}"
    (← IO.getStdout).flush
  let t1 ← IO.monoMsNow
  let merged := merge c l base st.params
  IO.println s!"{steps} steps in {(t1 - t0) / 1000} s; after: loss {fmt (Model.loss c merged 1 s.n x y)}; greedy (merged, KV cache): {cont merged}"
  saveDir "out/smol-tuned" c l st.params "HuggingFaceTB/SmolLM2-135M"
  IO.println "wrote the adapter to out/smol-tuned/"
  return 0

def main (args : List String) : IO UInt32 := do
  match args with
  | ["--check"] => checks "../../md/pl/lean-stack-why.md" "../../md/pl/madhava-read-the-verse.md" "out"
  | "--smol" :: rest => smol (rest.headD ".lake/smollm2")
  | "--smol-tune" :: rest => smolTune ".lake/smollm2" ((rest.head? >>= String.toNat?).getD 20)
  | _ =>
    let corpus := args.getD 0 "../../md/pl/madhava-read-the-verse.md"
    let steps := (args[1]? >>= String.toNat?).getD 300
    let rank := (args[2]? >>= String.toNat?).getD 8
    demo corpus "out" steps rank
