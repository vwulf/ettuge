import LMProof.Moe
import LMProof.Check
import LMProof.Ops
import LMProof.BackendCheck

/-!
`lmproof-moe [greedy-tokens]`: the mixture-of-experts layer (A3), checked. Exits non-zero on a
failure.

1. **Dispatch equals the dense mixture, on `Float`.** `dispatch_eq_dense`
   proves it over any scalars with the laws; on `Float` (where `0 · y` can be
   `-0`) it is tested: random layers, 1 to 4 of 2 to 8 experts per row,
   compared bit for bit.
2. **Routing.** Each row gets `k` distinct experts whose weights sum to 1, the
   largest probabilities of the softmax.
3. **The decoder over any backend.** `Lower.forwardRouted` with
   `Net.mixtral` on the reference instance gives `Moe.logits`' logits and
   router logits bit for bit, on small random Mixtrals, so the backends of
   `lmproof-torch`, `lmproof-jax` and `lmproof-tile` are checked against it.
4. **TinyMixtral-4x248M-MoE**, when `scripts/fetch-tinymixtral.sh` has fetched
   it, against Hugging Face's `MixtralForCausalLM` in float64 as recorded in
   `test/tinymixtral.safetensors` by `scripts/make-moe-fixtures.py`: every
   layer's router logits, chosen experts and weights; the logits at the
   recorded vocabulary entries and every position's log-sum-exp; the
   load-balancing loss; and greedy decoding, the whole sequence recomputed at
   each step, for the first `greedy-tokens` of the recorded 12 (default 4: a
   step takes about 20 s).
-/

open LMProof LMProof.Model LMProof.Check LMProof.Moe

def rel (a b : FloatArray) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

