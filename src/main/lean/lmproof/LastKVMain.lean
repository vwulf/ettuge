import LMProof.LastKV
import LMProof.Train
import LMProof.Check

/-!
`lake exe lmproof-lastkv`: LastKV on small random models, then a short training
run (no download).

1. **One chunk is A1**: with the chunk at least as long as the sequence, the
   logits equal `LMProof.Model.logits` bit for bit (proved: `LastKVExact.one_chunk`).
   With several chunks the first chunk's rows still do, and later rows differ.
2. **Gradients**: every parameter's gradient from the tape matches central finite
   differences, with three chunks, the last one short, so the gradient flows back
   through the shared history.
3. **Decoding = the chunked forward pass**: the logits after each token fed
   through `Cache.step` equal the forward pass's, bit for bit, for chunk sizes
   from 1 to longer than the sequence (proved: `LastKVExact.prefill_logits`).
4. **Cache size**: after `T` tokens the cache holds `C·⌊T/C⌋ + L·(T mod C)` key
   rows, where A1's holds `L·T` (proved: `LastKVExact.rows_prefill`).
5. **Training**: a few steps on the frozen corpus lower the held-out loss.

`--train [steps]` instead trains three models of the same size on the corpus,
with windows of 32 tokens: A1 over the whole window, LastKV with chunks of 8, and
A1 on 8 tokens at a time (chunks with no history), and prints the held-out loss
of each by chunk of the window.
-/

open LMProof.Model LMProof.LastKV LMProof.Check LMProof.Train

def tiny (nKv : Nat) : Config :=
  { vocab := 11, dModel := 8, nLayers := 2, nHeads := 4, nKv, headDim := 4, ffn := 12 }

/-- Larger weights than `init`, so every path carries signal. -/
def randParams (c : Config) (seed : Nat) : Params :=
  (c.init seed).mapIdx fun i a =>
    if (c.specs[i]!.1).endsWith "norm.weight" then ProofFormer.Flat.map (· + 0.1 * (i % 3).toFloat) a
    else ProofFormer.Flat.map (· * 20) a

/-- Worst relative error of the gradient against a five-point stencil, relative to
the largest gradient entry. -/
def gradCheck (c : Config) (C seed : Nat) : IO Float := do
  let (batch, n) := (2, 8)
  let ids := randTokens seed (batch * n) c.vocab
  let tgt := randTokens (seed + 1) (batch * n) c.vocab
  let ps := randParams c seed
  let (_, g) := lossAndGrad c C ps batch n ids tgt
  let scale := g.foldl (fun m a => max m (maxAbs a)) 0
  let h := 1e-4
  let f := fun (pi j : Nat) (dx : Float) =>
    let a := ps[pi]!
    LMProof.LastKV.loss c C (ps.set! pi (a.set! j (a[j]! + dx))) batch n ids tgt
  let mut worst := 0.0
  for pi in [0:ps.size] do
    for j in [0:ps[pi]!.size] do
      if (j * 7 + pi) % 3 != 0 then continue
      let fd := (f pi j (-2 * h) - 8 * f pi j (-h) + 8 * f pi j h - f pi j (2 * h)) / (12 * h)
      worst := max worst ((g[pi]![j]! - fd).abs / scale)
  return worst

