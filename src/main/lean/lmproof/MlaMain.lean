import LMProof.Mla
import LMProof.Check
import LMProof.Safetensors

/-!
`lmproof-mla`: multi-head latent attention (A4), checked. Exits non-zero on a
failure.

1. **The absorption statement, on integers.** `headAbsorbed_eq` holds over any
   commutative semiring; evaluating both sides on random `Int` heads (where
   arithmetic is exact) shows them equal, a check that the definitions say
   what the theorem is about.
2. **Absorbed vs expanded, on `Float`.** Random DeepSeek-style models (with
   and without a query rank, interleaved RoPE or not, YaRN or not, dense and
   MoE layers): the logits of the two attention forms, relative difference.
3. **Routing.** DeepSeek's router picks `k` distinct experts, all in the kept
   groups, with weights summing to `routed_scaling_factor`.
4. **yujiepan/deepseek-v3.1-tiny-random**, when `scripts/fetch-tinydeepseek.sh`
   has fetched it, against Hugging Face's `DeepseekV3ForCausalLM` in float64
   as recorded in `test/tinydeepseek.safetensors` by
   `scripts/make-mla-fixtures.py`: the MoE layer's router logits, chosen
   experts and weights; the logits at the recorded vocabulary entries and every
   position's log-sum-exp, for both attention forms; and 12 greedy tokens.
-/

open LMProof LMProof.Check LMProof.Mla
open LMProof.Model (Rng sci)

def rel (a b : FloatArray) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

