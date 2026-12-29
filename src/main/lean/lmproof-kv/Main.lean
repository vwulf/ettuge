import LMProofKv
import LMProof.Check
import LMProof.Train
import LMProof.Hf
import LMProof.HfTokenizer
import LMProof.BackendCheck

/-!
`lake exe lmproof-kv-check`: the SSD-backed cache on small models (no download).

1. **The bound**: over random blocks and queries, no `Float` score is above its
   block's bound. The same bound summed as positive part and negative part apart, as
   HorizonKV's formula reads, is counted next to it.
2. **Loading everything = in memory**, bit for bit, for the ordinary cache and for
   LastKV, over chunk and block sizes, in memory and on disk (proved for a lawful
   store: `prefill_perLayer`, `prefill_lastKV`; here the file is tested as one).
3. **The search**: `exactTop k` against a scan of every row.
4. **Resuming**: a run that stops and resumes gives the uninterrupted run's logits
   bit for bit; also when the file is cut at any point or a byte is changed.
   Reading a damaged block fails. Another prompt keeps the chunks it shares, and
   another model is refused.
5. **C**: the checksum, the conversion of numbers and the decoder's inner loops
   against their Lean definitions.
6. **A pool and reading ahead**, over sizes and rules, give the same logits bit for
   bit, and stay within their bounds. A damaged block that was read ahead fails.
7. **Many tokens at once** (`LMProofKv.Batch`): three texts, cut into pieces at random and
   mixed in the same passes, give the logits of one token at a time bit for bit. So does
   a text whose cache is handed over in pieces, as bytes, and continued from there.
   Speculative decoding (`LMProofKv.Speculative`) on top of it writes the tokens of greedy
   decoding, and leaves both caches as one token at a time does (both proved; this tests
   the C). With sampling (`LMProofKv.SpeculativeSampling`), every output is as likely as
   when the model draws alone: for tiny models by counting out all draws, for others by
   20,000 runs with the generator.
8. **Shared blocks** (`LMProofKv.Paged`): the C against the definitions, and the engine of `Ele.Batching`
   with every lookup rule and order, blocks and memories of several sizes (some too small for
   all requests at once), and requests that arrive meanwhile. Every request gets the tokens
   of greedy decoding (proved: `Paged.engine_exact`; this tests the C). `--paged` runs this alone.
9. **A trained LastKV model**, with several pickers.
10. **Latent attention** (`LMProofKv.Latent`): random DeepSeek-style models, dense and MoE,
   with compressed rows on disk. Every block loaded gives the absorbed forward pass bit for
   bit (proved for a lawful store: `Latent.prefill_all_logits`); so do pickers on disk, with
   a pool and with reading ahead, against arrays; cut and damaged files resume as in 4. Then
   yujiepan/deepseek-v3.1-tiny-random, if `../lmproof/scripts/fetch-tinydeepseek.sh` has
   fetched it.

`--smol PICKER [tokens] [block] [trace]` runs SmolLM2-135M (`../lmproof/scripts/fetch-smollm2.sh`)
over a page of text with one picker and prints its loss, what it read, and its most
likely next tokens (to compare runs). `--pick [blocks]` times choosing alone.
-/

open LMProof LMProof.Model LMProof.Check LMProofKv

abbrev Pick (σ : Type) (m : Type → Type) := Picker FloatArray (StateT σ m)

def configs : List (String × Config) := [
  ("GQA 4/2", { vocab := 23, dModel := 16, nLayers := 2, nHeads := 4, nKv := 2, headDim := 4, ffn := 24 }),
  ("MHA 2/2", { vocab := 17, dModel := 12, nLayers := 3, nHeads := 2, nKv := 2, headDim := 6, ffn := 20 }),
  ("MQA 3/1 tied", { vocab := 19, dModel := 12, nLayers := 2, nHeads := 3, nKv := 1, headDim := 4, ffn := 16, tied := true })]

def params (c : Config) (seed : Nat) : Params := (c.init seed).map fun a => ProofFormer.Flat.map (· * 25) a

def sameRows (a b : Array FloatArray) : Bool := a.size == b.size && (List.range a.size).all fun i => sameArr a[i]! b[i]!

def inMemory (c : Config) (p : Policy) (pick : Pick (Mem FloatArray) Id) (ps : Params) (ids : Array Nat) :
    Array FloatArray := (Id.run ((prefill c p (memStore Id) pick ps ids).run (Mem.empty p.streams))).1.1

/-- The rules for what a pool keeps, by name. -/
inductive Rule | lru | lfu | fifo

def Rule.keep : Rule → Keep
  | .lru => Keep.lru
  | .lfu => Keep.lfu
  | .fifo => Keep.fifo

/-- Pickers for a store in memory and for a pool over the disk. -/
def pooledPicks : List (String × Pick (Mem FloatArray) Id × Pick (Pool FloatArray Disk.Handle) IO) :=
  let some' : Choice FloatArray := (Choice.first 1).or (.topMid 1)
  let rows : Choice FloatArray := (Choice.first 1).or (.topRow 1)
  [("all", Choice.all.picker, Choice.all.picker), ("rows", rows.picker, rows.picker), ("some", some'.picker, some'.picker),
   ("exact", exactTop 1 (.recent 1), exactTop 1 (.recent 1))]

def dir : System.FilePath := ".lake/kv"

/-- A fresh store on disk, fed `ids`: the logits, the state and the handle. -/
def onDisk (path : System.FilePath) (c : Config) (p : Policy) (pick : Pick Disk.Handle IO) (ps : Params) (ids : Array Nat)
    (uncached := false) : IO ((Array FloatArray × State) × Disk.Handle) := do
  (prefill c p Disk.store pick ps ids).run (← Disk.create path (Disk.layoutOf c p ps) uncached)

