import LMProof.Qwen35
import LMProof.Qwen35Lower
import LMProof.Check
import LMProof.Safetensors
import LMProof.HfTokenizer
import LMProof.BackendCheck

/-!
`lmproof-deltanet`: Gated DeltaNet (A9), checked. Exits non-zero on a failure.

1. **The chunked form, on integers and on `Float`.** `chunked_eq` holds for
   any lawful action: on random integer matrices (`Sq Int` acting on
   `Rect Int`) the chunked states equal the recurrence's exactly, for every
   chunk size. On `Float` the regrouping changes the rounding only.
2. **The gated delta rule**, one head, token by token (rank-one updates)
   against the chunked form with dense step matrices, on random heads with
   unit keys.
3. **Qwen3.5-0.8B-Base**, when `scripts/fetch-qwen35.sh` has fetched it,
   against Hugging Face's `Qwen3_5ForCausalLM` in float64 as recorded in
   `test/qwen35.safetensors` by `scripts/make-qwen35-fixtures.py`: the
   prompt's ids (Qwen's tokenizer, through `HfTokenizer`), the logits at the
   recorded entries and every log-sum-exp; the first layer (Gated DeltaNet)
   with the chunked rule against the recurrence; decoding token by token
   (constant-size DeltaNet states, a KV cache for the attention layers)
   against the whole sequence; and 8 greedy tokens.
4. **The lowering** (`Lower.forwardQwen35`, the form libtorch, XLA and
   tileproof run): on the reference instance it is `Qwen35.logits` bit for
   bit, on 6 random models and on Qwen3.5-0.8B-Base; and the model's first 4
   layers (3 Gated DeltaNet, 1 gated attention) through it match PyTorch's
   float64 logits of the same truncated model (`test/qwen35-4layers.safetensors`),
   the check the backends repeat.
-/

open LMProof LMProof.Check LMProof.DeltaNet
open LMProof.BackendCheck (relDiff qwenRandom qwen35Prefix tinyQwen randQwenWeights)
open LMProof.Model (Rng sci)

