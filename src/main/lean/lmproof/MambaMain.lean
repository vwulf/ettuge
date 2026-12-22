import LMProof.MambaLower
import LMProof.BackendCheck
import LMProof.Check
import LMProof.Safetensors
import LMProof.HfTokenizer

/-!
`lmproof-mamba`: Mamba (A8), checked. Exits non-zero on a failure.

1. **The scan, on integers and on `Float`.** `scanDC_states` holds over any
   commutative semiring: on random `Int` recurrences the parallel scan's
   states equal the step-by-step ones exactly. On `Float`, regrouping changes
   the rounding: the two agree to about 1e-15 relative.
2. **Mamba-130M**, when `scripts/fetch-mamba130m.sh` has fetched it, against
   Hugging Face's `MambaForCausalLM` in float64 as recorded in
   `test/mamba130m.safetensors` by `scripts/make-mamba-fixtures.py`: the
   prompt's ids (GPT-NeoX's tokenizer, through `HfTokenizer`); the logits at
   the recorded entries and every log-sum-exp; the same with `scanDC` in
   place of the sequential scan; decoding token by token with a
   constant-size state (bit for bit the whole-sequence logits); and 8 greedy
   tokens.
-/

open LMProof LMProof.Check LMProof.Mamba
open LMProof.Model (Rng sci)

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: the scan.
  let mut g : Rng := ⟨5⟩
  let mut intSame := true
  let mut worstF := 0.0
  for trial in [0:300] do
    let n := 1 + trial % 40
    let mut si : List (Int × Int) := []
    let mut sf : List (Float × Float) := []
    for _ in [0:n] do
      let (u, g1) := g.uniform
      let (v, g2) := g1.uniform
      g := g2
      let ai : Int := ((u * 7).floor.toUInt64.toNat : Int) - 3
      let bi : Int := ((v * 21).floor.toUInt64.toNat : Int) - 10
      si := si ++ [(ai, bi)]
      sf := sf ++ [(0.5 + u, 2 * v - 1)]
    intSame := intSame && (scanDC si).map (apply · 2) == seqScan 2 si
    let a := (scanDC sf).map (apply · 0)
    let b := seqScan 0 sf
    let mut m := 1e-300
    for x in b do m := max m x.abs
    for (x, y) in a.zip b do worstF := max worstF ((x - y).abs / m)
  IO.println s!"the scan on 300 random recurrences: parallel = sequential on integers exactly: {intSame}; on Float {sci worstF} (relative)"
  if !(intSame && worstF < 1e-13) then IO.println "FAIL: scan"; failures := failures + 1
  -- 2: the lowering, on random models.
  let mut lowerRand := true
  for seed in [0:6] do
    let c := BackendCheck.tinyMamba seed
    let wm := BackendCheck.randMambaWeights c seed
    let w := fun nm => wm.getD nm .empty
    let ids := (Array.range 7).map fun t => (t * 7 + seed * 3) % c.vocab
    lowerRand := lowerRand && sameArr (Lower.forwardMamba (m := Id) c w ids) (logits c w ids)
  IO.println s!"Lower.forwardMamba on the reference instance = Mamba.logits, 6 random models, bit for bit: {lowerRand}"
  if !lowerRand then IO.println "FAIL: lowering"; failures := failures + 1
  -- 3: Mamba-130M.
  let dir := ".lake/mamba130m"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Mamba.loadConfig s!"{dir}/config.json"
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let fx ← Safetensors.load "test/mamba130m.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let want := (get "ids").data.map (·.toUInt64.toNat)
    let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
    let ids := ((tok.encode "The Lean theorem prover is").getD []).toArray
    IO.println s!"GPT-NeoX ids of the prompt: the same as Hugging Face's: {ids == want}"
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let wantL := get "logits"
    let lse := get "lse"
    let n := want.size
    let compare := fun (l : FloatArray) => Id.run do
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
      return (worst / scale, worstLse)
    let t0 ← IO.monoMsNow
    let l := logits c w want
    let ms := (← IO.monoMsNow) - t0
    let (eL, eLse) := compare l
    let lDc := logits c w want .dc
    let (eDc, _) := compare lDc
    let (lStep, gen) := stepDecode c w want 8
    let stepSame := sameArr lStep l
    let lowerSame := sameArr (Lower.forwardMamba (m := Id) c w want) l
    let wantG := (get "greedy").data.map (·.toUInt64.toNat)
    IO.println s!"Mamba-130M ({c.nLayers} layers, {c.dModel} wide, state {c.nState}) vs PyTorch float64, {n} tokens: logits at {cols.size} entries {sci eL} (relative), log-sum-exp {sci eLse}; {ms} ms"
    IO.println s!"  with the parallel scan: {sci eDc}; token by token with a constant-size state = whole sequence, bit for bit: {stepSame}"
    IO.println s!"  Lower.forwardMamba on the reference instance = Mamba.logits, bit for bit: {lowerSame}"
    IO.println s!"  8 greedy tokens the same as Hugging Face's: {gen == wantG} ({repr ((tok.decodeString? gen.toList).getD "?")})"
    if !(ids == want && eL < 1e-12 && eLse < 1e-11 && eDc < 1e-12 && stepSame && lowerSame && gen == wantG) then
      IO.println "FAIL: Mamba-130M"; failures := failures + 1
  else IO.println "Mamba-130M: skipped (run scripts/fetch-mamba130m.sh to fetch it)"
  if failures == 0 then IO.println "all Mamba checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
