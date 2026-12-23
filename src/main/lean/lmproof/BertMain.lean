import LMProof.Bert
import LMProof.BertLower
import LMProof.Check
import LMProof.Safetensors

/-!
`lmproof-bert`: BERT (A5), checked. Exits non-zero on a failure.

1. **Equivariance, on integers.** `attnLayer_reorder` holds over any
   commutative semiring; both sides evaluated on random `Int` layers and
   random permutations are equal (exact arithmetic).
2. **Equivariance, on `Float`.** BERT-Tiny without position embeddings, on
   random token sequences and their permutations: the permuted outputs agree
   to rounding.
3. **erf and GELU** against PyTorch's on a grid over `[-8, 8]`.
4. **BERT-Tiny**, when `scripts/fetch-berttiny.sh` has fetched it, against
   Hugging Face's `BertForMaskedLM` in float64 as recorded in
   `test/berttiny.safetensors` by `scripts/make-bert-fixtures.py`: WordPiece
   ids of the prompt and four more sentences; the last hidden states; the
   logits at the recorded entries and every log-sum-exp; the top 5 at `[MASK]`.
-/

open LMProof LMProof.Check LMProof.Bert
open LMProof.Model (Rng sci)

def rel (a b : FloatArray) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

def rndNat (g : Rng) (n : Nat) : Nat × Rng :=
  let (u, g') := g.uniform
  (min (n - 1) (u * n.toFloat).floor.toUInt64.toNat, g')

/-- A random permutation of `0 … n-1` (Fisher–Yates). -/
def rndPerm (g : Rng) (n : Nat) : Array Nat × Rng := Id.run do
  let mut a := Array.range n
  let mut g := g
  for i in [0:n] do
    let (j, g') := rndNat g (n - i)
    g := g'
    a := a.swapIfInBounds i (i + j)
  return (a, g)

/-- Indices of the `k` largest, largest first (lower index on a tie). -/
def topIdx (v : Array Float) (k : Nat) : Array Nat := Id.run do
  let mut taken := Array.replicate v.size false
  let mut out := #[]
  for _ in [0:k] do
    let mut best := v.size
    for e in [0:v.size] do
      if !taken[e]! && (best == v.size || v[e]! > v[best]!) then best := e
    if best < v.size then
      taken := taken.set! best true
      out := out.push best
  return out

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: integers.
  let mut g : Rng := ⟨2718⟩
  let mut intOk := true
  for t in [0:100] do
    let n := 1 + t % 6
    let d := 1 + t % 3
    let mut xs : Array (List Int) := #[]
    for _ in [0:n] do
      let mut row := []
      for _ in [0:d] do
        let (k, g') := rndNat g 7; g := g'
        row := (Int.ofNat k - 3) :: row
      xs := xs.push row
    let (π, g') := rndPerm g n
    g := g'
    -- Two heads: query, key and value are fixed maps of the row; the score is a
    -- polynomial (any map works); `post` adds the heads' outputs to the row.
    let qOf := fun (h : Nat) (x : List Int) => x.map (· + (h : Int))
    let kOf := fun (h : Nat) (x : List Int) => x.map (· * ((h : Int) + 2))
    let vOf := fun (_ : Nat) (x : List Int) => x
    let e : List Int → List Int → Int := fun q k => (List.zipWith (· * ·) q k).foldl (· + ·) 0 ^ 2 + 1
    let post := fun (x : List Int) (hs : List (List Int)) =>
      List.zipWith (· + ·) x (hs.foldl (List.zipWith (· + ·)) (List.replicate d 0))
    let f := attnLayer 2 d qOf kOf vOf e (· * 3) post
    if f (reorder π.toList xs.toList) != reorder π.toList (f xs.toList) then intOk := false
  IO.println s!"attnLayer on reordered rows = the output reordered, 100 random integer layers and permutations: {intOk}"
  if !intOk then IO.println "FAIL: equivariance on integers"; failures := failures + 1
  -- 3: erf and GELU (and the fixture for 2 and 4).
  let fx ← Safetensors.load "test/berttiny.safetensors"
  let get := fun nm => ((fx.get? nm).map (·.data)).getD .empty
  let grid := get "grid"
  let mut worstErf := 0.0
  let mut worstGelu := 0.0
  for i in [0:grid.size] do
    let x := grid[i]!
    worstErf := max worstErf (erf x - (get "erf")[i]!).abs
    -- PyTorch's GELU is `x/2 · (1 + erf(x/√2))` as written, which cancels for
    -- large negative `x`; so the GELU is compared relative to `max(1, |x|)`.
    worstGelu := max worstGelu ((gelu x - (get "gelu")[i]!).abs / max 1 x.abs)
  IO.println s!"erf vs PyTorch on 4001 points in [-8, 8]: {sci worstErf} (absolute); GELU {sci worstGelu} (relative to max(1, |x|))"
  if !(worstErf < 1e-15 && worstGelu < 1e-15) then IO.println "FAIL: erf"; failures := failures + 1
  let dir := ".lake/berttiny"
  if ← System.FilePath.pathExists s!"{dir}/model.safetensors" then
    let c ← Bert.loadConfig s!"{dir}/config.json"
    let file ← Safetensors.load s!"{dir}/model.safetensors"
    for (nm, shape) in c.specs do
      match file.get? nm with
      | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
      | none => throw (IO.userError s!"{dir}: missing {nm}")
    let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
    -- 2: Float equivariance, without positions.
    let mut worstPerm := 0.0
    let mut leastWithPos := 1e300
    for seed in [0:8] do
      let n := 3 + seed
      let ids := randTokens seed n c.vocab
      let (π, _) := rndPerm ⟨seed.toUInt64 + 99⟩ n
      let h := encode c w 1 n ids (positions := false)
      let hp := encode c w 1 n (π.map (ids[·]!)) (positions := false)
      let d := c.dModel
      let mut want := FloatArray.emptyWithCapacity (n * d)
      for i in π do
        for j in [0:d] do want := want.push h[i * d + j]!
      worstPerm := max worstPerm (rel hp want)
      -- With positions the order matters, so the same test should fail.
      let hq := encode c w 1 n (π.map (ids[·]!))
      let h1 := encode c w 1 n ids
      let mut want1 := FloatArray.emptyWithCapacity (n * d)
      for i in π do
        for j in [0:d] do want1 := want1.push h1[i * d + j]!
      if π != Array.range n then leastWithPos := min leastWithPos (rel hq want1)
    IO.println s!"BERT-Tiny without position embeddings, 8 random sequences and permutations: permuted outputs {sci worstPerm} (relative); with them, at least {sci leastWithPos} apart"
    if !(worstPerm < 1e-13 && leastWithPos > 1e-3) then IO.println "FAIL: equivariance on Float"; failures := failures + 1
    -- 4: against PyTorch.
    let v ← Vocab.load s!"{dir}/vocab.txt"
    let prompt := "The capital of France is [MASK]."
    let some ids := v.encode prompt | throw (IO.userError "prompt does not encode")
    let want := (get "ids").data.map (·.toUInt64.toNat)
    let sentences := #["The Lean theorem prover is a programming language and a proof assistant.",
      "Hello, world! Isn't tokenization fun? (It's 2026.)",
      "unaffable wordpiece splits: transformers, embeddings & attention-heads",
      "A   lot\tof\nwhitespace...   and #hashtags @mentions $100 50% {braces} [brackets] ~tilde"]
    let flat := (get "sentence_ids").data.map (·.toUInt64.toNat)
    let lens := (get "sentence_lens").data.map (·.toUInt64.toNat)
    let mut off := 0
    let mut tokSame := ids == want
    for (s, len) in sentences.zip lens do
      if v.encode s != some (flat.extract off (off + len)) then tokSame := false
      off := off + len
    IO.println s!"WordPiece ids of the prompt and 4 sentences: same as Hugging Face's BertTokenizer: {tokSame}"
    let n := ids.size
    let t0 ← IO.monoMsNow
    let hid := encode c w 1 n ids
    let l := mlmLogits c w 1 n ids
    let t1 ← IO.monoMsNow
    let wHid := rel hid (get "hidden")
    let cols := (get "cols").data.map (·.toUInt64.toNat)
    let wl := get "logits"
    let lse := get "lse"
    let mut worstL := 0.0
    let mut scale := 1e-300
    let mut worstLse := 0.0
    for r in [0:n] do
      for (col, j) in cols.zipIdx do
        worstL := max worstL (l[r * c.vocab + col]! - wl[r * cols.size + j]!).abs
        scale := max scale wl[r * cols.size + j]!.abs
      let mut mx := -1e300
      for t in [0:c.vocab] do mx := max mx l[r * c.vocab + t]!
      let mut z := 0.0
      for t in [0:c.vocab] do z := z + Float.exp (l[r * c.vocab + t]! - mx)
      worstLse := max worstLse ((mx + Float.log z) - lse[r]!).abs
    let mpos := (ids.findIdx? (· == 103)).getD 0
    let row := (Array.range c.vocab).map fun t => l[mpos * c.vocab + t]!
    let top := topIdx row 5
    let topSame := top == (get "top5").data.map (·.toUInt64.toNat)
    let words := top.map fun t => v.toks.getD t "?"
    IO.println s!"BERT-Tiny ({c.nLayers} layers, {c.dModel} wide, {c.nHeads} heads) vs PyTorch float64, {n} tokens: hidden states {sci wHid}, logits at {cols.size} entries {sci (worstL / scale)} (relative), log-sum-exp {sci worstLse}; {t1 - t0} ms"
    let lLower : FloatArray := Lower.forwardBert (m := Id) c w 1 n ids
    let lowerSame := sameArr lLower l
    IO.println s!"  Lower.forwardBert on the reference instance = mlmLogits, bit for bit: {lowerSame}"
    if !lowerSame then IO.println "FAIL: Lower.forwardBert"; failures := failures + 1
    IO.println s!"  \"{prompt}\": top 5 at [MASK] {words} (same as PyTorch: {topSame})"
    if !(tokSame && wHid < 1e-12 && worstL / scale < 1e-12 && worstLse < 1e-11 && topSame) then
      IO.println "FAIL: BERT-Tiny"; failures := failures + 1
  else
    IO.println "BERT-Tiny: skipped (run scripts/fetch-berttiny.sh to fetch it)"
  if failures == 0 then IO.println "all BERT checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