/-- Random integers in `[-5, 5]`. -/
def randInts (g : Rng) (n : Nat) : List Int × Rng := Id.run do
  let mut g := g
  let mut out := #[]
  for _ in [0:n] do
    let (u, g') := g.uniform
    g := g'
    out := out.push ((u * 11).floor.toInt64.toInt - 5)
  return (out.toList, g)

/-- A small random config. -/
def tinyCfg (seed : Nat) : Mla.Config :=
  { vocab := 37, dModel := 12, nLayers := 2, nHeads := 1 + seed % 3,
    qLora := if seed % 2 == 0 then some 6 else none, kvLora := 5 + seed % 3, nope := 4, rope := 4,
    vDim := 3 + seed % 2, ffn := 20, eps := 1e-6, ropeTheta := 10000,
    yarn := if seed % 3 == 0 then none else some { factor := 40, mscale := 1, mscaleAllDim := 1, origMax := 64 },
    interleave := seed % 2 == 1, firstDense := 1, experts := 8, topK := 3, nGroup := 4, topKGroup := 2,
    moeFfn := 6, nShared := 1, routedScale := 2.5, normTopK := true }

def randWeights (c : Mla.Config) (seed : Nat) : Std.HashMap String FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 3⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let n := shape.foldl (· * ·) 1
    let norm := name.endsWith "norm.weight"
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then 0.5 + u else if name.endsWith "bias" then 0.2 * (2 * u - 1) else 0.7 * (2 * u - 1))
    w := w.insert name a
  return w

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: the statement on integers.
  let mut intSame := true
  let mut g : Rng := ⟨12345⟩
  for t in [0:200] do
    let dc := 1 + t % 5
    let dn := 1 + t % 4
    let dv := 1 + (t / 3) % 4
    let len := 1 + (t / 2) % 6
    let mut rowsK := #[]
    for _ in [0:dn] do
      let (r, g') := randInts g dc; g := g'; rowsK := rowsK.push r
    let mut rowsV := #[]
    for _ in [0:dv] do
      let (r, g') := randInts g dc; g := g'; rowsV := rowsV.push r
    let (qn, g1) := randInts g dn
    let (qr, g2) := randInts g1 2
    g := g2
    let mut cs := #[]
    let mut krs := #[]
    for _ in [0:len] do
      let (c, g') := randInts g dc; g := g'; cs := cs.push c
      let (k, g') := randInts g 2; g := g'; krs := krs.push k
    -- Any map from scores to weights: here a fixed nonlinear one.
    let weights := fun (s : List Int) => s.map fun x => x * x + 1
    let a := headAbsorbed weights rowsK.toList rowsV.toList qn qr cs.toList krs.toList dc
    let e := headExpanded weights rowsK.toList rowsV.toList qn qr cs.toList krs.toList
    if a != e then intSame := false
  IO.println s!"absorbed head = expanded head on 200 random integer heads (exact arithmetic): {intSame}"
  if !intSame then IO.println "FAIL: absorption on integers"; failures := failures + 1
  -- 2: the two forms on Float.
  let mut worst := 0.0
  for seed in [0:12] do
    let c := tinyCfg seed
    let w := randWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 14 c.vocab
    let (le, re) := logits c get 2 7 ids
    let (la, ra) := logits c get 2 7 ids (absorbed := true)
    worst := max worst (rel la le)
    for (x, y) in ra.zip re do worst := max worst (rel x y)
  IO.println s!"absorbed vs expanded attention, 12 random MLA models (with and without q rank, YaRN, interleave; dense and MoE layers): logits {sci worst} (relative)"
  if !(worst < 1e-12) then IO.println "FAIL: absorbed vs expanded"; failures := failures + 1
  -- 3: routing.
  let mut routeOk := true
  for seed in [0:20] do
    let c := tinyCfg seed
    let w := randWeights c seed
    let (lg, _) := randArrPair seed (6 * c.experts)
    let bias := w.getD "model.layers.1.mlp.gate.e_score_correction_bias" .empty
    for r in [0:6] do
      let sel := routeDs c bias lg r
      let es := sel.map (·.1)
      let per := c.experts / c.nGroup
      let groups := (es.map (· / per)).eraseDups
      let s := sel.foldl (fun a (_, v) => a + v) 0
      if !(sel.length == c.topK && es.eraseDups.length == c.topK && groups.length ≤ c.topKGroup &&
          (s - c.routedScale).abs < 1e-12) then routeOk := false
  IO.println s!"DeepSeek routing: k distinct experts in at most topk_group groups, weights summing to the routed scale: {routeOk}"
  if !routeOk then IO.println "FAIL: routing"; failures := failures + 1
  -- 4: the checkpoint.
  let dir := ".lake/tinydeepseek"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Mla.loadConfig s!"{dir}/config.json"
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let fx ← Safetensors.load "test/tinydeepseek.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let ids := (get "ids").data.map (·.toUInt64.toNat)
    let t0 ← IO.monoMsNow
    let (l, routers) := logits c w 1 ids.size ids
    let t1 ← IO.monoMsNow
    let (la, _) := logits c w 1 ids.size ids (absorbed := true)
    let rl := routers.getD 0 .empty
    let worstRl := rel rl (get "router_logits")
    let bias := w s!"model.layers.{c.firstDense}.mlp.gate.e_score_correction_bias"
    let mut expertsSame := true
    let mut worstW := 0.0
    for r in [0:ids.size] do
      for ((e, wt), j) in (routeDs c bias rl r).zipIdx do
        let pos := r * c.topK + j
        if (get "top_experts")[pos]!.toUInt64.toNat != e then expertsSame := false
        worstW := max worstW (wt - (get "top_weights")[pos]!).abs
    IO.println s!"yujiepan/deepseek-v3.1-tiny-random ({c.nLayers} layers, MLA rank {c.kvLora}, {c.experts} experts, top {c.topK}), {ids.size} tokens, vs PyTorch float64: router logits {sci worstRl} (relative), same experts: {expertsSame}, weights {sci worstW}"
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let want := get "logits"
    let lse := get "lse"
    let check (l : FloatArray) : Float × Float := Id.run do
      let mut worstL := 0.0
      let mut scale := 1e-300
      let mut worstLse := 0.0
      for r in [0:ids.size] do
        for (col, j) in cols.zipIdx do
          worstL := max worstL (l[r * c.vocab + col]! - want[r * cols.size + j]!).abs
          scale := max scale want[r * cols.size + j]!.abs
        let mut mx := -1e300
        for v in [0:c.vocab] do mx := max mx l[r * c.vocab + v]!
        let mut z := 0.0
        for v in [0:c.vocab] do z := z + Float.exp (l[r * c.vocab + v]! - mx)
        worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
      return (worstL / scale, worstLse)
    let (eL, eLse) := check l
    let (aL, aLse) := check la
    IO.println s!"  logits at {cols.size} entries, log-sum-exp: expanded {sci eL}, {sci eLse}; absorbed {sci aL}, {sci aLse}; {t1 - t0} ms"
    let greedy := (get "greedy").data.map (·.toUInt64.toNat)
    let mut seq := ids
    let mut minGap := 1e300
    while seq.size < greedy.size do
      let (l, _) := logits c w 1 seq.size seq (absorbed := true)
      let r := seq.size - 1
      let mut best := 0
      for v in [0:c.vocab] do
        if l[r * c.vocab + v]! > l[r * c.vocab + best]! then best := v
      let mut second := -1e300
      for v in [0:c.vocab] do
        if v != best then second := max second l[r * c.vocab + v]!
      minGap := min minGap (l[r * c.vocab + best]! - second)
      seq := seq.push best
    IO.println s!"  greedy with absorbed attention, {greedy.size - ids.size} tokens: same as PyTorch: {seq == greedy} (smallest top-two gap {sci minGap})"
    if !(worstRl < 1e-12 && expertsSame && worstW < 1e-12 && eL < 1e-12 && aL < 1e-12 &&
        eLse < 1e-11 && aLse < 1e-11 && seq == greedy) then
      IO.println "FAIL: tiny DeepSeek"; failures := failures + 1
  else
    IO.println "yujiepan/deepseek-v3.1-tiny-random: skipped (run scripts/fetch-tinydeepseek.sh to fetch it)"
  if failures == 0 then IO.println "all MLA checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
where
  randArrPair (seed n : Nat) : FloatArray × Rng := Id.run do
    let mut g : Rng := ⟨seed.toUInt64 + 555⟩
    let mut a := FloatArray.emptyWithCapacity n
    for _ in [0:n] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (3 * (2 * u - 1))
    return (a, g)
