import LMProof.MlaDecode
import LMProof.Check
import LMProof.Safetensors
import LMProof.MlaLower
import LMProof.BackendCheck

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
4. **The compressed cache** (`MlaDecode`): on random models, one token at a time gives the
   rows of the absorbed `logits` bit for bit (proved: `prefill_logits`; this runs the
   compiled code), and the cache has the proved size.
5. **yujiepan/deepseek-v3.1-tiny-random**, when `scripts/fetch-tinydeepseek.sh`
   has fetched it, against Hugging Face's `DeepseekV3ForCausalLM` in float64
   as recorded in `test/tinydeepseek.safetensors` by
   `scripts/make-mla-fixtures.py`: the MoE layer's router logits, chosen
   experts and weights; the logits at the recorded vocabulary entries and every
   position's log-sum-exp, for both attention forms and from the compressed cache; and 12
   greedy tokens decoded with the cache.
-/

open LMProof LMProof.Check LMProof.Mla
open LMProof.BackendCheck (tinyMla randMlaWeights)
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
    let c := tinyMla seed
    let w := randMlaWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 14 c.vocab
    let (le, re) := logits c get 2 7 ids
    let (la, ra) := logits c get 2 7 ids (absorbed := true)
    worst := max worst (rel la le)
    for (x, y) in ra.zip re do worst := max worst (rel x y)
  IO.println s!"absorbed vs expanded attention, 12 random MLA models (with and without q rank, YaRN, interleave; dense and MoE layers): logits {sci worst} (relative)"
  if !(worst < 1e-12) then IO.println "FAIL: absorbed vs expanded"; failures := failures + 1
  -- 2b: the decoder over any backend (`Lower.forwardMla`) on the reference instance.
  let mut worstLower := 0.0
  for seed in [0:12] do
    let c := tinyMla seed
    let w := randMlaWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 14 c.vocab
    let (le, re) := logits c get 2 7 ids
    let (ll, rl) := Lower.forwardMla (m := Id) c get 2 7 ids
    worstLower := max worstLower (rel ll le)
    for (x, y) in rl.zip re do worstLower := max worstLower (rel x y)
  IO.println s!"Lower.forwardMla (absorbed, as multi-query attention over latents) on the reference instance vs Mla.logits: {sci worstLower} (relative)"
  if !(worstLower < 1e-12) then IO.println "FAIL: Lower.forwardMla"; failures := failures + 1
  -- 3: routing.
  let mut routeOk := true
  for seed in [0:20] do
    let c := tinyMla seed
    let w := randMlaWeights c seed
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
  -- 4: the compressed cache.
  let mut cacheSame := true
  let mut sizes := true
  for seed in [0:12] do
    let c := tinyMla seed
    let w := randMlaWeights c seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 17 c.vocab
    let (rows, cache) := prefill c get ids
    if !sameArr (rows.foldl Decode.appendRow .empty) (logits c get 1 ids.size ids (absorbed := true)).1 then cacheSame := false
    if cache.rows.any (·.size != ids.size * c.cachedPerToken) then sizes := false
  IO.println s!"decoding from the compressed cache = the absorbed forward pass, bit for bit, 12 random models of 17 tokens: {cacheSame}; cache sizes as proved: {sizes}"
  if !(cacheSame && sizes) then IO.println "FAIL: compressed cache"; failures := failures + 1
  -- 5: the checkpoint.
  let dir := ".lake/tinydeepseek"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Mla.loadConfig s!"{dir}/config.json"
    let w ← Safetensors.loadWeights s!"{dir}/model.safetensors" c.specs
    let fx ← Safetensors.load "test/tinydeepseek.safetensors"
    let get := fx.data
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
    let (rows, cache) := prefill c w ids
    let cached := rows.foldl Decode.appendRow .empty
    let (cL, cLse) := check cached
    let same := sameArr cached la
    let full := c.expandedPerToken
    IO.println s!"  from the compressed cache: {sci cL}, {sci cLse}; equal to the absorbed pass bit for bit: {same}; {c.cachedPerToken} numbers per token and layer, against {full} for every head's keys and values ({fmt (full.toFloat / c.cachedPerToken.toFloat)}x)"
    let mut seq := ids
    let mut cache := cache
    let mut l := rows.back?.getD .empty
    let mut minGap := 1e300
    let t0 ← IO.monoMsNow
    while seq.size < greedy.size do
      let best := Decode.argmax l
      let mut second := -1e300
      for v in [0:c.vocab] do
        if v != best then second := max second l[v]!
      minGap := min minGap (l[best]! - second)
      seq := seq.push best
      let (l', cache') := cache.step c w best
      l := l'; cache := cache'
    let ms := (← IO.monoMsNow) - t0
    IO.println s!"  greedy from the compressed cache, {greedy.size - ids.size} tokens: same as PyTorch: {seq == greedy} (smallest top-two gap {sci minGap}); {ms / (greedy.size - ids.size)} ms per token"
    if !(worstRl < 1e-12 && expertsSame && worstW < 1e-12 && eL < 1e-12 && aL < 1e-12 && cL < 1e-12 && same &&
        eLse < 1e-11 && aLse < 1e-11 && cLse < 1e-11 && seq == greedy) then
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