/-- `n` uniform numbers in `[lo, hi)`. -/
def draws (g : Rng) (n : Nat) (lo hi : Float) : Array Float × Rng := Id.run do
  let mut g := g
  let mut out := #[]
  for _ in [0:n] do
    let (u, g') := g.uniform
    g := g'
    out := out.push (lo + (hi - lo) * u)
  return (out, g)

def toInt (x : Float) : Int := if x < 0 then -((-x).floor.toUInt64.toNat : Int) else (x.floor.toUInt64.toNat : Int)

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: the chunked form on integer and Float matrices.
  let mut g : Rng := ⟨17⟩
  let mut intSame := true
  let mut worstF := 0.0
  for trial in [0:200] do
    let d := 1 + trial % 3
    let e := 1 + (trial / 3) % 3
    let n := 1 + trial % 13
    let k := trial % 5
    let mut si : List (Sq Int × Rect Int) := []
    let mut sf : List (Sq Float × Rect Float) := []
    for _ in [0:n] do
      let (a, g1) := draws g (d * d) (-2) 3
      let (b, g2) := draws g1 (d * e) (-5) 6
      g := g2
      si := si ++ [({ d, a := a.map toInt }, { d, e, a := b.map toInt })]
      sf := sf ++ [({ d, a := a.map (0.3 * ·) }, { d, e, a := b })]
    let hi : Rect Int := { d, e, a := Array.replicate (d * e) 1 }
    intSame := intSame && ((chunked k hi si).map (·.a)) == ((seqScan hi si).map (·.a))
    let hf : Rect Float := { d, e, a := Array.replicate (d * e) 1 }
    let a := chunked k hf sf
    let b := seqScan hf sf
    let mut m := 1e-300
    for x in b do for v in x.a do m := max m v.abs
    for (x, y) in a.zip b do
      for (u, v) in x.a.zip y.a do worstF := max worstF ((u - v).abs / m)
  IO.println s!"the chunked form on 200 random sequences of matrix steps: = the recurrence on integers exactly: {intSame}; on Float {sci worstF} (relative)"
  if !(intSame && worstF < 1e-12) then IO.println "FAIL: chunked"; failures := failures + 1
  -- 2: the gated delta rule, one head.
  let mut worstH := 0.0
  for trial in [0:30] do
    let n := 1 + trial % 9
    let dk := 2 + trial % 5
    let dv := 1 + trial % 4
    let unit (x : Array Float) (rows : Nat) : FloatArray := Qwen35.l2normRows rows dk ⟨x⟩
    let (q, g1) := draws g (n * dk) (-1) 1
    let (k, g2) := draws g1 (n * dk) (-1) 1
    let (v, g3) := draws g2 (n * dv) (-1) 1
    let (gs, g4) := draws g3 n (-2) 0
    let (bs, g5) := draws g4 n 0 1
    g := g5
    let seq := headOut .seq n dk dv (unit q n) (unit k n) ⟨v⟩ ⟨gs⟩ ⟨bs⟩
    let ch := headOut (.chunked (trial % 4)) n dk dv (unit q n) (unit k n) ⟨v⟩ ⟨gs⟩ ⟨bs⟩
    worstH := max worstH (relDiff ch seq)
  IO.println s!"the gated delta rule on 30 random heads: chunked (dense steps) vs token by token (rank-one updates): {sci worstH} (relative)"
  if !(worstH < 1e-12) then IO.println "FAIL: delta rule"; failures := failures + 1
  -- 4a: the lowering on the reference instance, random models.
  let sameArr := fun (a b : FloatArray) => a.size == b.size && (Array.range a.size).all fun i => a[i]!.toBits == b[i]!.toBits
  let mut lowerRand := true
  for seed in [0:6] do
    let c := tinyQwen seed
    let w := randQwenWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := (Array.range 7).map fun t => (t * 5 + seed * 3) % c.vocab
    let pw := Std.HashMap.ofList ((Lower.qwenWeights c get).toList.map fun (nm, _, v) => (nm, v))
    lowerRand := lowerRand && sameArr (Lower.forwardQwen35 (m := Id) c (fun nm => pw.getD nm .empty) ids) (Qwen35.logits c get ids)
  IO.println s!"Lower.forwardQwen35 on the reference instance = Qwen35.logits, 6 random models, bit for bit: {lowerRand}"
  if !lowerRand then IO.println "FAIL: Qwen3.5 lowering"; failures := failures + 1
  -- 3: Qwen3.5-0.8B-Base.
  let dir := ".lake/qwen35"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Qwen35.loadConfig s!"{dir}/config.json"
    let t0 ← IO.monoMsNow
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let tLoad := (← IO.monoMsNow) - t0
    let fx ← Safetensors.load "test/qwen35.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let want := (get "ids").data.map (·.toUInt64.toNat)
    let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
    let ids := ((tok.encode "The Lean theorem prover is").getD []).toArray
    IO.println s!"Qwen's ids of the prompt: the same as Hugging Face's: {ids == want}"
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let wantL := get "logits"
    let lse := get "lse"
    let n := want.size
    let t1 ← IO.monoMsNow
    let l := Qwen35.logits c w want
    let ms := (← IO.monoMsNow) - t1
    let mut worst := 0.0
    let mut scale := 1e-300
    let mut worstLse := 0.0
    for r in [0:n] do
      for (col, j) in cols.zipIdx do
        worst := max worst (l[r * c.vocab + col]! - wantL[r * cols.size + j]!).abs
        scale := max scale wantL[r * cols.size + j]!.abs
      let mut mx := -1e300
      for t in [0:c.vocab] do mx := max mx l[r * c.vocab + t]!
      let mut z := 0.0
      for t in [0:c.vocab] do z := z + Float.exp (l[r * c.vocab + t]! - mx)
      worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
    let eL := worst / scale
    IO.println s!"Qwen3.5-0.8B-Base ({c.nLayers} layers, {(c.full.filter (!·)).size} Gated DeltaNet, {c.dModel} wide) vs PyTorch float64, {n} tokens: logits at {cols.size} entries {sci eL} (relative), log-sum-exp {sci worstLse}; {ms} ms (loading {tLoad} ms)"
    let c1 := { c with nLayers := 1 }
    let hSeq := Qwen35.hidden c1 w want
    let hCh := Qwen35.hidden c1 w want (.chunked 2)
    let eCh := relDiff hCh hSeq
    IO.println s!"  layer 0 (Gated DeltaNet) with the chunked rule, chunks of 3, vs token by token: {sci eCh} (relative)"
    let t2 ← IO.monoMsNow
    let (lStep, gen) := Qwen35.stepDecode c w want 8
    let msStep := (← IO.monoMsNow) - t2
    let eStep := relDiff lStep l
    let wantG := (get "greedy").data.map (·.toUInt64.toNat)
    IO.println s!"  token by token (constant-size DeltaNet states, a KV cache for the attention layers) vs the whole sequence: {sci eStep} (relative); 8 greedy tokens the same as Hugging Face's: {gen == wantG} ({repr ((tok.decodeString? gen.toList).getD "?")}); {msStep} ms for 13 steps"
    let pw := Std.HashMap.ofList ((Lower.qwenWeights c w).toList.map fun (nm, _, v) => (nm, v))
    let lowerSame := sameArr (Lower.forwardQwen35 (m := Id) c (fun nm => pw.getD nm .empty) want) l
    IO.println s!"  Lower.forwardQwen35 on the reference instance = Qwen35.logits, bit for bit: {lowerSame}"
    if !(ids == want && eL < 1e-12 && worstLse < 1e-11 && eCh < 1e-12 && eStep < 1e-12 && gen == wantG && lowerSame) then
      IO.println "FAIL: Qwen3.5-0.8B-Base"; failures := failures + 1
  else IO.println "Qwen3.5-0.8B-Base: skipped (run scripts/fetch-qwen35.sh to fetch it)"
  -- 4b: the first 4 layers through the lowering vs PyTorch.
  let refFwd := fun (c : Qwen35.Config) (pw : Array (String × List Nat × FloatArray)) (ids : Array Nat) => do
    let m := Std.HashMap.ofList (pw.toList.map fun (nm, _, v) => (nm, v))
    return Lower.forwardQwen35 (m := Id) c (fun nm => m.getD nm .empty) ids
  match ← qwen35Prefix "." refFwd Lower.qwenWeights with
  | some e =>
    IO.println s!"Qwen3.5-0.8B-Base, first 4 layers, through the lowering vs PyTorch float64: logits {sci e} (relative)"
    if !(e < 1e-12) then IO.println "FAIL: Qwen3.5 first 4 layers"; failures := failures + 1
  | none => IO.println "Qwen3.5 first 4 layers: skipped (run scripts/fetch-qwen35.sh to fetch it)"
  if failures == 0 then IO.println "all Gated DeltaNet checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
