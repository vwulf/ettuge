import LMProof.Model
import LMProof.Check
import LMProof.Ops

/-!
`lake exe lmproof-model`: checks on the A1 decoder.

1. **Gradients**: every parameter's gradient from the tape matches central finite
   differences (Float64, step 1e-5) on two tiny models, one with grouped-query
   attention (4 query heads on 2 key/value heads) and one without.
2. **Causality**: changing the last token leaves every earlier position's logits
   unchanged, bit for bit.
3. **RoPE**: the score between a rotated query at position `i` and a rotated key
   at `j` depends only on `i - j`.
4. **RMSNorm**: scaling a row by `c > 0` leaves its output unchanged.
5. **GQA**: with `nKv = nHeads / 2`, copying each key/value head into both of its
   query heads' slots of an `nKv = nHeads` model gives the same logits.
-/

open LMProof.Model ProofFormer.AD LMProof.Check

def tiny (nKv : Nat) : Config :=
  { vocab := 11, dModel := 8, nLayers := 2, nHeads := 4, nKv, headDim := 4, ffn := 12 }

/-- Larger weights than `init`, so every path carries signal. -/
def randParams (c : Config) (seed : Nat) : Params :=
  (c.init seed).mapIdx fun i a =>
    if (c.specs[i]!.1).endsWith "norm.weight" then ProofFormer.Flat.map (· + 0.1 * (i % 3).toFloat) a else ProofFormer.Flat.map (· * 20) a

def gradCheck (c : Config) (seed : Nat) : IO Float := do
  let (batch, n) := (2, 5)
  let ids := randTokens seed (batch * n) c.vocab
  let tgt := randTokens (seed + 1) (batch * n) c.vocab
  let ps := randParams c seed
  let (_, g) := lossAndGrad c ps batch n ids tgt
  let h := 1e-5
  let mut worst := 0.0
  for pi in [0:ps.size] do
    let a := ps[pi]!
    for j in [0:a.size] do
      if (j * 7 + pi) % 3 != 0 then continue
      let lp := loss c (ps.set! pi (a.set! j (a[j]! + h))) batch n ids tgt
      let lm := loss c (ps.set! pi (a.set! j (a[j]! - h))) batch n ids tgt
      let fd := (lp - lm) / (2 * h)
      let an := g[pi]![j]!
      let err := (an - fd).abs / max 1e-6 (an.abs + fd.abs)
      if err > worst then worst := err
  return worst