/-- Random rows that drift, as neighbouring tokens' keys do, so that boxes differ. -/
def drifting (rows w : Nat) (g : Rng) : FloatArray × Rng := Id.run do
  let mut g := g
  let mut at' : FloatArray := .empty
  for _ in [0:w] do let (x, g') := g.normal; g := g'; at' := at'.push x
  let mut out := FloatArray.empty
  for _ in [0:rows] do
    for l in [0:w] do
      let (x, g') := g.normal; g := g'
      at' := at'.set! l (0.9 * at'[l]! + 0.3 * x)
      out := out.push at'[l]!
  return (out, g)

def randomBlocks (n B w : Nat) (g : Rng) : List (Block FloatArray) × Rng :=
  let (X, g) := drifting (n * B) w g
  ((List.range n).map fun i => { start := i * B, rows := B, keys := slice X (i * B * w) ((i + 1) * B * w), values := .empty }, g)

/-- HorizonKV's formula: `max(q, 0)·hi + min(q, 0)·lo`, each sum on its own. -/
def splitBound (y : Query FloatArray) (h : Nat) (e : Entry FloatArray) : Float := Id.run do
  let mut pos := 0.0
  let mut neg := 0.0
  for l in [0:y.hd] do
    let x := y.q[h * y.hd + l]!
    pos := pos + max x 0 * e.hi[y.off h + l]!
    neg := neg + min x 0 * e.lo[y.off h + l]!
  return pos + neg

/-- The blocks that each layer picked for a token: `;` between layers. -/
def traceLine (picks : Array (List Nat)) : String :=
  ";".intercalate (picks.toList.map fun is => " ".intercalate (is.map toString))

def smol (name : String) (tokens block : Nat) (trace : Option System.FilePath) : IO UInt32 := do
  let root := "../lmproof/.lake/smollm2"
  let c ← Hf.loadConfig s!"{root}/config.json"
  let tok ← HfTokenizer.load s!"{root}/tokenizer.json"
  let ps ← Hf.loadWeights c s!"{root}/model.safetensors"
  let text ← IO.FS.readFile "../lmproof/test/corpus/lean-stack-why.md"
  let some ids := tok.encode text | throw (IO.userError "text does not encode")
  let ids := (ids.toArray).extract 0 (tokens + 1)
  let p := Policy.perLayer c 32 block
  let p := if name.startsWith "ends+row" then p.rounded c else p
  let ends : Choice FloatArray := (Choice.first 1).or (.recent 2)
  let some (pick : Pick Disk.Handle IO) := (match name with
    | "all" => some Choice.all.picker
    | "none" => some Choice.none.picker
    | "ends" => some ends.picker
    | "ends+recent6" => some (ends.or (.recent 8)).picker
    | "ends+box1" => some (ends.or (.topBox 1)).picker
    | "ends+mid1" => some (ends.or (.topMid 1)).picker
    | "ends+box1+mid1" => some ((ends.or (.topBox 1)).or (.topMid 1)).picker
    | "ends+row1" => some (ends.or (.topRow 1)).picker
    | "ends+row2" => some (ends.or (.topRow 2)).picker
    | "ends+exact1" => some (exactTop 1 ends)
    | "ends+exact4" => some (exactTop 4 ends)
    | _ => none) | throw (IO.userError s!"no picker {name}")
  IO.FS.createDirAll dir
  let mut h ← Disk.create (dir / s!"smol-{name}-{block}.kv") (Disk.layoutOf c p ps) true
  let mut st := State.empty c p
  let mut nll := 0.0
  let mut count := 0
  let mut offered := 0
  let mut args := ""
  let mut lines := ""
  let t0 ← IO.monoMsNow
  for i in [0:ids.size - 1] do
    let was := h.stats.reads
    let stored := st.index.foldl (fun n es => n + es.size) 0
    let ((l, st'), h') ← (step c p Disk.store pick ps st ids[i]!).run h
    st := st'; h := h'
    -- Positions with at least 128 tokens behind them.
    if i ≥ 128 then
      nll := nll + (crossEntropyRows 1 c.vocab #[ids[i + 1]!] l).1
      count := count + 1
      offered := offered + stored
      args := args ++ s!" {LMProof.Decode.argmax l}"
    else h := { h with stats.reads := was }
    lines := lines ++ traceLine st.last ++ "\n"
  let ms := (← IO.monoMsNow) - t0
  let record := h.layout.record
  IO.println s!"RESULT {name}, blocks of {block}: loss {fmt (nll / count.toFloat)} over {count} tokens; read {h.stats.reads} of {offered} blocks ({fmt (100 * h.stats.reads.toFloat / offered.toFloat)}%), {h.stats.reads * record / count / 1000} kB per token; {ms / (ids.size - 1)} ms per token; {st.bytes / 1000} kB in memory, {h.count * record / 1000} kB on disk"
  IO.println s!"TOP {name}{args}"
  if let some f := trace then
    IO.FS.writeFile f (s!"{c.nLayers} {c.kvDim} 32 {block}\n" ++ lines)
    IO.println s!"the picks are in {f}"
  return 0

/-- How long choosing takes: 30 layers of 9 heads, as in SmolLM2-135M, with `n` blocks in
each layer's index. -/
def pick (n : Nat) : IO Unit := do
  let (nh, nkv, hd, layers) := (9, 3, 64, 30)
  let (bs, r) := randomBlocks n 16 (nkv * hd) ⟨5⟩
  let mut r := r
  let ix := (bs.map (entryOf (fun b => Rounded4.encode nkv hd b.rows b.keys) (nkv * hd))).toArray
  let mut qs : Array FloatArray := #[]
  for _ in [0:layers] do let (q, r') := drifting 1 (nh * hd) r; r := r'; qs := qs.push q
  let time (name : String) (f : FloatArray → Nat) : IO Unit := do
    let mut best := 0
    let mut sum := 0
    for i in [0:20] do
      let t ← IO.monoNanosNow
      for q in qs do sum := sum + f q
      let t := (← IO.monoNanosNow) - t
      if i == 0 || t < best then best := t
    IO.println s!"{name}: {fmt (best.toFloat / 1e6)} ms per token ({sum})"
  IO.println s!"{layers} layers, {n} blocks of 16 rows each, best of 20 runs:"
  time "  rounding the query" fun q => (Rounded4.query nh hd q).size
  time "  and comparing it with every row" fun q =>
    let q := Rounded4.query nh hd q
    ix.foldl (fun a e => a + (Rounded4.best nh nkv hd e.rows q e.extra).size) 0
  for (name, c) in ([("topRow 2", .topRow 2), ("topMid 2", .topMid 2), ("topBox 2", .topBox 2)] :
      List (String × Choice FloatArray)) do
    time name fun q => ((c { nh, nkv, hd, q } ix).filter id).size

/-- Latent attention on the store: the number of failures. -/
def latent : IO Nat := do
  let mut failures := 0
  let path := dir / "latent.kv"
  -- Every block, against the forward pass over the whole text.
  let mut same := true
  let mut sizes := true
  let mut runs := 0
  for seed in [0:12] do
    let c := BackendCheck.tinyMla seed
    let weights := BackendCheck.randMlaWeights c seed
    let w := fun name => weights.getD name .empty
    let N := Latent.net c w
    let ids := randTokens seed 17 c.vocab
    let want := (Mla.logits c w 1 ids.size ids (absorbed := true)).1
    for (C, B) in [(1, 1), (3, 2), (4, 4), (5, 8)] do
      let p := Policy.each c.nLayers C B
      let y := Latent.layoutOf c p w
      let ((rows, st), h) ← (N.prefill p Disk.store Choice.all.picker ids).run (← Disk.create path y)
      if !sameArr (rows.foldl LMProof.Decode.appendRow .empty) want then same := false
      -- Four words and a checksum a block, and the compressed rows: no values.
      if (← h.file.size) != Disk.headerBytes + h.count * 8 * (5 + B * c.cachedPerToken) then sizes := false
      if h.count != c.nLayers * p.cuts * (ids.size / C) || st.values.any (·.size != 0) then sizes := false
      runs := runs + 1
  IO.println s!"latent attention, loading every block: {runs} runs on disk equal the absorbed forward pass bit for bit: {same}; the file has compressed rows only: {sizes}"
  if !(same && sizes) then failures := failures + 1
  -- Pickers, a pool and reading ahead.
  let mut agree := true
  runs := 0
  let mut hits := 0
  let mut ahead := 0
  let mut fewer := false
  for seed in [0:6] do
    let c := BackendCheck.tinyMla seed
    let weights := BackendCheck.randMlaWeights c seed
    let w := fun name => weights.getD name .empty
    let N := Latent.net c w
    let ids := randTokens (seed + 40) 24 c.vocab
    let p := Latent.rounded (.each c.nLayers 4 2) c
    for (name, pick, pickP) in pooledPicks do
      let ((want, _), _) := Id.run ((N.prefill p (memStore Id) pick ids).run (Mem.empty p.streams))
      if name == "rows" && !sameRows want (Mla.prefill c w ids).1 then fewer := true
      for (cap, inflight, d) in [(0, 0, 0), (3, 8, 1), (100, 64, 1)] do
        let h ← Disk.create path (Latent.layoutOf c p w) false inflight
        let ((rows, _), P) ← (N.prefill { p with ahead := d } (pooled cap Keep.lru Disk.store) pickP ids).run { inner := h }
        if !sameRows rows want then agree := false
        runs := runs + 1; hits := hits + P.hits
        let c ← P.inner.counts
        ahead := ahead + c.ready + c.waited + c.taken
  IO.println s!"  4 pickers with a pool and reading ahead: {runs} runs on disk ({hits} reads from the pool, {ahead} read ahead) equal the store in memory bit for bit: {agree}; picking by rounded rows does leave blocks out: {fewer}"
  if !(agree && fewer && hits > 0 && ahead > 0) then failures := failures + 1
  -- Resuming.
  let c := BackendCheck.tinyMla 0
  let weights := BackendCheck.randMlaWeights c 0
  let w := fun name => weights.getD name .empty
  let N := Latent.net c w
  let p := Latent.rounded (.each c.nLayers 4 3) c
  let y := Latent.layoutOf c p w
  let ids := randTokens 5 27 c.vocab
  let pick : Pick Disk.Handle IO := exactTop 1 (.topRow 1)
  let ((full, _), _) ← (N.prefill p Disk.store pick ids).run (← Disk.create path y)
  let whole ← IO.FS.readBinFile path
  let perChunk := p.streams * p.cuts * y.record
  let again : IO (Nat × Bool) := do
    let (h, st) ← Disk.resumeAs path y c.nLayers p ids
    let ((rest, _), _) ← (N.feed p Disk.store pick st (ids.toList.drop st.len)).run h
    return (st.len, sameRows rest (full.extract st.len full.size))
  let (kept, right) ← again
  let mut ok := kept == 24 && right
  for i in [0:30] do
    let len := Disk.headerBytes + i * (whole.size - Disk.headerBytes) / 29
    IO.FS.writeBinFile path (whole.extract 0 len)
    let (kept, right) ← again
    if !(kept == (len - Disk.headerBytes) / perChunk * p.chunk && right) then ok := false
    let at' := min (len + i % 8) (whole.size - 1)
    IO.FS.writeBinFile path (whole.set! at' (whole.get! at' ^^^ 0x10))
    let (kept, right) ← again
    if !(kept == (at' - Disk.headerBytes) / perChunk * p.chunk && right) then ok := false
  IO.FS.writeBinFile path whole
  let refused ← try
    let other := BackendCheck.randMlaWeights c 1
    let _ ← Disk.resumeAs path (Latent.layoutOf c p fun name => other.getD name .empty) c.nLayers p ids
    pure false
  catch _ => pure true
  IO.println s!"  resuming: whole file, 30 cuts and 30 changed bytes: each resumes at the last good chunk and gives the same logits bit for bit: {ok}; another model is refused: {refused}"
  if !(ok && refused) then failures := failures + 1
  -- The checkpoint.
  let root := "../lmproof/.lake/tinydeepseek"
  if ← System.FilePath.pathExists s!"{root}/model.safetensors" then
    let c ← Mla.loadConfig s!"{root}/config.json"
    let w ← Safetensors.loadWeights s!"{root}/model.safetensors" c.specs
    let N := Latent.net c w
    let ids := randTokens 1 40 c.vocab
    let want := (Mla.logits c w 1 ids.size ids (absorbed := true)).1
    let p := Policy.each c.nLayers 8 4
    let ((rows, _), h) ← (N.prefill p Disk.store Choice.all.picker ids).run (← Disk.create path (Latent.layoutOf c p w))
    let equal := sameArr (rows.foldl LMProof.Decode.appendRow .empty) want
    let bytes := (← h.file.size)
    let expanded := Disk.headerBytes + h.count * 8 * (5 + 4 * c.expandedPerToken)
    IO.println s!"  yujiepan/deepseek-v3.1-tiny-random, {ids.size} tokens on disk equal the absorbed forward pass bit for bit: {equal}; {bytes} bytes, where every head's keys and values would take {expanded}"
    if !equal then failures := failures + 1
  else IO.println "  yujiepan/deepseek-v3.1-tiny-random: skipped (run ../lmproof/scripts/fetch-tinydeepseek.sh to fetch it)"
  return failures

/-- Add the probability of every result of `r`, times `p`, to a table. -/
def outcomes {α : Type} (key : α → Array Nat) : Draws.Rand α → Rat → Std.HashMap (Array Nat) Rat → Std.HashMap (Array Nat) Rat
  | .done a, p, t => t.insert (key a) (t.getD (key a) 0 + p)
  | .draw n k, p, t => (List.range n).foldl (fun t i => outcomes key (k i) (p / n) t) t

def sameTable (a b : Std.HashMap (Array Nat) Rat) : Bool :=
  (a.toList ++ b.toList).all fun (ys, _) => a.getD ys 0 == b.getD ys 0

/-- Speculative decoding with sampling: all draws of tiny models counted out, then many runs
with the generator. -/
def sampling : IO Nat := do
  let mut failures := 0
  let c : Config := { vocab := 3, dModel := 4, nLayers := 1, nHeads := 2, nKv := 1, headDim := 2, ffn := 4 }
  -- Weights 0 to 2, so that all draws can be counted.
  let few (l : FloatArray) : Draws.Dist := .of (l.data.map fun x => if x > 0.4 then 2 else if x > -1 then 1 else 0)
  let mut exact := true
  let mut wrongRule := 0
  let mut runs := 0
  let mut outputs := 0
  for seed in [0:6] do
    let small (seed : Nat) := (c.init seed).map fun a => ProofFormer.Flat.map (· * 8) a
    let ps := small seed
    let M := Batch.onePass c (Batch.Weights.of c ps)
    let M' := Batch.onePass c (Batch.Weights.of c (small (seed + 50)))
    let prompt := randTokens seed 4 c.vocab (salt := 8)
    let next (t : List Nat) := few ((LMProof.Decode.prefill c ps t.toArray).1.back?.getD .empty)
    for (n, k, stop) in ([(2, 1, 7), (3, 2, 1)] : List (Nat × Nat × Nat)) do
      let want := outcomes List.toArray (SpeculativeSampling.plain next (· == stop) n prompt.toList) 1 {}
      outputs := outputs + want.size
      let table {δ : Type} (D : SpeculativeSampling.Drafter δ) (d : Array Nat → δ) :=
        outcomes (·.1) (SpeculativeSampling.write M few D (Batch.Cache.empty c) d k prompt n (· == stop)) 1 {}
      let D := SpeculativeSampling.drafted M' few
      let start := M'.add (Batch.Cache.empty c)
      runs := runs + 3
      if !sameTable (table D start) want then exact := false
      if !sameTable (table (SpeculativeSampling.certain k (Speculative.lookup 1)) fun _ => (none, ())) want then exact := false
      -- The same drafter with other weights: whatever it says, the guesses are drawn from that.
      let skewed := { D with next := fun d t => let (v, d) := D.next d t; (v.map fun v => .of (v.w.map (· + 1)), d) }
      if !sameTable (table skewed start) want then exact := false
      -- The mistake of drawing the replacement from all of the model's distribution.
      let wrong : Draws.Rand (Array Nat) :=
        let w := next prompt.toList
        let v := few ((LMProof.Decode.prefill c (small (seed + 50)) prompt).1.back?.getD .empty)
        v.pick.bind fun x => .draw (v.get x * w.total) fun u =>
          if u < w.get x * v.total then .done #[x] else w.pick.bind fun y => .done #[y]
      if n == 2 && !sameTable (outcomes id wrong 1 {}) (outcomes (#[·]) (next prompt.toList).pick 1 {}) then wrongRule := wrongRule + 1
  IO.println s!"speculative sampling, every draw counted: {runs} cases give each of their outputs ({outputs} in all) exactly the probability it has when the model draws alone: {exact}; replacing a refused guess from all of the model's distribution is wrong for {wrongRule} of 6 models"
  if !exact || wrongRule == 0 then failures := failures + 1
  -- The real weights, the generator, and the caches.
  let c : Config := { vocab := 6, dModel := 8, nLayers := 2, nHeads := 4, nKv := 2, headDim := 2, ffn := 12 }
  let mut caches := true
  let mut always := true
  let mut greedy := true
  for (name, s) in ([("temperature 1", { temperature := 1 }), ("temperature 0.7, top-k 4, top-p 0.9", { temperature := 0.7, topK := 4, topP := 0.9 })] :
      List (String × LMProof.Decode.Sampling)) do
    let ps := (c.init 3).map fun a => ProofFormer.Flat.map (· * 5) a
    let ps' := (c.init 1).map fun a => ProofFormer.Flat.map (· * 5) a
    let w := SpeculativeSampling.weights s
    let M := Batch.onePass c (Batch.Weights.of c ps)
    let M' := Batch.onePass c (Batch.Weights.of c ps')
    let prompt := randTokens 5 6 c.vocab (salt := 8)
    let next (t : List Nat) := w ((LMProof.Decode.prefill c ps t.toArray).1.back?.getD .empty)
    let D := SpeculativeSampling.drafted M' w
    let N := 20000
    let mut g : Rng := ⟨12345⟩
    let mut seen : Std.HashMap (Array Nat) Nat := {}
    let mut kept := (0, 0)
    for _ in [0:N] do
      let ((ys, log), g') := (SpeculativeSampling.write M w D (Batch.Cache.empty c) (M'.add (Batch.Cache.empty c)) 2 prompt 2).run g
      g := g'
      seen := seen.insert ys (seen.getD ys 0 + 1)
      kept := log.foldl (fun (a, b) (x, y) => (a + x, b + y)) kept
    -- Chi-square against the exact probabilities.
    let mut chi := 0.0
    let mut kinds := 0
    let mut total := 0.0
    let first := next prompt.toList
    for x in [0:c.vocab] do
      let second := next (prompt.toList ++ [x])
      for y in [0:c.vocab] do
        let p := (first.get x).toFloat / first.total.toFloat * (second.get y).toFloat / second.total.toFloat
        let o := (seen.getD #[x, y] 0).toFloat
        if p == 0 then
          if o != 0 then chi := chi + 1.0e9
        else
          kinds := kinds + 1
          total := total + p
          let e := p * N.toFloat
          chi := chi + (o - e) * (o - e) / e
    -- 5 standard deviations above what chance gives.
    let df := (kinds - 1).toFloat
    let fine : Bool := chi < df + 5 * Float.sqrt (2 * df)
    IO.println s!"  {name}: {N} runs with the generator, {kept.2} of {kept.1} guesses kept: chi-square {chi} for {kinds} outputs, as chance would have it: {fine}"
    if !fine then failures := failures + 1
    for seed in [0:20] do
      for (ps', self) in [(ps', false), (ps, true)] do
        let M' := Batch.onePass c (Batch.Weights.of c ps')
        let D := SpeculativeSampling.drafted M' w
        let mut st := Speculative.start M (Batch.Cache.empty c) (M'.add (Batch.Cache.empty c)) prompt
        g := ⟨seed.toUInt64⟩
        for k in [3, 1, 4] do
          let (((_, tried, good), st'), g') := (SpeculativeSampling.round M w D k st).run g
          st := st'
          g := g'
          if self && (tried != k || good != k) then always := false
          for (ps, kv) in [(ps, st.model), (ps', st.drafter)] do
            let plain := (LMProof.Decode.prefill c ps st.text.pop).2
            if kv.len != plain.len then caches := false
            for i in [0:c.nLayers] do
              if !(sameArr (Batch.unpack c.kvDim kv.len kv.keys[i]!) plain.keys[i]! && sameArr kv.values[i]! plain.values[i]!) then
                caches := false
      let cold := (SpeculativeSampling.write M (SpeculativeSampling.weights {}) (SpeculativeSampling.drafted M' (SpeculativeSampling.weights {}))
        (Batch.Cache.empty c) (M'.add (Batch.Cache.empty c)) 3 prompt 12).run ⟨seed.toUInt64⟩
      if cold.1.1 != LMProof.Decode.generate c ps prompt 12 then greedy := false
  IO.println s!"  both caches are those of one token at a time after every round, bit for bit: {caches}; a model that drafts for itself is never refused: {always}; at temperature 0 the tokens are greedy decoding's: {greedy}"
  if !(caches && always && greedy) then failures := failures + 1
  return failures

/-! ## Blocks that texts share -/

/-- The loops of `LMProofKv.Paged` in C, against what their definitions say. -/
def pagedLoops : IO Bool := do
  let mut r : Rng := ⟨71⟩
  let mut same := true
  for (nh, nkv, hd, B, len, n) in ([(4, 2, 4, 8, 0, 1), (3, 1, 6, 8, 5, 7), (6, 3, 34, 16, 30, 13), (2, 2, 40, 24, 71, 6),
      (9, 3, 8, 16, 0, 40), (2, 1, 3, 8, 8, 8), (4, 2, 4, 8, 2100, 9), (2, 2, 5, 16, 47, 0)] : List (Nat × Nat × Nat × Nat × Nat × Nat)) do
    let w := nkv * hd
    let N := (len + n) / B + 4
    let (big, r') := drifting 40 64 r; r := r'
    let take := fun (salt k : Nat) => ProofFormer.Buffer.ofFn (A := FloatArray) k fun j =>
      big[(j * 7 + salt) % big.size]! * (if j % 5 == 0 then 1e9 else 1) / (1 + (j % 1000).toFloat)
    -- The blocks in an odd order, with some left over.
    let (u, r') := r.next; r := r'
    let step := (List.range N).foldl (fun s _ => if Nat.gcd s N == 1 then s else s + 1) (u % 5 + 1).toNat
    let table := (Array.range (N - 2)).map fun q => (q * step + 1) % N
    let (K, V, x) := (take 1 (Paged.keysSize w B N), take 2 (N * B * w), take 3 ((n + 1) * w))
    -- Writing, with another owner of the array, who must keep it.
    let mut K' := K
    let mut V' := V
    for i in [0:n] do
      for l in [0:w] do
        K' := K'.set! (Batch.slot w (Paged.place B table (len + i)) l) x[i * w + l]!
        V' := V'.set! (Paged.place B table (len + i) * w + l) x[i * w + l]!
    let (oldK, oldV) := (K.data.map (·.toBits), V.data.map (·.toBits))
    if !sameArr (Paged.putKeys w B table len n K x) K' then same := false
    if !sameArr (Paged.putValues w B table len n V x) V' then same := false
    -- Copying.
    let (src, dst, some') := (table[0]!, (List.range N).find? (!table.contains ·) |>.getD 0, B - 3)
    let mut K2 := K
    let mut V2 := V
    for i in [0:some'] do
      for l in [0:w] do
        K2 := K2.set! (Batch.slot w (dst * B + i) l) K[Batch.slot w (src * B + i) l]!
        V2 := V2.set! ((dst * B + i) * w + l) V[(src * B + i) * w + l]!
    if !sameArr (Paged.copyKeys w B src dst some' K) K2 then same := false
    if !sameArr (Paged.copyValues w B src dst some' V) V2 then same := false
    if K.data.map (·.toBits) != oldK || V.data.map (·.toBits) != oldV then same := false
    -- Attention.
    let Q := ProofFormer.Flat.map (· / 1e8) (take 4 ((n + 2) * (nh * hd)))
    let (gk, gv) := (Paged.gatherKeys w B table (len + n) K, Paged.gatherValues w B table (len + n) V)
    let want := (List.range n).foldl (fun out i => LMProof.Decode.appendRow out
      (LMProof.Decode.attendRow nh nkv hd (len + i + 1) (slice Q ((2 + i) * (nh * hd)) ((3 + i) * (nh * hd))) gk gv)) FloatArray.empty
    if !sameArr (Paged.attendPaged nh nkv hd B table len 2 n Q K V) want then same := false
  return same

open Ele.Batching in
/-- The engine on random models: any lookup, any order, any size of memory, requests that come at
any time. Every output against `Decode.generate`. -/
def paged : IO Nat := do
  let mut failures := 0
  let loops ← pagedLoops
  IO.println s!"shared blocks: writing, copying and attention in C equal their definitions bit for bit: {loops}"
  if !loops then failures := failures + 1
  for (name, c) in configs ++ [("GQA 6/3 wide", { vocab := 29, dModel := 20, nLayers := 2, nHeads := 6, nKv := 3, headDim := 34, ffn := 50 })] do
    let mut same := true
    let mut runs := 0
    let mut sum : Stats := {}
    let mut copied := 0
    let mut evicted := 0
    for seed in [0:2] do
      let ps := params c seed
      let m := Batch.Weights.of c ps
      let base := randTokens seed 21 c.vocab (salt := 12)
      let ask := fun (known own limit : Nat) => ({ prompt := base.extract 0 known ++ randTokens (seed + 100 * own + known) own c.vocab (salt := 13), limit } : Paged.Ask)
      -- Beginnings of different lengths that others have too, one text twice, and one that shares nothing.
      let asks := #[ask 21 2 9, ask 21 5 4, ask 16 0 12, ask 16 0 12, ask 9 4 6, ask 0 3 8, ask 21 0 10, ask 21 2 9]
      let first := asks.map fun a => LMProof.Decode.generate c ps a.prompt a.limit
      -- One stops early.
      let asks := asks.modify 6 fun a => { a with stop := [first[6]![4]!] }
      let want := asks.map fun a => LMProof.Decode.generate c ps a.prompt a.limit {} 0 a.stop
      for rule in [Ele.Prefix.Rule.off, .blocks, .tree] do
        for (rows, blocks, chunk) in [(8, 4, 5), (8, 5, 64), (8, 7, 3), (8, 40, 16), (16, 2, 7), (16, 3, 30), (16, 12, 1)] do
          for (order, slots) in [(Order.arrival, 3), (Order.longestKnown, 8)] do
            let cfg : Config Nat FloatArray := { rows, blocks, slots, chunk, rule, order }
            let M := Paged.model c m rows
            let mut st := Paged.start c cfg
            for (a, i) in asks.toList.zipIdx do
              match submit cfg st a.request with
              | .ok st' => st := st'
              | .error e => throw (IO.userError e)
              -- The first come at once, the others one by one.
              if i > 2 then st := step cfg M st
            st := steps cfg M 1000 st
            runs := runs + 1
            if st.done.length != asks.size then same := false
            for j in st.done do
              if j.out != want[j.id]! then same := false
            sum := { sum with paused := sum.paused + st.stats.paused, found := sum.found + st.stats.found, read := sum.read + st.stats.read }
            copied := copied + st.pool.stats.copied
            evicted := evicted + st.pool.stats.dropped
    IO.println s!"paged engine, {name}: {runs} runs of 8 requests write the tokens that each gets alone: {same} ({sum.paused} pauses, {sum.found} tokens found in blocks and {sum.read} read, {copied} blocks copied before writing, {evicted} given up for room)"
    if !(same && sum.paused > 0 && sum.found > 0 && copied > 0) then failures := failures + 1
  return failures

def main (args : List String) : IO UInt32 := do
  if let "--smol" :: name :: rest := args then 
    return ← smol name ((rest[0]? >>= String.toNat?).getD 384) ((rest[1]? >>= String.toNat?).getD 16)
      (rest[2]?.map System.FilePath.mk)
  if let "--pick" :: rest := args then pick ((rest[0]? >>= String.toNat?).getD 250); return 0
  if args == ["--paged"] then return if (← paged) == 0 then 0 else 1
  IO.FS.createDirAll dir
  let mut failures := 0
  -- 1. The bound on Float.
  let mut g : Rng := ⟨11⟩
  let mut pairs := 0
  let mut above := 0
  let mut aboveSplit := 0
  for B in [1, 2, 16] do
    for _ in [0:200] do
      let (bs, g') := randomBlocks 8 B 32 g; g := g'
      let (q, g') := drifting 1 64 g; g := g'
      let y : Query FloatArray := { nh := 4, nkv := 2, hd := 16, q }
      for b in bs do
        let e := entryOf (fun _ => .empty) 32 b
        for h in [0:4] do
          let best := (scoresOf y h b).foldl max (-1e300)
          pairs := pairs + 1
          if !(best ≤ bound y h e) then above := above + 1
          if !(best ≤ splitBound y h e) then aboveSplit := aboveSplit + 1
  IO.println s!"bound on Float: {above} of {pairs} blocks have a score above it; summed in two parts instead, {aboveSplit} do"
  if above != 0 then failures := failures + 1
  -- 2. Loading everything is the decoder in memory.
  for (name, c) in configs do
    let mut same := true
    let mut runs := 0
    for seed in [0:3] do
      let ps := params c seed
      let ids := randTokens seed 13 c.vocab (salt := 7)
      let a1 := (LMProof.Decode.prefill c ps ids).1
      for (C, B) in [(1, 1), (3, 2), (4, 4), (4, 1), (5, 8), (16, 4)] do
        let lk := (LastKV.prefill c C ps ids).1
        for (p, want) in [(Policy.perLayer c C B, a1), (Policy.lastKV c C B, lk), (Policy.shared c 1 C B, a1),
            (Policy.shared c c.nLayers C B, lk)] do
          if !p.ok c then throw (IO.userError "bad policy")
          let ((d, _), _) ← onDisk (dir / "all.kv") c p Choice.all.picker ps ids
          if !(sameRows d want && sameRows (inMemory c p Choice.all.picker ps ids) want) then same := false
          runs := runs + 1
        -- Layers in pairs: no reference in memory, so disk against arrays.
        let p := Policy.shared c 2 C B
        let ((d, _), _) ← onDisk (dir / "all.kv") c p (exactTop 1) ps ids
        if !sameRows d (inMemory c p (exactTop 1) ps ids) then same := false
    IO.println s!"loading every block, {name}: {runs} runs on disk and in arrays equal the decoder in memory bit for bit: {same}"
    if !same then failures := failures + 1
  -- 3. The search against a scan.
  for k in [1, 4] do
    let mut missed := 0
    let mut missedBox := 0
    let mut reads := 0
    let mut heads := 0
    let n := 64
    for _ in [0:40] do
      let (bs, g') := randomBlocks n 8 32 g; g := g'
      let (q, g') := drifting 1 64 g; g := g'
      let y : Query FloatArray := { nh := 4, nkv := 2, hd := 16, q }
      let ix := (bs.map (entryOf (fun _ => .empty) 32)).toArray
      let M : Mem FloatArray := #[bs.toArray]
      let out := (Id.run ((exactTop k Choice.none y ix ((memStore Id).reader 0)).run M)).1
      let box := (Id.run ((Choice.topBox 2).picker y ix ((memStore Id).reader 0) |>.run M)).1
      reads := reads + out.length
      for h in [0:4] do
        heads := heads + 1
        let top (bs : List (Block FloatArray)) :=
          ((bs.flatMap (scoresOf y h)).mergeSort fun a b => decide (b ≤ a)).take k
        if top out != top bs then missed := missed + 1
        if top box != top bs then missedBox := missedBox + 1
    IO.println s!"exactTop {k}: {missed} of {heads} heads miss one of their best {k} rows, reading {fmt (100 * reads.toFloat / (40 * n).toFloat)}% of the blocks; a budget of 2 blocks per head misses in {missedBox}"
    if missed != 0 then failures := failures + 1
  -- 4. Resuming.
  let c := (configs.map (·.2)).headD { vocab := 1, dModel := 1, nLayers := 1, nHeads := 1, nKv := 1, headDim := 2, ffn := 1 }
  for (pname, p) in [("perLayer", (Policy.perLayer c 4 3).rounded c), ("LastKV", (Policy.lastKV c 4 3).rounded c)] do
    let ps := params c 5
    let ids := randTokens 5 27 c.vocab
    let path := dir / "resume.kv"
    -- Its picks depend on the boxes and on the rounded keys, which resuming works out again.
    let pick : Pick Disk.Handle IO := exactTop 1 (.topRow 1)
    let ((full, _), _) ← onDisk path c p pick ps ids
    let whole ← IO.FS.readBinFile path
    let y := Disk.layoutOf c p ps
    let perChunk := p.streams * p.cuts * y.record
    -- Resume from the file as it stands, and check the rest of the run.
    let again (want : Array FloatArray) (ids : Array Nat) : IO (Nat × Bool) := do
      let (h, st) ← Disk.resume path c p ps ids
      let ((rest, _), _) ← (feed c p Disk.store pick ps st (ids.toList.drop st.len)).run h
      return (st.len, sameRows rest (want.extract st.len want.size))
    let mut ok := true
    let (kept, same) ← again full ids
    if !(kept == 24 && same) then ok := false
    if (← IO.FS.readBinFile path).data != whole.data then ok := false
    -- Cut the file: every chunk that is whole is kept, and no other.
    let mut cuts := 0
    for i in [0:60] do
      let len := Disk.headerBytes + i * (whole.size - Disk.headerBytes) / 59
      IO.FS.writeBinFile path (whole.extract 0 len)
      let (kept, same) ← again full ids
      if !(kept == (len - Disk.headerBytes) / perChunk * p.chunk && same) then ok := false
      cuts := cuts + 1
    -- Change one byte: resuming keeps the chunks before it.
    let mut flips := 0
    let mut r : Rng := ⟨3⟩
    for _ in [0:60] do
      let (u, r') := r.uniform; r := r'
      let at' := Disk.headerBytes + (u * (whole.size - Disk.headerBytes).toFloat).toUInt64.toNat
      IO.FS.writeBinFile path (whole.set! at' (whole.get! at' ^^^ 0x10))
      let (kept, same) ← again full ids
      if !(kept == (at' - Disk.headerBytes) / perChunk * p.chunk && same) then ok := false
      flips := flips + 1
    IO.println s!"resuming, {pname}: whole file, {cuts} cuts and {flips} changed bytes: each resumes at the last good chunk and gives the same logits bit for bit: {ok}"
    if !ok then failures := failures + 1
    -- A block damaged while the store is open.
    IO.FS.writeBinFile path whole
    let (h, st) ← Disk.resume path c p ps ids
    h.file.pwrite (y.offset 1 + 40) (.mk #[1, 2, 3, 4, 5, 6, 7, 8])
    let failed ← try
      let _ ← (feed c p Disk.store Choice.all.picker ps st (ids.toList.drop st.len)).run h
      pure false
    catch _ => pure true
    -- Another prompt, equal in its first 10 tokens.
    IO.FS.writeBinFile path whole
    let other := ids.extract 0 10 ++ (ids.extract 10 27).map fun t => (t + 1) % c.vocab
    let ((want, _), _) ← onDisk (dir / "other.kv") c p pick ps other
    let (kept, same) ← again want other
    -- Another model.
    let refused ← try let _ ← Disk.resume path c p (params c 6) other; pure false catch _ => pure true
    IO.println s!"  a damaged block fails the read: {failed}; another prompt keeps the {kept} tokens of shared chunks and is right: {same}; another model is refused: {refused}"
    if !(failed && kept == 8 && same && refused) then failures := failures + 1
  -- 5. The parts of a record that run as C, against their definitions.
  let mut sameC := true
  let mut r : Rng := ⟨17⟩
  for i in [0:200] do
    let mut X : FloatArray := .empty
    for j in [0:i % 37] do
      let (x, r') := r.normal; r := r'
      X := X.push (match j % 9 with
        | 0 => Float.ofBits 0x7ff8000000000001 | 1 => 0.0 / 0.0 | 2 => 1.0 / 0.0 | 3 => -0.0
        | 4 => Float.ofBits 1 | _ => x)
    let n := i % 41
    let pre := ByteArray.mk ((Array.range (i % 11)).map (·.toUInt8))
    let bytes := Disk.pushFloats pre X n
    let kept := pre.size == i % 11 && bytes.size == pre.size + 8 * n
    if !(kept && bytes.data == (Disk.pushFloatsSpec pre X n).data) then sameC := false
    -- Also past the end of the bytes.
    for (off, k) in [(pre.size, n), (0, n + 2), (i, 3)] do
      if !sameArr (Disk.readFloats bytes off k) (Disk.readFloatsSpec bytes off k) then sameC := false
    for (a, b) in [(0, bytes.size), (pre.size, bytes.size), (3, bytes.size + 9), (8, 0)] do
      if Disk.checksum bytes a b != Disk.checksumSpec bytes a b then sameC := false
  IO.println s!"checksum and conversion of numbers in C equal their definitions in Lean: {sameC}"
  if !sameC then failures := failures + 1
  let mut sameMath := true
  for (n, o, i, nh, nkv, hd, len, short) in ([(1, 17, 5, 4, 2, 4, 9, 0), (3, 8, 16, 3, 1, 6, 1, 0), (2, 31, 1, 2, 2, 2, 23, 0),
      (1, 3, 7, 9, 3, 8, 14, 0), (1, 5, 4, 4, 2, 4, 0, 0), (2, 11, 6, 4, 2, 4, 10, 3)] :
      List (Nat × Nat × Nat × Nat × Nat × Nat × Nat × Nat)) do
    -- Numbers of very different sizes, so that the order of a sum shows in its last bits.
    let (big, r') := drifting 40 64 r; r := r'
    let take := fun (k : Nat) => ProofFormer.Buffer.ofFn (A := FloatArray) k fun j => big[j % big.size]! * (if j % 5 == 0 then 1e9 else 1) / (1 + j.toFloat)
    let (x, w) := (take (n * i), take (o * i - short))
    if !sameArr (Fast.matNT n o i x w) (LMProof.Model.matNT n o i x w) then sameMath := false
    let kw := nkv * hd
    let (q, K, V) := (ProofFormer.Flat.map (· / 1e8) (take (nh * hd)), take (len * kw), take (len * kw - short))
    if !sameArr (Fast.attendRow nh nkv hd len q K V) (LMProof.Decode.attendRow nh nkv hd len q K V) then sameMath := false
    if !sameArr (Fast.appendRow x w) (LMProof.Decode.appendRow x w) then sameMath := false
    if !sameArr (Fast.appendRow (Fast.appendRow .empty q) V) (LMProof.Decode.appendRow q V) then sameMath := false
    -- The loops over panels, against the same functions.
    if o * i > 0 && short == 0 then
      let P := Batch.packRows i 0 o .empty w
      if !sameArr (Batch.unpack i o P) w then sameMath := false
      if !sameArr (Batch.matPacked n o i x P) (LMProof.Model.matNT n o i x w) then sameMath := false
      let (some', rest) := (o / 3, o - o / 3)
      let P' := Batch.packRows i some' rest (Batch.packRows i 0 some' .empty w) (Batch.cut w (some' * i) (o * i))
      if !sameArr P' P then sameMath := false
    if !sameArr (Batch.cut w 2 9) (slice w 2 9) then sameMath := false
    -- In place, and with another owner, who must keep all of it.
    if !sameArr (Batch.shrink (Fast.appendRow .empty w) 7) (slice w 0 7) then sameMath := false
    if !(sameArr (Batch.shrink w 7) (slice w 0 7) && w.size == o * i - short) then sameMath := false
  IO.println s!"the decoder's inner loops in C equal lmproof's functions bit for bit: {sameMath}"
  if !sameMath then failures := failures + 1
  -- Many tokens at once: texts cut at random, and mixed in one pass.
  for (name, c) in configs ++ [("GQA 6/3 wide", { vocab := 29, dModel := 20, nLayers := 2, nHeads := 6, nKv := 3, headDim := 34, ffn := 50 })] do
    let mut same := true
    let mut passes := 0
    for seed in [0:6] do
      let ps := params c seed
      let m := Batch.Weights.of c ps
      let texts := #[randTokens seed 40 c.vocab (salt := 3), randTokens seed 23 c.vocab (salt := 4), randTokens seed 9 c.vocab (salt := 5)]
      let want := texts.map fun ids => (LMProof.Decode.prefill c ps ids).1
      let mut caches := texts.map fun _ => Batch.Cache.empty c
      while (caches.zip texts).any fun (s, ids) => s.len < ids.size do
        let mut parts := #[]
        for t in [0:texts.size] do
          let (u, r') := r.next; r := r'
          let (now, left) := (caches[t]!.len, texts[t]!.size - caches[t]!.len)
          let size := min left (u % 14).toNat
          if size > 0 then
            parts := parts.push { text := t, tokens := texts[t]!.extract now (now + size), logits := u / 14 % 4 != 0, every := u / 56 % 2 == 0 }
        if parts.isEmpty then continue
        let (ls, cs) := Batch.forward c m caches parts
        caches := cs; passes := passes + 1
        for (p, l) in parts.zip ls do
          let after := caches[p.text]!.len
          let rows := (Array.range p.wanted).map fun i => want[p.text]![after - p.wanted + i]!
          if !sameArr l (rows.foldl LMProof.Decode.appendRow .empty) then same := false
      -- The first text again, handed over after 11 to 36 tokens.
      let ids := texts[0]!
      let at' := 11 + 5 * seed
      let whole := (Batch.forward c m #[Batch.Cache.empty c] #[{ text := 0, tokens := ids.extract 0 at' }]).2[0]!
      for size in [1, 7, 64] do
        let mut got := Batch.Cache.empty c
        while got.len < at' do
          let rows := min size (at' - got.len)
          got := Handoff.join c got rows (Handoff.encode c whole got.len rows)
        for i in [0:c.nLayers] do
          if !(sameArr got.keys[i]! whole.keys[i]! && sameArr got.values[i]! whole.values[i]!) then same := false
          if !sameArr (Handoff.rowsOf c.kvDim 3 5 whole.keys[i]!)
              (slice (Batch.unpack c.kvDim 8 whole.keys[i]!) (3 * c.kvDim) (8 * c.kvDim)) then same := false
        let (ls, _) := Batch.forward c m #[got] #[{ text := 0, tokens := ids.extract at' ids.size }]
        if !sameArr ls[0]! want[0]!.back! then same := false
    IO.println s!"many tokens at once, {name}: {passes} passes over pieces of three texts equal one token at a time bit for bit: {same}"
    if !same then failures := failures + 1
  -- Speculative decoding: against greedy decoding, with drafters good, bad and absurd.
  for (name, c) in configs ++ [("GQA 6/3 wide", { vocab := 29, dModel := 20, nLayers := 2, nHeads := 6, nKv := 3, headDim := 34, ffn := 50 })] do
    let mut same := true
    let mut caches := true
    let mut always := true
    let mut guessed := 0
    let mut right := 0
    -- The same when the last guess is not read after a round in which all were right.
    let mut short := (0, 0)
    let mut runs := 0
    for seed in [0:4] do
      let ps := params c seed
      let M := Batch.onePass c (Batch.Weights.of c ps)
      -- A smaller model, a model with nearly the same weights, and the model itself.
      let small := { c with nLayers := 1, ffn := 8 }
      let near := ps.mapIdx fun i a => if i % 3 == 0 then ProofFormer.Flat.map (fun x => x * (1 + 0.1 * Float.sin (1000 * x))) a else a
      let drafts := #[(small, params small (seed + 9)), (c, near), (c, ps)]
      let prompt := randTokens seed 11 c.vocab (salt := 6)
      let n := 30
      let want := LMProof.Decode.generate c ps prompt n
      let stop := [want[17]!]
      let wantStop := LMProof.Decode.generate c ps prompt n {} 0 stop
      for k in [0, 1, 4, 9] do
        for ((c', ps'), j) in drafts.zipIdx do
          let M' := Batch.onePass c' (Batch.Weights.of c' ps')
          let D := Speculative.drafted M' Decode.argmax
          let draft := M'.add (Batch.Cache.empty c')
          let (got, log) := Speculative.write M Decode.argmax D (Batch.Cache.empty c) draft k prompt n
          runs := runs + 2
          if got != want then same := false
          if (Speculative.write M Decode.argmax D (Batch.Cache.empty c) draft k prompt n stop.contains).1 != wantStop then same := false
          if j == 1 then
            for (tried, kept) in log do
              guessed := guessed + tried
              right := right + kept
          if j == 2 && log.any fun (tried, kept) => tried != kept then always := false
          if j == 2 then
            let D : Speculative.Drafter Batch.Cache := { D with settle := fun d text _ a => M'.keep d (min d.len (text.size + a)) }
            let (got, log) := Speculative.write M Decode.argmax D (Batch.Cache.empty c) draft k prompt n
            runs := runs + 1
            if got != want then same := false
            short := log.foldl (fun (g, r) (tried, kept) => (g + tried, r + kept)) short
          -- Round by round, both caches against one token at a time.
          let mut s := Speculative.start M (Batch.Cache.empty c) draft prompt
          for _ in [0:4] do
            s := (Speculative.round M Decode.argmax D k s).2
            for (c, ps, kv) in [(c, ps, s.model), (c', ps', s.drafter)] do
              let plain := (LMProof.Decode.prefill c ps s.text.pop).2
              if kv.len != plain.len then caches := false
              for i in [0:c.nLayers] do
                if !(sameArr (Batch.unpack c.kvDim kv.len kv.keys[i]!) plain.keys[i]! && sameArr kv.values[i]! plain.values[i]!) then
                  caches := false
        -- Copying from the text, and nonsense: more guesses than asked for, some not tokens at all.
        let nonsense : Speculative.Drafter Unit := { guess := fun _ text k => ((List.range (k + 3)).map (· * 7 + text.size), ()), settle := fun _ _ _ _ => () }
        for D in [Speculative.lookup 1, Speculative.lookup 2, nonsense] do
          runs := runs + 1
          if (Speculative.write M Decode.argmax D (Batch.Cache.empty c) (fun _ => ()) k prompt n).1 != want then same := false
    IO.println s!"speculative decoding, {name}: {runs} runs write the tokens of greedy decoding: {same}; both caches are those of one token at a time after every round, bit for bit: {caches}; a model that drafts for itself is never refused: {always} (if its cache misses the last guess after a full round, {short.2} of {short.1} guesses are right); one with nearly the same weights is right {right} times of {guessed}"
    if !(same && caches && always) then failures := failures + 1
  failures := failures + (← sampling)
  failures := failures + (← paged)
  -- The index of rounded keys, as C and as it is defined, and how far off it is.
  let mut sameIndex := true
  let mut off := 0.0
  for (nh, nkv, hd, rows, short) in ([(4, 2, 4, 9, 0), (3, 1, 7, 5, 0), (9, 3, 64, 16, 0), (2, 2, 33, 3, 0), (4, 2, 6, 4, 5),
      (3, 2, 4, 2, 0), (2, 1, 4, 0, 0)] : List (Nat × Nat × Nat × Nat × Nat)) do
    for special in [false, true] do
      let (K, r') := drifting rows (nkv * hd) r; r := r'
      let (q, r') := drifting 1 (nh * hd) r; r := r'
      let K := if special then ProofFormer.Buffer.ofFn (A := FloatArray) K.size fun j => match j % 11 with
        | 0 => 0.0 / 0.0 | 1 => 1.0 / 0.0 | 2 => -0.0 | _ => if j < hd then 0 else K[j]! else K
      let K := slice K 0 (K.size - short)
      let e := Rounded4.encode nkv hd rows K
      if e.data != (Rounded4.encodeSpec nkv hd rows K).data then sameIndex := false
      if e.size != rows * nkv * Rounded4.stride hd then sameIndex := false
      let q := Rounded4.query nh hd q
      for (q, e) in [(q, e), (q, e.extract 0 (e.size - 1)), (q.extract 0 (q.size - 1), e)] do
        if !sameArr (Rounded4.best nh nkv hd rows q e) (Rounded4.bestSpec nh nkv hd rows q e) then sameIndex := false
      if !special && short == 0 then
        for i in [0:rows * nkv] do
          let o := i * Rounded4.stride hd
          let d := (Rounded4.stepAt e o).toFloat
          for l in [0:hd] do
            off := max off ((((Rounded4.codeAt hd e o l).toFloat - 7.5) * d - K[i * hd + l]!).abs / d)
  IO.println s!"the index of rounded keys in C equals its definition: {sameIndex}; no entry is off by more than {fmt off} steps"
  if !(sameIndex && off < 0.50001) then failures := failures + 1
  -- Choosing the largest in one pass is sorting and taking the first, also among equals.
  let mut sameTop := true
  for i in [0:60] do
    let (X, r') := drifting 1 (i + 1) r; r := r'
    let X := X.data.map fun x => (x * 3).round
    let sorted := ((List.range X.size).map fun j => (j, X[j]!)).mergeSort fun a b => decide (b.2 ≤ a.2)
    for n in [0, 1, 2, 5, 100] do
      if (largest n X.size fun j _ => X[j]!).map (·.1) != (sorted.take n).map (·.1) then sameTop := false
  IO.println s!"the largest in one pass are those that sorting gives: {sameTop}"
  if !sameTop then failures := failures + 1
  -- 6. A pool and reading ahead change no answer, and the pool keeps its size.
  let mut same := true
  let mut bounded := true
  let mut runs := 0
  let mut hits := 0
  let mut ahead := 0
  for (_, c) in configs do
    let ps := params c 8
    let ids := randTokens 8 24 c.vocab
    for (lname, mk) in [("perLayer", fun c C B => (Policy.perLayer c C B).rounded c), ("lastKV", fun c C B => (Policy.lastKV c C B).rounded c)] do
      let slow := mk c 4 2
      for (pname, pick, pickP) in pooledPicks do
        let want := inMemory c slow pick ps ids
        for (cap, keep) in ([(0, .lru), (1, .lru), (3, .lfu), (5, .fifo), (100, .lru)] : List (Nat × Rule)) do
          for (inflight, d) in [(0, 0), (1, 1), (8, 0), (8, 1), (64, 3)] do
            let p := { mk c 4 2 with ahead := d }
            let h ← Disk.create (dir / s!"pool-{lname}-{pname}.kv") (Disk.layoutOf c p ps) (inflight == 64) inflight
            let ((rows, _), P) ← (prefill c p (pooled cap keep.keep Disk.store) pickP ps ids).run { inner := h }
            if !sameRows rows want then same := false
            if P.size > cap || (← P.inner.blocks.size) > inflight then bounded := false
            if P.misses != P.inner.stats.reads then bounded := false
            runs := runs + 1; hits := hits + P.hits
            let c ← P.inner.counts
            ahead := ahead + c.ready + c.waited + c.taken
  IO.println s!"a pool and reading ahead: {runs} runs on disk ({hits} reads from the pool, {ahead} read ahead) equal the store in memory bit for bit: {same}; the pool and the reads under way stay within their bounds: {bounded}"
  if !(same && bounded && hits > 0 && ahead > 0) then failures := failures + 1
  -- A damaged block fails the read that asks for it, also when it was read ahead.
  let c := (configs.map (·.2)).headD { vocab := 1, dModel := 1, nLayers := 1, nHeads := 1, nKv := 1, headDim := 2, ffn := 1 }
  let p := Policy.perLayer c 4 2 1
  let ps := params c 8
  let ids := randTokens 8 24 c.vocab
  let y := Disk.layoutOf c p ps
  let h ← Disk.create (dir / "damaged.kv") y false 8
  let ((_, st), h) ← (prefill c p Disk.store Choice.all.picker ps ids).run h
  h.file.pwrite (y.offset 1 + 40) (.mk #[1, 2, 3, 4, 5, 6, 7, 8])
  let failed ← try
    let _ ← (feed c p Disk.store Choice.all.picker ps st [1, 2]).run h
    pure false
  catch _ => pure true
  IO.println s!"  a damaged block that was read ahead fails the read: {failed}"
  if !failed then failures := failures + 1
  -- 7. A trained LastKV model.
  let (tok, trainIds, valIds) ← corpus "../lmproof/test/corpus/lean-stack-why.md" 64
  let c : Config := { vocab := tok.vocabSize, dModel := 32, nLayers := 2, nHeads := 4, nKv := 2, headDim := 8, ffn := 88 }
  let s : Train.Settings := { batch := 4, n := 32, steps := 40, warmup := 5 }
  let mut st := Train.State.init c s
  while st.step < s.steps do
    let (ids, tgt) := Train.batchAt s trainIds st.step
    st := Train.adamw c s st (LastKV.lossAndGrad c 8 st.params s.batch s.n ids tgt).2
  let ids := valIds.extract 0 128
  let p := Policy.lastKV c 8 4
  let want := (LastKV.prefill c 8 st.params ids).1
  let pickers : List (String × Pick Disk.Handle IO) := [("all", Choice.all.picker), ("the last 4", (Choice.recent 4).picker),
    ("topBox 1", (Choice.topBox 1).picker), ("topBox 1 or topMid 1", ((Choice.topBox 1).or (.topMid 1)).picker),
    ("exactTop 1", exactTop 1), ("none", Choice.none.picker)]
  IO.println s!"a LastKV model after {s.steps} steps, {ids.size} held-out tokens, chunks of 8 in blocks of 4:"
  for (name, pick) in pickers do
    let ((rows, _), h) ← onDisk (dir / "trained.kv") c p pick st.params ids
    let loss := (List.range (ids.size - 1)).foldl (fun a i => a + (crossEntropyRows 1 c.vocab #[ids[i + 1]!] rows[i]!).1) 0
    let offered := (List.range ids.size).foldl (fun a i => a + c.nLayers * (i / 8 * 2)) 0
    IO.println s!"  {name}: loss {fmt (loss / (ids.size - 1).toFloat)}, {fmt (100 * h.stats.reads.toFloat / offered.toFloat)}% of the blocks read"
    if name == "all" && !(sameRows rows want && h.stats.reads == offered) then
      IO.println "FAIL: loading everything differs from LastKV.prefill"; failures := failures + 1
  failures := failures + (← latent)
  if failures == 0 then IO.println "all KV store checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
