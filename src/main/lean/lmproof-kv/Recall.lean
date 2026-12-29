import LMProofKv
import LMProof.Check
import LMProof.Hf
import LMProof.HfTokenizer

/-!
`lake exe lmproof-kv-recall SEED [option=value …]`: which pickers find a fact that is
hidden in a long text.

Eight made-up facts ("Captain Marlow was born in Lima.") go into a text of `tokens`
tokens, one into each eighth of it, in an order and with answers that depend on
`SEED`. The rest is prose from two of this repository's essays. SmolLM2-135M reads the
text once with its full cache. Then, for every picker, it is asked for each fact from
that same cache: once in the fact's own words, and once reworded. An answer counts if
every token of it is the model's most likely next one.

Blocks are kept in arrays here. By `LMProofKv.prefill_same` a file, a pool or reading
ahead would give the same answers.

| Option | Meaning | Default |
|---|---|---|
| `tokens` | length of the text | 4000 |
| `block` | rows per block | 16 |
| `stream` | read the text with this picker too, and ask with it alone | the full cache |
| `pickers` | only these, separated by commas | all of them |
| `text` | write the text, the questions and the answers to this file, as tokens, and stop (for `scripts/recall.py`) | |
| `model` | folder of a Llama-shaped model | `../lmproof/.lake/smollm2` |

`lmproof-kv-recall --sum FILE …` adds up the lines that runs printed.

`row N` and `fact` are not usable pickers. `row N` reads every block and keeps, for each
head, the `N` with the best row: what a perfect index would pick. `fact` is told where
the fact is. They show whether a picker fails for want of a better index or because so
few blocks are not enough. `row N+bits4` is the store's own index
of rounded keys (`Choice.topRow`). `row N+bits1` and `+bits2` pick from coarser keys,
simulated here with rounded floats: with one bit such an index is as large as the boxes.
-/

open LMProof LMProof.Model LMProofKv

abbrev M := StateT (Mem FloatArray) IO
abbrev Pick := Picker FloatArray M

/-- The answers to draw from, the fact, the question in its words, and a reworded one. -/
structure Fact where
  answers : List String
  says : String
  same : String
  other : String
  deriving Inhabited

def animals := ["tiger", "rabbit", "eagle", "dolphin", "horse", "monkey", "camel", "spider", "turtle", "penguin"]
def cities := ["Berlin", "Madrid", "Cairo", "Moscow", "Lima", "Tokyo", "Dublin", "Athens", "Havana", "Paris"]
def foods := ["cheese", "honey", "garlic", "bread", "rice", "chocolate", "pepper", "butter", "lemon", "coffee"]
def colours := ["red", "blue", "green", "yellow", "purple", "orange", "black", "white", "pink", "brown"]
def jobs := ["doctor", "teacher", "lawyer", "farmer", "pilot", "nurse", "baker", "painter", "sailor", "judge"]
def music := ["piano", "guitar", "violin", "flute", "drums", "trumpet", "harp", "cello", "organ", "banjo"]
def people := ["Alice", "Robert", "Maria", "David", "Susan", "Peter", "Laura", "George", "Helen", "Frank"]

/-- The answer follows each of the three texts. -/
def facts : Array Fact := #[
  ⟨animals, "The secret password for the library door is", "The secret password for the library door is",
    "Question: Which word opens the library door?\nAnswer: The word is"⟩,
  ⟨cities, "Captain Marlow was born in", "Captain Marlow was born in",
    "Question: What is Captain Marlow's home town?\nAnswer: Captain Marlow comes from"⟩,
  ⟨foods, "The hidden ingredient in Rosa's famous soup is", "The hidden ingredient in Rosa's famous soup is",
    "Question: What does Rosa secretly put in her soup?\nAnswer: Rosa puts in"⟩,
  ⟨colours, "The front door of the old post office is painted", "The front door of the old post office is painted",
    "Question: What colour is the entrance of the old post office?\nAnswer: The entrance is"⟩,
  ⟨jobs, "Before the war, Uncle Henry worked as a", "Before the war, Uncle Henry worked as a",
    "Question: What was Uncle Henry's job before the war?\nAnswer: Uncle Henry was a"⟩,
  ⟨music, "Every evening, the neighbour upstairs plays the", "Every evening, the neighbour upstairs plays the",
    "Question: Which instrument can be heard from upstairs in the evening?\nAnswer: The instrument is the"⟩,
  ⟨people, "The spare key to the cabin is kept by", "The spare key to the cabin is kept by",
    "Question: Who has the extra key for the cabin?\nAnswer: The extra key is with"⟩,
  ⟨cities, "The winner of the balloon race landed near", "The winner of the balloon race landed near",
    "Question: Where did the winning balloon come down?\nAnswer: The winning balloon came down near"⟩]

