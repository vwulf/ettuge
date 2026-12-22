import LMProof.Hf
import LMProof.HfTokenizer

/-!
`lake exe lmproof-smol [dir]`: run SmolLM2-135M (from `scripts/fetch-smollm2.sh`,
in `.lake/smollm2` by default) in Lean and compare with Hugging Face's PyTorch
model, as recorded in `test/smollm2-logits.safetensors` by
`scripts/make-hf-fixtures.py logits`.

For each recorded prompt: the tokenizer must give the recorded ids; the logits
at the recorded vocabulary entries (the first 256 and every position's top 20)
and every position's log-sum-exp over the whole vocabulary are compared with
PyTorch in float64 (with Hugging Face's two float32 casts removed) and in
float32 as shipped; and every position's most likely next token must be
PyTorch's.
-/

open LMProof LMProof.Model

def maxAbs (a : FloatArray) (b : Array Float) : Float :=
  (List.range b.size).foldl (fun m i => max m (a[i]! - b[i]!).abs) 0

def main (args : List String) : IO UInt32 := do
  let dir := args.getD 0 ".lake/smollm2"
  let c ← Hf.loadConfig s!"{dir}/config.json"
  let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
  let t0 ← IO.monoMsNow
  let ps ← Hf.loadWeights c s!"{dir}/model.safetensors"
  let t1 ← IO.monoMsNow
  IO.println s!"SmolLM2: {c.numParams} parameters, {c.nLayers} layers, d {c.dModel}, {c.nHeads} heads on {c.nKv} kv heads of {c.headDim}, ffn {c.ffn}, vocab {c.vocab}, rope θ {c.ropeTheta}, tied {c.tied} (loaded in {t1 - t0} ms)"
  let fx ← Safetensors.load "test/smollm2-logits.safetensors"
  let get (k : String) : IO (Array Float) := do
    match fx.get? k with
    | some t => pure t.data.toList.toArray
    | none => throw (IO.userError s!"fixture has no {k}")
  let mut failures := 0
  let mut k := 0
  while (fx.get? s!"p{k}.ids").isSome do
    let want := (← get s!"p{k}.ids").map (·.toUInt64.toNat)
    let cols := (← get s!"p{k}.cols").map (·.toUInt64.toNat)
    let some text := tok.decodeString? want.toList | throw (IO.userError "prompt is not UTF-8")
    if (tok.encode text).map List.toArray != some want then
      IO.println s!"FAIL: prompt {k}: tokenizer ids differ"; failures := failures + 1
    let n := want.size
    let a ← IO.monoMsNow
    let ls := logits c ps 1 n want
    let b ← IO.monoMsNow
    -- Recorded columns, the log-sum-exp of each row, and each row's argmax.
    let mut sub : FloatArray := .empty
    let mut lse : FloatArray := .empty
    let mut arg : Array Nat := #[]
    for r in [0:n] do
      for col in cols do sub := sub.push ls[r * c.vocab + col]!
      let mut mx := -1.0e300
      let mut best := 0
      for v in [0:c.vocab] do
        if ls[r * c.vocab + v]! > mx then mx := ls[r * c.vocab + v]!; best := v
      let mut z := 0.0
      for v in [0:c.vocab] do z := z + Float.exp (ls[r * c.vocab + v]! - mx)
      lse := lse.push (mx + Float.log z)
      arg := arg.push best
    let d64 := maxAbs sub (← get s!"p{k}.f64.logits")
    let d32 := maxAbs sub (← get s!"p{k}.f32.logits")
    let l64 := maxAbs lse (← get s!"p{k}.f64.lse")
    let ref := ← get s!"p{k}.f64.logits"
    let refArg := (List.range n).map fun r => Id.run do
      let mut best := 0
      let mut mx := -1.0e300
      for j in [0:cols.size] do
        if ref[r * cols.size + j]! > mx then mx := ref[r * cols.size + j]!; best := cols[j]!
      return best
    let scale := (List.range ref.size).foldl (fun m i => max m ref[i]!.abs) 0
    IO.println s!"prompt {k} ({n} tokens, {b - a} ms): {repr text}"
    IO.println s!"  vs PyTorch float64: max |Δ logit| {sci d64}, max |Δ log-sum-exp| {sci l64} (logits up to {sci scale})"
    IO.println s!"  vs PyTorch float32 as shipped: max |Δ logit| {sci d32}"
    IO.println s!"  next-token argmax at every position equals PyTorch's: {arg.toList == refArg}"
    if d64 > 1e-9 || l64 > 1e-9 then IO.println "FAIL: float64 logits"; failures := failures + 1
    if d32 > 1e-3 then IO.println "FAIL: float32 logits"; failures := failures + 1
    if arg.toList != refArg then IO.println "FAIL: argmax"; failures := failures + 1
    k := k + 1
  if k == 0 then IO.println "FAIL: no prompts in the fixture"; failures := failures + 1
  if failures == 0 then IO.println "all SmolLM2 checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
