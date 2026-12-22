import LMProof.Lora
import LMProof.Check
import LMProof.Hf
import LMProof.Decode
import LMProof.HfTokenizer

/-!
`lake exe lmproof-lora-demo [corpus] [steps] [rank]`: fine-tune with LoRA and
merge, on CPU (not run in CI).

By default: load the base model trained by `lmproof-train`
(`out/checkpoint.safetensors`, 600 steps on `lean-stack-why.md`), fine-tune
adapters on another page, report held-out losses on both pages before and
after (and for a full fine-tune of the same length), merge, check the merge,
and write the adapter as a PEFT directory (`out/lora/`) and the merged model as
a checkpoint (`out/merged.safetensors`).

`--smol-tune [steps]` fine-tunes SmolLM2-135M's adapters (from
`scripts/fetch-smollm2.sh`) on one short text and shows a greedy continuation
before and after the merge.
-/

open LMProof LMProof.Model LMProof.Lora LMProof.Bpe LMProof.Check
open LMProof.Train (Settings State batchAt evalLoss sameBits gradNorm)

def allProj : List String := Proj.all.map (·.name)

/-! ## Fine-tuning the model `lmproof-train` trained -/

/-- A token sequence as text, with bytes that do not form UTF-8 shown as `?`. -/
def lossy (tok : Tokenizer) (ids : Array Nat) : String :=
  let bs := tok.decode ids.toList
  (String.fromUTF8? ⟨bs.toArray⟩).getD (String.ofList (bs.map fun b => if b < 128 then Char.ofNat b.toNat else '?'))

def baseConfig (vocab : Nat) : Config :=
  { vocab, dModel := 64, nLayers := 2, nHeads := 4, nKv := 2, headDim := 16, ffn := 176 }

def demo (corpus out : String) (steps rank : Nat) : IO UInt32 := do
  let (tok, _, baseVal) ← Check.corpus "../../md/pl/lean-stack-why.md" 256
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
  | "--smol-tune" :: rest => smolTune ".lake/smollm2" ((rest.head? >>= String.toNat?).getD 20)
  | _ =>
    let corpus := args.getD 0 "../../md/pl/madhava-read-the-verse.md"
    let steps := (args[1]? >>= String.toNat?).getD 300
    let rank := (args[2]? >>= String.toNat?).getD 8
    demo corpus "out" steps rank
