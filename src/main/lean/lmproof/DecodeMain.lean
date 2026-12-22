import LMProof.Decode

/-!
`lake exe lmproof-decode`: KV-cache decoding and sampling on small random models
(no download).

1. **Cache = recompute**: on GQA, MHA, tied and untied models, the logits after
   each token fed through the cache equal `Model.logits` on the whole sequence,
   bit for bit.
2. **Sampling**: temperature 0 and top-k 1 are the argmax; a fixed seed repeats;
   top-k keeps exactly k tokens; top-p keeps the smallest set reaching p; and
   40,000 draws from a known distribution land within 4 standard errors of every
   probability.
-/

open LMProof.Model LMProof.Decode

def tokens (seed count vocab : Nat) : Array Nat := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 + 7⟩
  let mut out := #[]
  for _ in [0:count] do
    let (x, g') := g.next
    out := out.push (x % vocab.toUInt64).toNat
    g := g'
  return out

def main : IO UInt32 := do
  let mut failures := 0
  -- 1. Cache = recompute.
  let configs : List (String × Config) := [
    ("GQA 4/2", { vocab := 23, dModel := 16, nLayers := 2, nHeads := 4, nKv := 2, headDim := 4, ffn := 24 }),
    ("MHA 2/2", { vocab := 17, dModel := 12, nLayers := 3, nHeads := 2, nKv := 2, headDim := 6, ffn := 20 }),
    ("MQA 3/1 tied", { vocab := 19, dModel := 12, nLayers := 2, nHeads := 3, nKv := 1, headDim := 4, ffn := 16, tied := true, ropeTheta := 100000 })]
  for (name, c) in configs do
    let mut same := true
    for seed in [0:10] do
      let ps := (c.init seed).map fun a => ProofFormer.Flat.map (· * 25) a
      let n := 9
      let ids := tokens seed n c.vocab
      let full := logits c ps 1 n ids
      let (rows, cache) := prefill c ps ids
      if cache.len != n then same := false
      for r in [0:n] do
        let row := rows[r]!
        for v in [0:c.vocab] do
          if row[v]!.toBits != full[r * c.vocab + v]!.toBits then same := false
    IO.println s!"cache vs recompute, {name}: 10 seeds × 9 positions, bit for bit: {same}"
    if !same then failures := failures + 1
  -- 2. Sampling.
  let l : FloatArray := ⟨#[1.0, 2.5, -0.5, 0.3, 2.4, -3.0, 0.0, 1.7]⟩
  let g0 : Rng := ⟨42⟩
  if (sample {} l g0).1 != argmax l || (sample { temperature := 1, topK := 1 } l g0).1 != argmax l then
    IO.println "FAIL: greedy"; failures := failures + 1
  let seq (seed : Nat) := Id.run do
    let mut g : Rng := ⟨seed.toUInt64⟩
    let mut out := #[]
    for _ in [0:50] do
      let (t, g') := sample { temperature := 0.9 } l g
      out := out.push t; g := g'
    return out
  if seq 3 != seq 3 || seq 3 == seq 4 then IO.println "FAIL: seeding"; failures := failures + 1
  let k3 := candidates { temperature := 1, topK := 3 } l
  if k3.map (·.1) != #[1, 4, 7] then IO.println s!"FAIL: top-k {k3.map (·.1)}"; failures := failures + 1
  -- top-p: smallest prefix (by probability) whose mass reaches p.
  let all := candidates { temperature := 1 } l
  let p := 0.8
  let nucleus := candidates { temperature := 1, topP := p } l
  let mass (m : Nat) := (all.extract 0 m).foldl (fun a (_, q) => a + q) 0
  if !(mass nucleus.size ≥ p && mass (nucleus.size - 1) < p) then
    IO.println "FAIL: top-p"; failures := failures + 1
  -- Frequencies.
  let s : Sampling := { temperature := 0.7 }
  let probs := candidates s l
  let draws := 40000
  let mut counts := Array.replicate l.size 0
  let mut g : Rng := ⟨2026⟩
  for _ in [0:draws] do
    let (t, g') := sample s l g
    counts := counts.modify t (· + 1)
    g := g'
  let mut worst := 0.0
  for (i, q) in probs do
    let f := counts[i]!.toFloat / draws.toFloat
    let se := Float.sqrt (q * (1 - q) / draws.toFloat)
    worst := max worst ((f - q).abs / max se 1e-12)
  IO.println s!"sampling: greedy and top-k 1 are the argmax, seeds repeat, top-k 3 keeps {k3.map (·.1)}, top-p {p} keeps {nucleus.size} of {all.size}; {draws} draws at temperature 0.7 within {sci worst} standard errors"
  if worst > 4 then IO.println "FAIL: frequencies"; failures := failures + 1
  if failures == 0 then IO.println "all decoding checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
