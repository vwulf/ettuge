import LMProofKv
import LMProof.Check
import LMProof.Train
import LMProof.Hf
import LMProof.HfTokenizer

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
5. **A trained LastKV model**, with several pickers.

`--smol PICKER [tokens] [block]` runs SmolLM2-135M (`../lmproof/scripts/fetch-smollm2.sh`)
over a page of text with one picker and prints its loss, what it read, and its most
likely next tokens (to compare runs).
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

def smol (name : String) (tokens block : Nat) : IO UInt32 := do
  let root := "../lmproof/.lake/smollm2"
  let c ← Hf.loadConfig s!"{root}/config.json"
  let tok ← HfTokenizer.load s!"{root}/tokenizer.json"
  let ps ← Hf.loadWeights c s!"{root}/model.safetensors"
  let text ← IO.FS.readFile "../lmproof/test/corpus/lean-stack-why.md"
  let some ids := tok.encode text | throw (IO.userError "text does not encode")
  let ids := (ids.toArray).extract 0 (tokens + 1)
  let p := Policy.perLayer c 32 block
  let ends : Choice FloatArray := (Choice.first 1).or (.recent 2)
  let some (pick : Pick Disk.Handle IO) := (match name with
    | "all" => some Choice.all.picker
    | "none" => some Choice.none.picker
    | "ends" => some ends.picker
    | "ends+recent6" => some (ends.or (.recent 8)).picker
    | "ends+box1" => some (ends.or (.topBox 1)).picker
    | "ends+mid1" => some (ends.or (.topMid 1)).picker
    | "ends+box1+mid1" => some ((ends.or (.topBox 1)).or (.topMid 1)).picker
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
  let t0 ← IO.monoMsNow
  for i in [0:ids.size - 1] do
    let was := h.reads
    let stored := st.index.foldl (fun n es => n + es.size) 0
    let ((l, st'), h') ← (step c p Disk.store pick ps st ids[i]!).run h
    st := st'; h := h'
    -- Positions with at least 128 tokens behind them.
    if i ≥ 128 then
      nll := nll + (crossEntropyRows 1 c.vocab #[ids[i + 1]!] l).1
      count := count + 1
      offered := offered + stored
      args := args ++ s!" {LMProof.Decode.argmax l}"
    else h := { h with reads := was }
  let ms := (← IO.monoMsNow) - t0
  let record := h.layout.record
  IO.println s!"RESULT {name}, blocks of {block}: loss {fmt (nll / count.toFloat)} over {count} tokens; read {h.reads} of {offered} blocks ({fmt (100 * h.reads.toFloat / offered.toFloat)}%), {h.reads * record / count / 1000} kB per token; {ms / (ids.size - 1)} ms per token; {st.floats * 8 / 1000} kB in memory, {h.count * record / 1000} kB on disk"
  IO.println s!"TOP {name}{args}"
  return 0

def main (args : List String) : IO UInt32 := do
  if let "--smol" :: name :: rest := args then 
    return ← smol name ((rest[0]? >>= String.toNat?).getD 384) ((rest[1]? >>= String.toNat?).getD 16)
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
        let e := entryOf 32 b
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
      let ix := (bs.map (entryOf 32)).toArray
      let M : Mem FloatArray := #[bs.toArray]
      let out := (Id.run ((exactTop k Choice.none y ix ((memStore Id).read 0)).run M)).1
      let box := (Id.run ((Choice.topBox 2).picker y ix ((memStore Id).read 0) |>.run M)).1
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
  for (pname, p) in [("perLayer", Policy.perLayer c 4 3), ("LastKV", Policy.lastKV c 4 3)] do
    let ps := params c 5
    let ids := randTokens 5 27 c.vocab
    let path := dir / "resume.kv"
    let pick : Pick Disk.Handle IO := exactTop 1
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
  -- 5. A trained LastKV model.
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
    IO.println s!"  {name}: loss {fmt (loss / (ids.size - 1).toFloat)}, {fmt (100 * h.reads.toFloat / offered.toFloat)}% of the blocks read"
    if name == "all" && !(sameRows rows want && h.reads == offered) then
      IO.println "FAIL: loading everything differs from LastKV.prefill"; failures := failures + 1
  if failures == 0 then IO.println "all KV store checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
