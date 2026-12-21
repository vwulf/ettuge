import LMProof.Train

/-!
`lake exe lmproof-train [options]`: train a tiny A1 decoder from scratch on CPU.

1. Train a BPE tokenizer on the corpus and encode it; the last tenth is held out.
2. Train the model with AdamW, printing the training loss, and the held-out loss
   every `--eval` steps. A checkpoint is written every `--save` steps and at the
   end to `<out>/checkpoint.safetensors`.
3. Print a greedy continuation of a prompt.

`--resume <file>` continues from a checkpoint. With `--logits <file>` as well, it
instead writes the logits for a fixed sentence to `<file>` and stops, for
`scripts/llama-numpy.py` to compare with Hugging Face's Llama forward pass. `--check` runs the CI checks
instead: a short run straight through and the same run stopped halfway, saved,
loaded and resumed must end with the same weights and optimizer state bit for bit
and the same losses; the loss must fall; and a checkpoint for other settings must
be refused.
-/

open LMProof.Model LMProof.Train LMProof.Bpe

def config (vocab : Nat) : Config :=
  { vocab, dModel := 64, nLayers := 2, nHeads := 4, nKv := 2, headDim := 16, ffn := 176 }

structure Opts where
  corpus : String := "../../md/pl/lean-stack-why.md"
  merges : Nat := 256
  out : String := "out"
  steps : Nat := 600
  eval : Nat := 50
  save : Nat := 100
  resume : Option String := none
  logits : Option String := none
  check : Bool := false

def parseOpts : List String → Opts → Except String Opts
  | [], o => pure o
  | "--check" :: r, o => parseOpts r { o with check := true }
  | "--corpus" :: p :: r, o => parseOpts r { o with corpus := p }
  | "--out" :: p :: r, o => parseOpts r { o with out := p }
  | "--resume" :: p :: r, o => parseOpts r { o with resume := some p }
  | "--logits" :: p :: r, o => parseOpts r { o with logits := some p }
  | k :: v :: r, o => do
    let some n := v.toNat? | throw s!"{k} needs a number"
    match k with
    | "--merges" => parseOpts r { o with merges := n }
    | "--steps" => parseOpts r { o with steps := n }
    | "--eval" => parseOpts r { o with eval := n }
    | "--save" => parseOpts r { o with save := n }
    | _ => throw s!"unknown option {k}"
  | [k], _ => throw s!"unknown option {k}"

def fmt (x : Float) : String :=
  let r := (Float.round (x * 10000)).toUInt64.toNat
  s!"{r / 10000}.{(toString (10000 + r % 10000)).drop 1}"

def prepare (o : Opts) : IO (Tokenizer × Array Nat × Array Nat) := do
  let text ← IO.FS.readFile o.corpus
  let bytes := text.toUTF8.toList
  let tok := train bytes o.merges
  let ids := (tok.encode bytes).toArray
  let cut := ids.size * 9 / 10
  return (tok, ids.extract 0 cut, ids.extract cut ids.size)