/-- Rows `r` of a `w` wide array. -/
def rowsOf (w : Nat) (X : FloatArray) (r : List Nat) : FloatArray :=
  ⟨(r.foldl (fun acc i => acc ++ (Array.range w).map fun k => X[i * w + k]!) #[])⟩

/-! ## Training -/

/-- Train from `st` for `steps` steps with `lg` as the loss and gradient. -/
def trainWith (c : Config) (s : Settings) (lg : Params → Array Nat → Array Nat → Float × Params)
    (tokens : Array Nat) (steps : Nat) (st : State) (name : String) (verbose : Bool) : IO State := do
  let mut st := st
  let t0 ← IO.monoMsNow
  while st.step < steps do
    let (ids, tgt) := batchAt s tokens st.step
    let (l, g) := lg st.params ids tgt
    st := adamw c s st g
    if verbose && st.step % 50 == 0 then
      IO.println s!"  {name} step {st.step}: loss {fmt l}"; (← IO.getStdout).flush
  if verbose then IO.println s!"  {name}: {steps} steps in {(← IO.monoMsNow) - t0} ms"
  return st

/-- Held-out cross-entropy by chunk of the window: the mean over `count` fixed
windows of `n` tokens of the loss at positions `[k·C, (k+1)·C)`, from logits that
`run` gives for one window. -/
def lossByChunk (c : Config) (n C count : Nat) (tokens : Array Nat) (run : Array Nat → FloatArray) :
    Array Float := Id.run do
  let stride := (tokens.size - n - 1) / count
  let mut sums := Array.replicate ((n + C - 1) / C) 0.0
  for b in [0:count] do
    let ids := tokens.extract (b * stride) (b * stride + n)
    let ls := run ids
    for r in [0:n] do
      let row := rowsOf c.vocab ls [r]
      let (l, _) := crossEntropyRows 1 c.vocab #[tokens[b * stride + r + 1]!] row
      sums := sums.modify (r / C) (· + l)
  return sums.map (· / (count * C).toFloat)

def fmtRow (xs : Array Float) : String := " ".intercalate (xs.map fmt).toList

def train (steps : Nat) : IO UInt32 := do
  let (tok, trainIds, valIds) ← corpus "test/corpus/lean-stack-why.md" 256
  let c : Config := { vocab := tok.vocabSize, dModel := 64, nLayers := 2, nHeads := 4, nKv := 2, headDim := 16, ffn := 176 }
  let n := 32
  let C := 8
  let s : Settings := { n, steps }
  IO.println s!"{c.numParams} parameters each ({c.nLayers} layers, d {c.dModel}); windows of {n} tokens, batch {s.batch}, {steps} steps; LastKV chunks of {C}"
  let st0 := State.init c s
  let a1 ← trainWith c s (fun ps ids tgt => LMProof.Model.lossAndGrad c ps s.batch n ids tgt) trainIds steps st0 "A1" true
  let lk ← trainWith c s (fun ps ids tgt => LMProof.LastKV.lossAndGrad c C ps s.batch n ids tgt) trainIds steps st0 "LastKV" true
  -- A1 on chunks with no history: windows of C tokens, as many tokens per batch.
  let sC : Settings := { s with n := C, batch := s.batch * (n / C) }
  let iso ← trainWith c sC (fun ps ids tgt => LMProof.Model.lossAndGrad c ps sC.batch C ids tgt) trainIds steps st0
    "chunks alone" true
  let count := 64
  let byA1 := lossByChunk c n C count valIds fun ids => LMProof.Model.logits c a1.params 1 n ids
  let byLk := lossByChunk c n C count valIds fun ids => LMProof.LastKV.logits c C lk.params 1 n ids
  -- Each chunk on its own: A1 on C tokens at a time.
  let byIso := lossByChunk c n C count valIds fun ids =>
    (List.range (n / C)).foldl (fun acc k => LMProof.Decode.appendRow acc (LMProof.Model.logits c iso.params 1 C (ids.extract (k * C) (k * C + C))))
      .empty
  let switched := lossByChunk c n C count valIds fun ids => LMProof.LastKV.logits c C a1.params 1 n ids
  let mean (xs : Array Float) := xs.foldl (· + ·) 0 / xs.size.toFloat
  IO.println s!"held-out loss by chunk of the window (positions 0-7, 8-15, 16-23, 24-31), {count} windows:"
  IO.println s!"  A1, whole window:              {fmtRow byA1}   mean {fmt (mean byA1)}"
  IO.println s!"  LastKV, chunks of {C}:           {fmtRow byLk}   mean {fmt (mean byLk)}"
  IO.println s!"  chunks alone (no history):     {fmtRow byIso}   mean {fmt (mean byIso)}"
  IO.println s!"  A1's weights run as LastKV:    {fmtRow switched}   mean {fmt (mean switched)}"
  let lc := c.nLayers
  IO.println s!"cache after {n} tokens: A1 {lc * n} key rows per sequence, LastKV {C * (n / C) + lc * (n % C)} (at most {n + lc * (C - 1)} between chunk ends)"
  return 0

def main (args : List String) : IO UInt32 := do
  match args with
  | ["--train"] => return ← train 300
  | ["--train", k] => return ← train (k.toNat?.getD 300)
  | _ => pure ()
  let mut failures := 0
  -- 1. One chunk is A1.
  for nKv in [1, 2, 4] do
    let c := tiny nKv
    let mut same := true
    let mut firstSame := true
    let mut laterDiffer := true
    for seed in [0:5] do
      let ps := randParams c seed
      let n := 9
      let ids := randTokens seed (2 * n) c.vocab
      let a1 := LMProof.Model.logits c ps 2 n ids
      for C in [9, 10, 64] do
        if !sameArr (LMProof.LastKV.logits c C ps 2 n ids) a1 then same := false
      let lk := LMProof.LastKV.logits c 4 ps 2 n ids
      let first := List.range 4 ++ (List.range 4).map (· + n)
      if !sameArr (rowsOf c.vocab lk first) (rowsOf c.vocab a1 first) then firstSame := false
      if maxDiff (rowsOf c.vocab lk [n - 1]) (rowsOf c.vocab a1 [n - 1]) < 1e-6 then laterDiffer := false
    IO.println s!"one chunk, nKv {nKv}: LastKV = A1 bit for bit: {same}; with chunks of 4, the first chunk's rows equal A1's: {firstSame}, the last row differs: {laterDiffer}"
    if !(same && firstSame && laterDiffer) then failures := failures + 1
  -- 2. Gradients.
  for nKv in [2, 4] do
    let mut worst := 0.0
    for seed in [0:2] do
      worst := max worst (← gradCheck (tiny nKv) 3 seed)
    IO.println s!"gradients, chunks of 3 over 8 tokens, nKv {nKv}: worst error vs finite differences {sci worst} of the largest entry"
    if worst > 1e-7 then IO.println "FAIL: gradients"; failures := failures + 1
  -- 3. Decoding is the chunked forward pass; 4. the cache's size.
  let configs : List (String × Config) := [
    ("GQA 4/2", { vocab := 23, dModel := 16, nLayers := 2, nHeads := 4, nKv := 2, headDim := 4, ffn := 24 }),
    ("MHA 2/2", { vocab := 17, dModel := 12, nLayers := 3, nHeads := 2, nKv := 2, headDim := 6, ffn := 20 }),
    ("MQA 3/1 tied", { vocab := 19, dModel := 12, nLayers := 2, nHeads := 3, nKv := 1, headDim := 4, ffn := 16, tied := true, ropeTheta := 100000 })]
  for (name, c) in configs do
    let mut same := true
    let mut sizes := true
    for seed in [0:4] do
      let ps := (c.init seed).map fun a => ProofFormer.Flat.map (· * 25) a
      let n := 11
      let ids := randTokens seed n c.vocab (salt := 7)
      for C in [1, 2, 3, 4, 5, 11, 16] do
        let full := LMProof.LastKV.logits c C ps 1 n ids
        let (rows, cache) := prefill c C ps ids
        if cache.len != n then same := false
        for r in [0:n] do
          if !sameArr rows[r]! (rowsOf c.vocab full [r]) then same := false
        for T in [0:n + 1] do
          let (_, k) := prefill c C ps (ids.extract 0 T)
          if k.rows c != C * (T / C) + c.nLayers * (T % C) then sizes := false
    IO.println s!"decoding vs the chunked forward pass, {name}: 4 seeds × 11 positions × chunks of 1, 2, 3, 4, 5, 11, 16, bit for bit: {same}; cache rows C·⌊T/C⌋ + L·(T mod C) for every T: {sizes}"
    if !(same && sizes) then failures := failures + 1
  -- 5. Training.
  let (tok, trainIds, valIds) ← corpus "test/corpus/lean-stack-why.md" 64
  let c : Config := { vocab := tok.vocabSize, dModel := 32, nLayers := 2, nHeads := 4, nKv := 2, headDim := 8, ffn := 88 }
  let s : Settings := { batch := 4, n := 16, steps := 40, warmup := 5 }
  let C := 4
  let st0 := State.init c s
  let held (ps : Params) := Id.run do
    let stride := (valIds.size - s.n - 1) / 8
    let mut ids := #[]
    let mut tgt := #[]
    for b in [0:8] do
      for i in [0:s.n] do
        ids := ids.push valIds[b * stride + i]!
        tgt := tgt.push valIds[b * stride + i + 1]!
    return LMProof.LastKV.loss c C ps 8 s.n ids tgt
  let st ← trainWith c s (fun ps ids tgt => LMProof.LastKV.lossAndGrad c C ps s.batch s.n ids tgt) trainIds s.steps st0
    "LastKV" false
  let (before, after) := (held st0.params, held st.params)
  IO.println s!"training LastKV (chunks of {C} over {s.n} tokens): held-out loss {fmt before} → {fmt after} in {s.steps} steps"
  if !(after < before - 0.5) then IO.println "FAIL: loss did not fall"; failures := failures + 1
  if failures == 0 then IO.println "all LastKV checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