/-- Markdown links as their words alone. -/
def unlink (s : String) : String :=
  let parts := s.splitOn "]("
  ("".intercalate ((parts.headD "") :: (parts.drop 1).map fun p => ")".intercalate ((p.splitOn ")").drop 1))).replace "[" ""

/-- The sentences of a Markdown page's plain paragraphs. -/
def sentences (page : String) : List String :=
  let plain := (page.splitOn "\n\n").filter fun p =>
    p.length > 120 && (p.toList.head?.map Char.isAlpha).getD false && (p.splitOn "`").length == 1
  plain.flatMap fun p => ((unlink (p.replace "\n" " ")).splitOn ". ").filterMap fun s =>
    let s := s.trimAscii.toString
    if s == "" then none else if s.endsWith "." then some s else some (s ++ ".")

/-- `n` numbers from `X[i]` on, kept in `bits` bits each and one scale for all of them.
One bit is the sign, scaled so that the row's product with itself comes out right; two
bits are four evenly spaced levels, one mean square apart; more are whole multiples of
the largest entry's share. -/
def coarse (bits : Nat) (X : FloatArray) (i n : Nat) : FloatArray :=
  let at' (l : Nat) := X[i + l]!
  let sum (f : Float → Float) := (List.range n).foldl (fun a l => a + f (at' l)) 0
  let step (d : Float) (top : Float) (x : Float) : Float :=
    let u := (x.abs / d).floor + 0.5
    (if u > top then top else u) * d * (if x < 0 then -1 else 1)
  let round : Float → Float :=
    if bits == 1 then
      let u := sum (fun x => x * x) / sum Float.abs
      fun x => if x < 0 then -u else u
    else if bits == 2 then step (sum (fun x => x * x) / n.toFloat).sqrt 1.5
    else
      let half := (2 ^ (bits - 1)).toFloat
      step ((List.range n).foldl (fun a l => max a (at' l).abs) 0 / half) (half - 0.5)
  ProofFormer.Buffer.ofFn (A := FloatArray) n fun l => round (at' l)

/-- What an index over single rows would keep in memory: for each block, by layer, start
and tag, the keys of each key head, rounded. -/
abbrev Rows := IO.Ref (Std.HashMap (Nat × Nat × UInt64) (Array FloatArray))

/-- A block's keys, one array per key head, rounded to `bits` bits; 0 keeps them exact. -/
def byHead (y : Query FloatArray) (bits : Nat) (b : Block FloatArray) : Array FloatArray :=
  (Array.range y.nkv).map fun h => (List.range b.rows).foldl (init := .empty) fun a r =>
    let i := (r * y.nkv + h) * y.hd
    Fast.appendRow a (if bits == 0 then slice b.keys i (i + y.hd) else coarse bits b.keys i y.hd)

/-- For each head, the `n` blocks with the best row, going by the rounded keys. -/
def topRow (index : Rows) (bits n : Nat) (also : Choice FloatArray) : Pick := fun y ix S => do
  let bs ← (List.range ix.size).mapM S.read
  let seen ← bs.mapM fun b => do
    let k := (y.layer, b.start, b.tag)
    match (← index.get)[k]? with
    | some e => pure e
    | none =>
      let e := byHead y bits b
      index.modify (·.insert k e)
      pure e
  let flags := (List.range y.nh).foldl (init := also y ix) fun flags h =>
    let q := slice y.q (h * y.hd) ((h + 1) * y.hd)
    let order := ((bs.zip seen).zipIdx.map fun ((b, e), i) =>
      (i, (Fast.matNT 1 b.rows y.hd q e[h / (y.nh / y.nkv)]!).data.foldl max (-1.0e300))).mergeSort
        fun a b => decide (b.2 ≤ a.2)
    (order.take n).foldl (fun f p => f.set! p.1 true) flags
  return (bs.zipIdx.filter fun p => flags[p.2]!).map (·.1)

def these (is : List Nat) : Choice FloatArray := fun _ ix => (Array.range ix.size).map is.contains

/-- A picker by its name; `fact` has the blocks of the fact. -/
def picker (index : Nat → Rows) (fact : List Nat) (name : String) : Option Pick := do
  let ends : Choice FloatArray := (Choice.first 1).or (.recent 2)
  let mut c := ends
  let mut row := 0
  let mut bits := 0
  for part in name.splitOn "+" do
    match part with
    | "all" => return Choice.all.picker
    | "open" => return Choice.none.picker
    | "ends" => c := c
    | "recent8" => c := c.or (.recent 8)
    | "box1" => c := c.or (.topBox 1)
    | "mid1" => c := c.or (.topMid 1)
    | "box2" => c := c.or (.topBox 2)
    | "mid2" => c := c.or (.topMid 2)
    | "box4" => c := c.or (.topBox 4)
    | "mid4" => c := c.or (.topMid 4)
    | "mid8" => c := c.or (.topMid 8)
    | "mid16" => c := c.or (.topMid 16)
    | "row1" => row := 1
    | "row2" => row := 2
    | "row4" => row := 4
    | "bits1" => bits := 1
    | "bits2" => bits := 2
    | "bits4" => bits := 4
    | "exact1" => return exactTop 1 ends
    | "fact" => c := c.or (these fact)
    | _ => none
  return if row == 0 then c.picker else if bits == 4 then (c.or (.topRow row)).picker else topRow (index bits) bits row c

def names : List String := ["all", "open", "ends", "ends+recent8", "ends+box1", "ends+mid1", "ends+box1+mid1", "ends+box2+mid2",
  "ends+box4", "ends+mid4", "ends+row1", "ends+row2", "ends+fact",
  "ends+mid8", "ends+mid16", "ends+row1+bits4", "ends+row2+bits4", "ends+row1+bits2", "ends+row2+bits2",
  "ends+row1+bits1", "ends+row2+bits1", "ends+row4+bits1"]

/-- One line of results: `RECALL picker wording right read stored layers depth logprob`. -/
def sum (files : List String) : IO Unit := do
  let mut rows : Array (String × String × Array Float) := #[]
  for f in files do
    for l in (← IO.FS.readFile f).splitOn "\n" do
      if let "RECALL" :: name :: wording :: rest := l.splitOn " " then
        rows := rows.push (name, wording, (rest.filterMap fun s => (Lean.Json.parse s).toOption.bind fun j =>
          (j.getNum?).toOption.map (·.toFloat)).toArray)
  let mut seen : List String := []
  for (n, _, _) in rows do if !seen.contains n then seen := seen ++ [n]
  IO.println "| Picker | Same words | Reworded | Blocks read | Layers that had the fact |"
  IO.println "|---|---|---|---|---|"
  for n in seen do
    let of (w : String) := rows.filter fun r => r.1 == n && (w == "" || r.2.1 == w)
    let total (rs : Array (String × String × Array Float)) (i : Nat) := rs.foldl (fun a r => a + r.2.2[i]!) 0
    let right (w : String) := s!"{(total (of w) 0).toUInt64} of {(of w).size}"
    let pct (x : Float) := s!"{(x * 1000).round / 10}".takeWhile (· != '.') |>.toString
    let all := of ""
    IO.println s!"| {n} | {right "same"} | {right "other"} | {pct (total all 1 / max 1 (total all 2))}% | {pct (total (of "same") 3 / (of "same").size.toFloat)}% |"

def main (args : List String) : IO UInt32 := do
  if let "--sum" :: files := args then sum files; return 0
  let some seed := args.head? >>= String.toNat? | throw (IO.userError "usage: lmproof-kv-recall SEED [option=value …]")
  let opt (k : String) : Option String := args.findSome? fun o => match o.splitOn "=" with
    | [a, v] => if a == k then some v else none
    | _ => none
  let num (k : String) (d : Nat) : Nat := (opt k >>= String.toNat?).getD d
  let root := (opt "model").getD "../lmproof/.lake/smollm2"
  let (length, block) := (num "tokens" 4000, num "block" 16)
  let c ← Hf.loadConfig s!"{root}/config.json"
  let tok ← HfTokenizer.load s!"{root}/tokenizer.json"
  let ps ← Hf.loadWeights c s!"{root}/model.safetensors"
  let enc (s : String) : IO (Array Nat) := match tok.encode s with
    | some ids => pure ids.toArray
    | none => throw (IO.userError s!"does not encode: {s}")
  -- The text, sentence by sentence, from a place that depends on the seed.
  let prose := (sentences (← IO.FS.readFile "../lmproof/test/corpus/madhava-read-the-verse.md") ++
    sentences (← IO.FS.readFile "../lmproof/test/corpus/lean-stack-why.md")).toArray
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 1⟩
  let draw (n : Nat) (g : Rng) : Nat × Rng := let (u, g) := g.uniform; (min (n - 1) (u * n.toFloat).toUInt64.toNat, g)
  let mut answers : Array String := #[]
  for f in facts do
    let mut left := f.answers.filter fun a => !answers.contains a
    let (k, g') := draw left.length g; g := g'
    answers := answers.push left[k]!
  let mut order : Array Nat := #[]
  for _ in facts do
    let left := (List.range facts.size).filter fun i => !order.contains i
    let (k, g') := draw left.length g; g := g'
    order := order.push left[k]!
  let mut at' : Array Nat := #[]
  for i in [0:facts.size] do
    let (k, g') := draw 1000 g; g := g'
    at' := at'.push ((i * 1000 + k) * (length - 40) / (facts.size * 1000))
  let (first, _) := draw prose.size g
  let mut ids : Array Nat := #[]
  -- Where each fact is: its tokens, and the first token of its answer.
  let mut spans : Array (Nat × Nat × Nat) := Array.replicate facts.size (0, 0, 0)
  let mut next := first
  let mut placed := 0
  while ids.size < length || placed < facts.size do
    if h : placed < order.size then
      if at'[placed]! ≤ ids.size then
        let i := order[placed]
        let says ← enc (" " ++ facts[i]!.says)
        let ans ← enc (" " ++ answers[i]! ++ ".")
        spans := spans.set! i (ids.size, ids.size + says.size + ans.size, ids.size + says.size)
        ids := ids ++ says ++ ans
        placed := placed + 1
    let s := prose[next % prose.size]!
    ids := ids ++ (← enc (if ids.isEmpty then s else " " ++ s))
    next := next + 1
  if let some file := opt "text" then
    let mut asks : Array Lean.Json := #[]
    for i in [0:facts.size] do
      for (wording, q) in [("same", facts[i]!.same), ("other", facts[i]!.other)] do
        asks := asks.push (.mkObj [("wording", .str wording), ("question", Lean.toJson (← enc ("\n\n" ++ q))),
          ("answer", Lean.toJson (← enc (" " ++ answers[i]!))), ("at", Lean.toJson spans[i]!.2.2)])
    IO.FS.writeFile file (Lean.Json.mkObj [("text", Lean.toJson ids), ("asks", .arr asks)]).compress
    return 0
  let p := (Policy.perLayer c 32 block).rounded c
  let S := memStore (A := FloatArray) IO
  let stream := opt "stream"
  let exact : Rows ← IO.mkRef ∅
  let refs ← (Array.range 5).mapM fun _ => (IO.mkRef ∅ : IO Rows)
  let index := fun bits => if bits == 0 then exact else refs[bits]?.getD exact
  let some reader := picker index [] (stream.getD "all") | throw (IO.userError "no such picker")
  let t0 ← IO.monoMsNow
  let ((_, st), mem) ← (ids.foldlM (fun (r : Unit × State) t => do
    let (_, st) ← step c p S reader ps r.2 t; return ((), st)) ((), State.empty c p)).run (Mem.empty p.streams)
  IO.println s!"text {seed}: {ids.size} tokens read with {stream.getD "the full cache"}, {((← IO.monoMsNow) - t0) / ids.size} ms per token; facts in order {order}, answers {answers}"
  (← IO.getStdout).flush
  let asked := match stream, opt "pickers" with
    | some s, _ => [s]
    | none, some l => l.splitOn ","
    | none, none => names
  for name in asked do
    let label := if stream.isSome then s!"stream:{name}" else name
    for i in [0:facts.size] do
      let (lo, hi, val) := spans[i]!
      let some pick := picker index ((List.range ((hi - 1) / block + 1)).drop (lo / block)) name
        | throw (IO.userError s!"no picker {name}")
      for (wording, q) in [("same", facts[i]!.same), ("other", facts[i]!.other)] do
        let q ← enc ("\n\n" ++ q)
        let a ← enc (" " ++ answers[i]!)
        let mut st := st
        let mut mem := mem
        let mut right := true
        let mut logp := 0.0
        let mut read := 0
        let mut stored := 0
        let mut had := 0
        for j in [0:q.size + a.size - 1] do
          let ((l, st'), mem') ← (step c p S pick ps st (q ++ a)[j]!).run mem
          stored := stored + c.nLayers * st.index[0]!.size
          st := st'; mem := mem'
          read := read + st.last.foldl (fun n is => n + is.length) 0
          if j + 1 ≥ q.size then
            let want := (q ++ a)[j + 1]!
            if j + 1 == q.size then
              had := (st.last.filter (·.contains (val / block))).size
            right := right && LMProof.Decode.argmax l == want
            logp := logp - (crossEntropyRows 1 c.vocab #[want] l).1
        IO.println s!"RECALL {label} {wording} {if right then 1 else 0} {read} {stored} {had.toFloat / c.nLayers.toFloat} {val.toFloat / ids.size.toFloat} {logp}"
    (← IO.getStdout).flush
  return 0