def checks (o : Opts) : IO UInt32 := do
  let (tok, trainIds, valIds) ← prepare o
  let c : Config := { vocab := tok.vocabSize, dModel := 32, nLayers := 2, nHeads := 4, nKv := 2,
                      headDim := 8, ffn := 88 }
  let s : Settings := { batch := 4, n := 16, steps := 40, warmup := 5 }
  let mut failures := 0
  let st0 := State.init c s
  let before := evalLoss c s st0.params valIds 8
  -- Straight through.
  let lossesA ← IO.mkRef #[]
  let a ← run c s trainIds st0 s.steps fun _ l _ => lossesA.modify (·.push l)
  -- Stopped halfway, saved, loaded, resumed.
  IO.FS.createDirAll o.out
  let path := o.out ++ "/check.safetensors"
  let lossesB ← IO.mkRef #[]
  let half ← run c s trainIds st0 (s.steps / 2) fun _ l _ => lossesB.modify (·.push l)
  save path c s tok half
  let loaded ← load path c s tok
  if loaded.step != half.step || !sameBits loaded.params half.params ||
      !sameBits loaded.m half.m || !sameBits loaded.v half.v then
    IO.println "FAIL: a loaded checkpoint differs from the state saved"; failures := failures + 1
  let b ← run c s trainIds loaded s.steps fun _ l _ => lossesB.modify (·.push l)
  let la ← lossesA.get
  let lb ← lossesB.get
  if !sameBits a.params b.params || !sameBits a.m b.m || !sameBits a.v b.v || a.step != b.step then
    IO.println "FAIL: resumed run ends with different weights or optimizer state"
    failures := failures + 1
  else if la.map Float.toBits != lb.map Float.toBits then
    IO.println "FAIL: resumed run has different losses"; failures := failures + 1
  else
    IO.println s!"resume: {s.steps} steps straight vs {s.steps / 2} + save + load + {s.steps - s.steps / 2}: weights, AdamW moments and all {la.size} losses identical bit for bit"
  let after := evalLoss c s a.params valIds 8
  IO.println s!"held-out loss {fmt before} → {fmt after} over {s.steps} steps (uniform would be {fmt (Float.log c.vocab.toFloat)})"
  if !(after < before - 0.5) then IO.println "FAIL: loss did not fall"; failures := failures + 1
  -- Refusals.
  let refused (what : String) (act : IO State) : IO Bool := do
    match ← act.toBaseIO with
    | .ok _ => IO.println s!"FAIL: loaded a checkpoint with {what}"; pure false
    | .error _ => pure true
  let r1 ← refused "another model width" (load path { c with dModel := 16 } s tok)
  let r2 ← refused "other settings" (load path c { s with lr := 1e-2 } tok)
  let r3 ← refused "another tokenizer" (load path c s (train ((← IO.FS.readFile o.corpus).toUTF8.toList) 10))
  if r1 && r2 && r3 then IO.println "refused checkpoints for another model, other settings and another tokenizer"
  else failures := failures + 1
  if failures == 0 then IO.println "all training checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1

def main (args : List String) : IO UInt32 := do
  let o ← match parseOpts args {} with
    | .ok o => pure o
    | .error e => IO.eprintln e; return 2
  if o.check then return ← checks o
  let (tok, trainIds, valIds) ← prepare o
  let c := config tok.vocabSize
  let s : Settings := { steps := o.steps }
  IO.println s!"tokenizer: {tok.vocabSize} tokens; corpus {trainIds.size} training + {valIds.size} held-out tokens"
  IO.println s!"model: {c.numParams} parameters ({c.nLayers} layers, d {c.dModel}, {c.nHeads} heads on {c.nKv} kv heads, ffn {c.ffn}); batch {s.batch} × {s.n}"
  IO.FS.createDirAll o.out
  let path := o.out ++ "/checkpoint.safetensors"
  let st ← match o.resume with
    | some p => do
      let st ← load p c s tok
      IO.println s!"resumed from {p} at step {st.step}"
      pure st
    | none => pure (State.init c s)
  if let some lp := o.logits then
    let ids := (tok.encodeString "The Lean stack: effects to tensors, proved and tested.").toArray
    LMProof.Safetensors.save lp
      [("ids", ⟨.f64, [ids.size], ⟨ids.map (·.toFloat)⟩⟩),
       ("logits", ⟨.f64, [ids.size, c.vocab], logits c st.params 1 ids.size ids⟩)]
    IO.println s!"wrote the logits for {ids.size} tokens to {lp}"
    return 0
  IO.println s!"step 0: held-out loss {fmt (evalLoss c s st.params valIds 16)}"
  let start := st.step
  let t0 ← IO.monoMsNow
  let st ← run c s trainIds st s.steps fun st l gn => do
    let t := st.step
    if t % 10 == 0 then IO.println s!"step {t}: loss {fmt l}, grad norm {fmt gn}, lr {sci (lrAt s (t - 1))}"
    if t % o.eval == 0 then IO.println s!"step {t}: held-out loss {fmt (evalLoss c s st.params valIds 16)}"
    if t % o.save == 0 then save path c s tok st
    (← IO.getStdout).flush
  let t1 ← IO.monoMsNow
  let done := st.step - start
  IO.println s!"trained {done} steps in {(t1 - t0) / 1000} s ({(t1 - t0) / max 1 done} ms per step)"
  IO.println s!"final held-out loss {fmt (evalLoss c s st.params valIds 16)}"
  save path c s tok st
  IO.println s!"saved {path}"
  let prompt := tok.encodeString "The Lean stack"
  let outIds := generate c st.params s.n prompt.toArray 40
  IO.println s!"greedy: {(tok.decodeString? outIds.toList).getD "<not UTF-8>"}"
  return 0