def randArr (g : Rng) (n : Nat) (s : Float) : FloatArray × Rng := Id.run do
  let mut g := g
  let mut a := FloatArray.emptyWithCapacity n
  for _ in [0:n] do
    let (u, g') := g.uniform
    g := g'
    a := a.push (s * (2 * u - 1))
  return (a, g)

def randLayer (d f E : Nat) (seed : Nat) : Layer × FloatArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 6364136223846793005 + 1442695040888963407⟩
  let (router, g1) := randArr g (E * d) 1.0
  g := g1
  let mut w1 := #[]
  let mut w3 := #[]
  let mut w2 := #[]
  for _ in [0:E] do
    let (a, g1) := randArr g (f * d) 0.5
    let (b, g2) := randArr g1 (f * d) 0.5
    let (c, g3) := randArr g2 (d * f) 0.5
    g := g3
    w1 := w1.push a
    w3 := w3.push b
    w2 := w2.push c
  let (h, _) := randArr g (13 * d) 1.0
  return ({ router, w1, w3, w2 }, h)

def main (args : List String) : IO UInt32 := do
  let nGreedy := (args[0]? >>= String.toNat?).getD 4
  let mut failures := 0
  -- 1 and 2: random layers.
  let mut same := 0
  let mut routeOk := true
  let mut n := 0
  for seed in [0:40] do
    let E := 2 + seed % 7
    let k := 1 + seed % (min E 4)
    let (d, f, rows) := (8, 12, 13)
    let (L, h) := randLayer d f E seed
    let (out, lg) := layer d f E k rows L h
    let dense := layerDense d f E k rows L h
    n := n + 1
    if sameArr out dense then same := same + 1
    for r in [0:rows] do
      let sel := route E k lg r
      let p := softmaxAt lg (r * E) E
      let ws := sel.foldl (fun a (_, w) => a + w) (0 : Float)
      let es := sel.map (·.1)
      let worstIn := sel.foldl (fun m (e, _) => min m p[e]!) (1 : Float)
      let bestOut := (List.range E).foldl (fun m e => if es.contains e then m else max m p[e]!) (0 : Float)
      if !(sel.length == k && es.eraseDups.length == k && (ws - 1).abs < 1e-15 && bestOut ≤ worstIn) then
        routeOk := false
  IO.println s!"dispatch vs the dense mixture with zeroed experts, Float: {same} of {n} random layers equal bit for bit (2-8 experts, top 1-4)"
  IO.println s!"routing: k distinct experts, weights summing to 1, the largest probabilities: {routeOk}"
  if same != n || !routeOk then IO.println "FAIL: random layers"; failures := failures + 1
  -- 3: LMProof.Lower's decoder with MoE MLPs, on the reference instance.
  let mut lowerSame := true
  for (nKv, E, k, seed) in [(4, 4, 2, 0), (2, 3, 1, 1), (1, 8, 2, 2), (2, 5, 3, 3)] do
    let (c, w) := BackendCheck.tinyMoe nKv E k seed
    let get := fun nm => w.getD nm .empty
    let ids := randTokens seed 14 c.base.vocab
    let (l, rs) := Moe.logits c get 2 7 ids
    let (l', rs') := Lower.forwardRouted (m := Id) c.base (Lower.Net.mixtral c get) 2 7 ids
    if !(sameArr l l' && rs.size == rs'.size && (rs.zip rs').all fun (a, b) => sameArr a b) then
      lowerSame := false
  IO.println s!"Lower.forwardRouted with MoE MLPs on the reference instance = Moe.logits, bit for bit (4 small Mixtrals): {lowerSame}"
  if !lowerSame then IO.println "FAIL: Lower with MoE"; failures := failures + 1
  -- 4: TinyMixtral-4x248M-MoE.
  let dir := ".lake/tinymixtral"
  if ← System.FilePath.pathExists s!"{dir}/model-00001-of-00001.safetensors" then
    let c ← Moe.loadConfig s!"{dir}/config.json"
    let file ← Safetensors.load s!"{dir}/model-00001-of-00001.safetensors"
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    let fx ← Safetensors.load "test/tinymixtral.safetensors"
    let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
    let ids := (get "ids").data.map (·.toUInt64.toNat)
    let t0 ← IO.monoMsNow
    let (l, routers) := Moe.logits c w 1 ids.size ids
    let t1 ← IO.monoMsNow
    let b := c.base
    let E := c.experts
    -- Router logits, experts and weights, layer by layer.
    let wantRl := get "router_logits"
    let mut worstRl := 0.0
    let mut expertsSame := true
    let mut worstW := 0.0
    for (rl, i) in routers.zipIdx do
      let seg : FloatArray := ⟨wantRl.data.extract (i * ids.size * E) ((i + 1) * ids.size * E)⟩
      worstRl := max worstRl (rel rl seg)
      for r in [0:ids.size] do
        let sel := route E c.topK rl r
        for ((e, wt), j) in sel.zipIdx do
          let pos := (i * ids.size + r) * c.topK + j
          if (get "top_experts")[pos]!.toUInt64.toNat != e then expertsSame := false
          worstW := max worstW (wt - (get "top_weights")[pos]!).abs
    IO.println s!"TinyMixtral-4x248M-MoE ({b.nLayers} layers, {E} experts, top {c.topK}), {ids.size} tokens, vs PyTorch float64: router logits {sci worstRl} (relative), same experts chosen: {expertsSame}, routing weights {sci worstW}"
    -- Logits.
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let want := get "logits"
    let lse := get "lse"
    let mut worstL := 0.0
    let mut worstLse := 0.0
    let mut scale := 1e-300
    for r in [0:ids.size] do
      for (col, j) in cols.zipIdx do
        worstL := max worstL (l[r * b.vocab + col]! - want[r * cols.size + j]!).abs
        scale := max scale want[r * cols.size + j]!.abs
      let mut mx := -1e300
      for v in [0:b.vocab] do mx := max mx l[r * b.vocab + v]!
      let mut z := 0.0
      for v in [0:b.vocab] do z := z + Float.exp (l[r * b.vocab + v]! - mx)
      worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
    IO.println s!"  logits at {cols.size} entries {sci (worstL / scale)} (relative), log-sum-exp {sci worstLse}; {t1 - t0} ms"
    -- The load-balancing loss.
    let aux := auxLoss E c.topK ids.size routers
    let a64 := (get "aux64")[0]!
    let ahf := (get "aux_hf")[0]!
    IO.println s!"  load-balancing loss {aux}: vs float64 {sci ((aux - a64).abs / a64)}, vs Hugging Face's float32 {sci ((aux - ahf).abs / ahf)} (relative)"
    -- Greedy decoding.
    let recorded := (get "greedy").data.map (·.toUInt64.toNat)
    let greedy := recorded.extract 0 (min recorded.size (ids.size + nGreedy))
    let mut seq := ids
    while seq.size < greedy.size do
      let (l, _) := Moe.logits c w 1 seq.size seq
      let r := seq.size - 1
      let mut best := 0
      for v in [0:b.vocab] do
        if l[r * b.vocab + v]! > l[r * b.vocab + best]! then best := v
      seq := seq.push best
    let t2 ← IO.monoMsNow
    IO.println s!"  greedy, {greedy.size - ids.size} of {recorded.size - ids.size} recorded tokens: same as PyTorch: {seq == greedy} ({t2 - t1} ms)"
    if !(worstRl < 1e-12 && expertsSame && worstW < 1e-12 && worstL / scale < 1e-12 && worstLse < 1e-11 &&
        (aux - a64).abs / a64 < 1e-12 && (aux - ahf).abs / ahf < 1e-6 && seq == greedy) then
      IO.println "FAIL: TinyMixtral"; failures := failures + 1
  else
    IO.println "TinyMixtral-4x248M-MoE: skipped (run scripts/fetch-tinymixtral.sh to fetch it)"
  if failures == 0 then IO.println "all MoE checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