def main : IO UInt32 := do
  let mut failures := 0
  -- 1. Gradients.
  for nKv in [2, 4] do
    let c := tiny nKv
    let mut worst := 0.0
    for seed in [0:3] do
      worst := max worst (← gradCheck c seed)
    IO.println s!"gradients, nHeads 4 nKv {nKv}: worst relative error vs finite differences {sci worst}"
    if worst > 1e-5 then IO.println "FAIL: gradients"; failures := failures + 1
  -- 2. Causality.
  let c := tiny 2
  let n := 7
  for seed in [0:20] do
    let ps := randParams c seed
    let ids := randTokens seed n c.vocab
    let ids' := ids.set! (n - 1) ((ids[n - 1]! + 1) % c.vocab)
    let a := logits c ps 1 n ids
    let b := logits c ps 1 n ids'
    let early := (n - 1) * c.vocab
    let same := (List.range early).all fun i => a[i]!.toBits == b[i]!.toBits
    let differs := (List.range c.vocab).any fun t => a[early + t]! != b[early + t]!
    if !same || !differs then IO.println s!"FAIL: causality, seed {seed}"; failures := failures + 1
  IO.println "causality: 20 seeds, earlier logits unchanged bit for bit when the last token changes"
  -- 3. RoPE: q_i · k_j depends only on i - j.
  let hd := 8
  let tbl := ropeTables 10000 40 hd
  let mut worstRope := 0.0
  for seed in [0:20] do
    let mut g : Rng := ⟨seed.toUInt64⟩
    let mut q := FloatArray.emptyWithCapacity hd
    let mut k := FloatArray.emptyWithCapacity hd
    for _ in [0:hd] do
      let (x, g') := g.normal; q := q.push x
      let (y, g'') := g'.normal; k := k.push y; g := g''
    let place (v : FloatArray) (pos : Nat) : FloatArray := Id.run do
      let mut rows := zeros (40 * hd)
      for l in [0:hd] do rows := rows.set! (pos * hd + l) v[l]!
      let y := rotate tbl 1 40 40 1 hd rows
      return ⟨(List.range hd).toArray.map fun l => y[pos * hd + l]!⟩
    let dot (a b : FloatArray) := (List.range hd).foldl (fun s l => s + a[l]! * b[l]!) 0.0
    let base := dot (place q 9) (place k 4)
    for shift in [1, 7, 20, 30] do
      let s := dot (place q (9 + shift)) (place k (4 + shift))
      worstRope := max worstRope ((s - base).abs / (base.abs + 1e-12))
  IO.println s!"rope: q·k at (i+s, j+s) vs (i, j), worst relative difference {sci worstRope}"
  if worstRope > 1e-9 then IO.println "FAIL: rope"; failures := failures + 1
  -- 4. RMSNorm scale invariance.
  let x : FloatArray := ⟨#[0.3, -1.2, 2.0, 0.7, -0.1, 5.0]⟩
  let w : FloatArray := ⟨#[1, 0.5, 2, 1, 1, -1]⟩
  let run (x : FloatArray) : FloatArray :=
    let p : Tape (Var []) := do rmsnorm 0 1 6 (← leaf (s := []) ⟨x⟩) (← leaf (s := []) ⟨w⟩)
    let (v, t) := p.run #[]
    t[v.id]!.value
  let y := run x
  let y' := run (ProofFormer.Flat.map (· * 37.5) x)
  let worstNorm := (List.range 6).foldl (fun m i => max m ((y[i]! - y'[i]!).abs)) 0.0
  IO.println s!"rmsnorm: scaling a row by 37.5 changes its output by at most {sci worstNorm}"
  if worstNorm > 1e-12 then IO.println "FAIL: rmsnorm"; failures := failures + 1
  -- 5. GQA as MHA with copied heads.
  let g := tiny 2
  let m := tiny 4
  let mut worstGqa := 0.0
  for seed in [0:5] do
    let ps := randParams g seed
    let dup (a : FloatArray) : FloatArray := Id.run do
      -- kv head kh serves query heads 2kh and 2kh+1: lay it out twice.
      let mut out := FloatArray.emptyWithCapacity (2 * a.size)
      let rows := a.size / g.dModel
      for r in [0:2 * rows] do
        let src := (r / g.headDim / 2) * g.headDim + r % g.headDim
        for col in [0:g.dModel] do
          out := out.push a[src * g.dModel + col]!
      return out
    let ps' := ps.mapIdx fun i a =>
      let nm := g.specs[i]!.1
      if nm.endsWith "k_proj.weight" || nm.endsWith "v_proj.weight" then dup a else a
    let ids := randTokens seed 6 g.vocab
    let a := logits g ps 1 6 ids
    let b := logits m ps' 1 6 ids
    worstGqa := (List.range a.size).foldl (fun w i => max w ((a[i]! - b[i]!).abs)) worstGqa
  IO.println s!"gqa: nKv 2 vs the same weights copied into nKv 4, worst logit difference {sci worstGqa}"
  if worstGqa > 1e-12 then IO.println "FAIL: gqa"; failures := failures + 1
  -- 6. The decoder written over `Lower.Ops`, on the reference instance, is the tape's.
  let mut sameRef := true
  for seed in [0:5] do
    let cfg := tiny (if seed % 2 == 0 then 2 else 4)
    let cfg := { cfg with tied := seed == 4 }
    let ps := randParams cfg seed
    let ids := randTokens seed 12 cfg.vocab
    let a := logits cfg ps 2 6 ids
    let b : FloatArray := LMProof.Lower.forward (m := Id) cfg (LMProof.Lower.Net.ofParams cfg ps) 2 6 ids
    sameRef := sameRef && sameArr a b
  IO.println s!"Lower.forward over the reference kernels equals the tape's logits bit for bit: {sameRef}"
  if !sameRef then IO.println "FAIL: Lower.forward"; failures := failures + 1
  if failures == 0 then
    IO.println "all model checks pass"; return 0
  else
    IO.println s!"{failures} failures"; return 1
