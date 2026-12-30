import LMProof.Check
import LMProofSearch

/-!
`lmproof-search`:

    lmproof-search index STORE FILE…           pages (.md), or a JSON array of texts (.json)
    lmproof-search ask STORE QUESTION          the five best passages
    lmproof-search answer STORE IN.json OUT    many questions: IN is [{"id", "question"}, …],
                                               OUT gets a line of JSON for each, with the
                                               passages each search finds, best first: 20
                                               scored by the re-reader (`judged`) and five
                                               of them read twice (`reread`, `scores`)
    lmproof-search find STORE IN.json OUT K    the same without the readers: the numbers of the
                                               best K passages by words, by meaning and joined
    lmproof-search reply STORE QUESTION        an answer and the sentence it is from, or that
                                               nothing fits, by the model that `ele-ai` would
                                               use (`ELE_AI_BASE_URL` for a local one)
    lmproof-search replies [--memory | --least N] IN OUT
                                               the same for many questions already searched:
                                               IN has a line for each, as `answer` writes
                                               them; a passage equal to its `without` is left
                                               out. OUT gets the replies, calls and tokens.
                                               With --memory, what nothing fits is answered
                                               from memory; --least is the score needed
    lmproof-search whole [--pieces N] IN OUT   λ-RLM instead: IN has lines of `id`, `question`
                                               and `document`, all of which is read. With --pieces
                                               its tree with `reply`'s short prompt, over
                                               pieces of at most N tokens
    lmproof-search time                        how long the exact search takes
    lmproof-search time DIR ROWS [cached]      the same on a table of random rows on the disk, made
                                               in DIR if it is not there. Reads go to the drive,
                                               or with `cached` through the system's memory
    lmproof-search table RAW OUT               make a table from a file of rows of 384 numbers of
                                               16 bits, and nothing else
    lmproof-search time-table T Q [cached]     search table T for the rows of table Q, with every
                                               row read and with rows skipped
    lmproof-search import STORE TEXTS RAW      a store from vectors that were made elsewhere: TEXTS
                                               has a line {"page", "text"} for each row of RAW
    lmproof-search time-store STORE Q.json [memory] [drive]
                                               search STORE for the words of a JSON array of
                                               questions, and read the best 20 texts; with `memory`
                                               also with all of it in memory, to compare. With
                                               `drive`, reads go past the system's memory
    lmproof-search                             the checks that need no model
-/

open LMProof LMProof.MiniLM LMProofSearch
open Ele.Nearest (Hit)

def models : System.FilePath := "../lmproof/.lake"

def loadEncoder : IO Net := load (models / "minilm") 256 .vector
def loadReaders : IO Store.Readers :=
  return { score := ← load (models / "minilm-rerank") 512 .score, span := ← load (models / "minilm-squad2") 512 .span }

def read (path : System.FilePath) : IO (List Pages.Passage) := do
  let text ← IO.FS.readFile path
  if path.extension == some "json" then
    let texts : List String ← IO.ofExcept (Lean.Json.parse text >>= Lean.fromJson?)
    return texts.map ({ page := path.toString, text := · })
  return Pages.passages path.toString text

def index (dir : System.FilePath) (files : List String) : IO Unit := do
  let start ← IO.monoMsNow
  let mut b ← Store.Builder.new dir (← loadEncoder) (← Store.load dir)
  let mut told := 0
  for f in files do
    let ps := (← read f).toArray
    for lo in [0:ps.size:256] do
      b ← b.add (ps.extract lo (lo + 256))
      if b.count ≥ told + 100 then
        told := b.count
        IO.println s!"{b.count} passages, {((← IO.monoMsNow) - start) / 1000} s"
        (← IO.getStdout).flush
  let store ← b.finish
  IO.println s!"{store.count} passages from {files.length} files in {((← IO.monoMsNow) - start) / 1000} s"

def open_ (dir : System.FilePath) : IO Store := do
  let some s ← Store.load dir | throw (.userError s!"no store in {dir}: run `lmproof-search index` first")
  return s

def askOne (dir : System.FilePath) (text : String) : IO Unit := do
  let store ← open_ dir
  let some q := Store.ask (← loadEncoder) text | throw (.userError "no vector for the question")
  for h in ← store.read (← loadReaders) q do
    let p ← store.passage h.id
    IO.println s!"{(Float.ofInt h.score / 1000000)}  {p.page}\n{p.text}\n"

structure Item where
  id : String
  question : String
  deriving Lean.FromJson

def answer (dir : System.FilePath) (input output : System.FilePath) : IO Unit := do
  let store ← open_ dir
  let items : Array Item ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile input) >>= Lean.fromJson?)
  let encoder ← loadEncoder
  let readers ← loadReaders
  let out ← IO.FS.Handle.mk output .write
  let start ← IO.monoMsNow
  for i in items do
    let some q := Store.ask encoder i.question | throw (.userError s!"no vector for {i.id}")
    let found (hits : List Hit) : IO Lean.Json := return Lean.toJson (← hits.mapM fun h => return (← store.passage h.id).text)
    let judged ← store.reRead readers.score 20 q
    let read ← store.readTwice readers q judged
    out.putStrLn (Lean.Json.mkObj [("id", i.id), ("question", i.question), ("words", ← found (← store.byWords 20 q)),
      ("meaning", ← found (← store.byMeaning 20 q)), ("joined", ← found (← store.joined 20 q)),
      ("judged", ← found judged), ("judgedScores", Lean.toJson (judged.map (·.score))),
      ("reread", ← found read), ("scores", Lean.toJson (read.map (·.score)))]).compress
    out.flush
  IO.println s!"{items.size} questions in {((← IO.monoMsNow) - start) / 1000} s"

def find (dir input output : System.FilePath) (k : Nat) : IO Unit := do
  let store ← open_ dir
  let items : Array Item ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile input) >>= Lean.fromJson?)
  let encoder ← loadEncoder
  let out ← IO.FS.Handle.mk output .write
  let mut spent := 0
  for i in items do
    let some q := Store.ask encoder i.question | throw (.userError s!"no vector for {i.id}")
    let start ← IO.monoNanosNow
    let (words, meaning) := (← store.byWords k q, ← store.byMeaning k q)
    spent := spent + ((← IO.monoNanosNow) - start)
    let ids (hits : List Hit) := Lean.toJson (hits.map (·.id))
    out.putStrLn (Lean.Json.mkObj [("id", i.id), ("words", ids words), ("meaning", ids meaning),
      ("joined", ids (← store.joined k q))]).compress
  IO.println s!"{items.size} questions among {store.count} passages, both searches {spent / 1000 / max 1 items.size} µs a question"

open EleAi.Lookup (Found Outcome Rule)

def showOutcome {r : Rule} {q : String} (o : Outcome r q) : List (String × Lean.Json) :=
  match o.reply with
  | .cited c => [("kind", "cited"), ("answer", c.answer), ("source", c.hit.passage.source),
      ("passage", c.hit.passage.text), ("quote", c.quote)]
  | .memory a => [("kind", "memory"), ("answer", a)]
  | .nothing => [("kind", "nothing"), ("answer", "")]

def replyOne (dir : System.FilePath) (text : String) : IO Unit := do
  let store ← open_ dir
  let some q := Store.ask (← loadEncoder) text | throw (.userError "no vector for the question")
  let hits ← store.read (← loadReaders) q
  let found ← hits.mapM fun h => do
    let p ← store.passage h.id
    return ({ passage := ⟨p.page, p.text⟩, score := h.score } : Found)
  let (o, spent) ← live (reply rule text found)
  match o.reply with
  | .cited c => IO.println s!"{c.answer}\n\n  “{c.quote}”\n  {c.hit.passage.source}"
  | .memory a => IO.println s!"{a}\n\n  (from memory, no source)"
  | .nothing => IO.println "Nothing in the store answers this."
  IO.println s!"\n{spent.calls} calls, {spent.total} tokens"

structure Searched where
  id : String
  question : String
  reread : List String
  scores : List Int
  without : Option String := none
  deriving Lean.FromJson

structure Whole where
  id : String
  question : String
  document : String
  deriving Lean.FromJson

/-- Do `one` for each line of a file, with the calls, tokens and time that it took. -/
def eachLine {α : Type} [Lean.FromJson α] (input output : System.FilePath)
    (one : α → IO (List (String × Lean.Json) × EleAi.LLM.Spend)) : IO Unit := do
  let out ← IO.FS.Handle.mk output .write
  for line in ← IO.FS.lines input do
    let x : α ← IO.ofExcept (Lean.Json.parse line >>= Lean.fromJson?)
    let start ← IO.monoMsNow
    let (fields, spent) ← one x
    out.putStrLn (Lean.Json.mkObj (fields ++ [("calls", Lean.toJson spent.calls), ("tokensIn", Lean.toJson spent.input),
      ("tokensOut", Lean.toJson spent.output), ("ms", Lean.toJson ((← IO.monoMsNow) - start))])).compress
    out.flush

def replies (r : Rule) (input output : System.FilePath) : IO Unit :=
  eachLine input output fun (s : Searched) => do
    let found := (s.reread.zip s.scores).filterMap fun (text, score) =>
      if s.without == some text then none else some ({ passage := ⟨"", text⟩, score } : Found)
    let (o, spent) ← live (reply r s.question found)
    return ([("id", .str s.id), ("without", Lean.toJson s.without.isSome),
      ("score", Lean.toJson (o.found.head?.map (·.score))),
      ("best", Lean.toJson (o.found.head?.map (·.passage.text))), ("read", Lean.toJson o.read)] ++ showOutcome o, spent)

def wholes (whole : String → String → Ele.Pending Row String) (input output : System.FilePath) : IO Unit :=
  eachLine input output fun (w : Whole) => do
    let (answer, spent) ← live (whole w.question w.document)
    return ([("id", .str w.id), ("answer", .str answer)], spent)

def randFloats (seed n : Nat) : FloatArray := Id.run do
  let mut g : Model.Rng := ⟨seed.toUInt64⟩
  let mut out := FloatArray.emptyWithCapacity n
  for _ in [0:n] do
    let (x, g') := g.next
    out := out.push ((x % 2000001).toFloat / 1000000 - 1)
    g := g'
  return out

/-- `n` random rows. -/
def randVectors (seed n dim : Nat) (h : dim < 2 ^ 32) : Ele.Vectors := Id.run do
  let mut v := Ele.Vectors.empty dim h
  for i in [0:n] do
    -- `v` must not be used after this, or each step would copy the table.
    v := (v.push (randFloats (seed + i) dim)).getD (.empty dim h)
  return v

def timeSearch (n : Nat) : IO Unit := do
  let v := randVectors 1 n 384 (by decide)
  let q := randVectors 1000000 20 384 (by decide)
  let start ← IO.monoNanosNow
  let mut sum := 0
  for i in [0:20] do sum := sum + ((v.nearest 20 q i).map (·.id)).sum
  let stop ← IO.monoNanosNow
  IO.println s!"{n} passages of 384 numbers: {(stop - start) / 20000} µs a question (one core; checksum {sum})"

/-- The process's largest size so far, in MB (Linux). -/
def peak : IO String := do
  let status ← try IO.FS.readFile "/proc/self/status" catch _ => pure ""
  let line := (status.splitOn "\n").find? (·.startsWith "VmHWM:")
  let kB := line.bind fun l => ((l.splitOn " ").filterMap String.toNat?).head?
  return match kB with | some n => s!"{n / 1000} MB" | none => "unknown"

/-- Rows of 384 numbers of 16 bits and nothing else, made into a table with its rough copy. -/
def makeTable (raw path : System.FilePath) : IO Unit := do
  let file ← Ele.RandomAccess.File.open raw .read
  let n := (← file.size) / 768
  let start ← IO.monoMsNow
  let mut w ← Ele.Vectors.Writer.new path 384
  for lo in [0:n:4096] do
    let m := min 4096 (n - lo)
    let bytes ← file.pread (768 * lo) (768 * m)
    if h : bytes.size = 2 * (m * 384) then w ← w.add ⟨384, m, bytes, h, by decide⟩
  let _ ← w.finish
  IO.println s!"{n} rows in {(← IO.monoMsNow) - start} ms"

/-- A store from vectors that were made elsewhere. -/
def importStore (dir texts raw : System.FilePath) : IO Unit := do
  IO.FS.createDirAll dir
  let start ← IO.monoMsNow
  let mut passages ← Ele.Records.Writer.new (dir / "passages.ele")
  let mut words ← Ele.Keywords.OnDisk.Writer.new (dir / "words.ele")
  let lines ← IO.FS.Handle.mk texts .read
  let mut line ← lines.getLine
  while !line.isEmpty do
    let mut ps : Array Pages.Passage := #[]
    while !line.isEmpty && ps.size < 1024 do
      ps := ps.push (← IO.ofExcept (Lean.Json.parse line >>= Lean.fromJson?))
      line ← lines.getLine
    passages ← passages.add (ps.map record)
    let all := (Ele.Vectors.Layout.chunks 64 ps.toList).map fun c => Task.spawn fun _ => c.map (LMProofSearch.words ·.text)
    for t in all do for d in t.get do words ← words.add d
  let _ ← passages.finish
  let _ ← words.finish
  IO.println s!"texts and words in {(← IO.monoMsNow) - start} ms, memory at most {← peak}"
  Store.sign dir
  makeTable raw (dir / "vectors.ele")
  let some s ← Store.load dir | throw (.userError "the store does not open")
  IO.println s!"{s.count} passages"

def timeStore (dir questions : System.FilePath) (memory drive : Bool) : IO Unit := do
  let qs : Array String ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile questions) >>= Lean.fromJson?)
  let asked := qs.map LMProofSearch.words
  let start ← IO.monoMsNow
  let some store ← Store.load dir drive | throw (.userError s!"no store in {dir}")
  IO.println s!"{store.count} passages, opened in {(← IO.monoMsNow) - start} ms, memory {← peak}"
  let mut found := #[]
  for ahead in [0, 3] do
    found := #[]
    let start ← IO.monoNanosNow
    for q in asked do found := found.push (← store.keywords.search 100 q ahead)
    IO.println s!"words on the disk, {ahead} parts ahead: {((← IO.monoNanosNow) - start) / 1000 / qs.size} µs a question, memory at most {← peak}"
  let start ← IO.monoNanosNow
  let mut size := 0
  for hits in found do for h in hits.take 20 do size := size + (← store.passage h.id).text.length
  IO.println s!"20 texts: {((← IO.monoNanosNow) - start) / 1000 / qs.size} µs a question ({size} characters)"
  if memory then
    let mut k : Ele.Keywords := {}
    let mut texts := #[]
    for i in [0:store.count] do
      let p ← store.passage i
      k := k.push (LMProofSearch.words p.text)
      texts := texts.push p
    IO.println s!"{texts.size} texts and their words in memory: {← peak}"
    let few := min 10 asked.size
    let start ← IO.monoNanosNow
    let mut again := #[]
    for q in asked.extract 0 few do again := again.push (k.search 100 q)
    IO.println s!"words in memory, one core: {((← IO.monoNanosNow) - start) / 1000 / few} µs a question"
    if again != found.extract 0 few then throw (.userError "the two keyword searches disagree")
    IO.println "both give the same lists"

/-- The questions `q`, with every row read and with rows skipped. The answers must agree. -/
def timeTable (path : System.FilePath) (q : Ele.Vectors) (uncached : Bool) : IO Unit := do
  let start ← IO.monoMsNow
  let table ← Ele.Vectors.OnDisk.open path uncached
  IO.println s!"{table.count} rows on the disk, opened in {(← IO.monoMsNow) - start} ms, {q.count} questions"
  -- Reading every row is slow, so only some questions are asked that way.
  let few := min 5 q.count
  for ahead in [0, 8] do
    for k in [1, 10, 100] do
      let start ← IO.monoNanosNow
      let all ← (List.range few).mapM (table.nearestOfAll k q · ahead)
      let stop ← IO.monoNanosNow
      IO.println s!"best {k}, {ahead} ahead, every row: {(stop - start) / few / 1000} µs a question"
      let some rough := table.rough | continue
      let read ← IO.mkRef 0
      let start ← IO.monoNanosNow
      let skipped ← (List.range q.count).mapM fun i => do
        let some a := Ele.Vectors.Rough.ask q i | throw (.userError s!"question {i} is too long")
        table.nearestBy rough a k ahead
      let stop ← IO.monoNanosNow
      for i in [0:q.count] do
        let some a := Ele.Vectors.Rough.ask q i | continue
        let pieces ← Ele.Ahead.new 0 fun ids => do
          read.modify (· + ids.length)
          table.file.perform (table.layout.picked k q i ids [])
        let _ ← (Ele.Exec.cons pieces.io .nil).run (Ele.Vectors.Layout.skipping table.count (rough.upper q i a) k (2 * k) 0)
      if skipped.take few != all then throw (.userError "the two searches disagree")
      IO.println s!"best {k}, {ahead} ahead, skipping: {(stop - start) / q.count / 1000} µs a question, {(← read.get) / q.count} rows read"
  IO.println s!"memory at most {← peak}"

def timeDisk (dir : System.FilePath) (n : Nat) (uncached : Bool) : IO Unit := do
  let path := dir / s!"random-{n}.ele"
  unless ← path.pathExists do
    let mut w ← Ele.Vectors.Writer.new path 384
    let blocks := (List.range ((n + 9999) / 10000)).map fun b => (b * 10000, min 10000 (n - b * 10000))
    let make := fun ((lo, m) : Nat × Nat) => Task.spawn fun _ => randVectors (2000000 + lo) m 384 (by decide)
    for i in [0:blocks.length:4] do
      for t in ((blocks.drop i).take 4).map make do w ← w.add t.get
    let _ ← w.finish
  timeTable path (randVectors 1000000 5 384 (by decide)) uncached
  let table ← Ele.Vectors.OnDisk.open path uncached false
  let all ← table.rows 0 n
  let q := randVectors 1000000 5 384 (by decide)
  let start ← IO.monoNanosNow
  let mut sum := 0
  for i in [0:5] do sum := sum + ((all.nearest 10 q i).map (·.id)).sum
  let stop ← IO.monoNanosNow
  IO.println s!"the same rows in memory, on one core: {(stop - start) / 5000000} ms a question, memory at most {← peak} (checksum {sum})"

/-- The checks that need no model. The search is proved right, so what is left is that
compiled code does what its definitions say, and that C gives Lean's bits. -/
def check : IO UInt32 := do
  let mut failures := 0
  -- the search against sorting everything, with many equal scores
  let mut same := true
  for seed in [0:200] do
    let n := seed % 37
    let xs := (Check.randTokens seed n 9).map fun (x : Nat) => (x : Int) - 4
    let all := (xs.toList.zipIdx.map fun (s, i) => (⟨i, s⟩ : Hit)).mergeSort fun a b => decide (a.Before b)
    for k in [0, 1, 5, 40] do
      if Ele.Nearest.search k n (xs[·]!) != all.take k then same := false
  -- dot products against whole numbers, at the largest values too
  for seed in [0:50] do
    let v := randVectors seed 7 13 (by decide)
    for i in [0:7] do
      for j in [0:7] do if v.dot i v j != v.dotSpec i v j then same := false
    if (Ele.Vectors.decode v.encode).map (·.bytes) != some v.bytes then same := false
    if (Ele.Vectors.decode (v.encode.extract 0 (v.encode.size - 1))).isSome then same := false
  let least := (Ele.Vectors.empty 5000).pushRow (List.replicate 5000 (-32768)) |>.getD (.empty 5000)
  if least.dot 0 least 0 != 5000 * 32768 * 32768 then same := false
  IO.println s!"exact search, dot products and the file, compiled, against their definitions: {same}"
  if !same then failures := failures + 1
  -- the C loops
  let mut bits := true
  for seed in [0:20] do
    let (n, H, hd, o) := (1 + seed % 11, 1 + seed % 4, 1 + seed % 7, 1 + seed * 7 % 31)
    let w := H * hd
    let x (s r : Nat) := randFloats (seed * 100 + s) (r * w)
    if !Check.sameArr (fast.mat n o w (x 1 n) (x 2 o)) (Model.matNT n o w (x 1 n) (x 2 o)) then bits := false
    for b in [1, 2] do
      if !Check.sameArr (fast.attention b n H hd (x 3 (b * n)) (x 4 (b * n)) (x 5 (b * n)))
          (Bert.attention b n H hd (x 3 (b * n)) (x 4 (b * n)) (x 5 (b * n))) then bits := false
  IO.println s!"the encoder's loops in C, bit for bit those in Lean: {bits}"
  if !bits then failures := failures + 1
  if failures == 0 then IO.println "all search checks pass" else IO.println "FAIL"
  return if failures == 0 then 0 else 1

def main : List String → IO UInt32
  | "index" :: dir :: files => do index dir files; return 0
  | ["ask", dir, question] => do askOne dir question; return 0
  | ["answer", dir, input, output] => do answer dir input output; return 0
  | ["find", dir, input, output, k] => do
      let some k := k.toNat? | throw (.userError s!"not a number: {k}")
      find dir input output k
      return 0
  | ["reply", dir, question] => do replyOne dir question; return 0
  | ["replies", input, output] => do replies rule input output; return 0
  | ["replies", "--memory", input, output] => do replies (rule true) input output; return 0
  | ["replies", "--least", n, input, output] => do
      let some n := n.toInt? | throw (.userError s!"not a whole number: {n}")
      replies (rule (least := n)) input output
      return 0
  | ["whole", input, output] => do wholes whole input output; return 0
  | ["whole", "--pieces", n, input, output] => do
      let some n := n.toNat? | throw (.userError s!"not a number: {n}")
      wholes (wholePlain n) input output
      return 0
  | ["time"] => do for n in [1000, 10000, 50000] do timeSearch n
                   return 0
  | "time" :: dir :: n :: rest => do
      let some n := n.toNat? | throw (.userError s!"not a number: {n}")
      timeDisk dir n (rest != ["cached"])
      return 0
  | ["import", dir, texts, raw] => do importStore dir texts raw; return 0
  | "time-store" :: dir :: questions :: rest => do timeStore dir questions (rest.contains "memory") (rest.contains "drive"); return 0
  | ["table", raw, out] => do makeTable raw out; return 0
  | "time-table" :: table :: questions :: rest => do
      let q ← Ele.Vectors.OnDisk.open questions
      timeTable table (← q.rows 0 (min 20 q.count)) (rest != ["cached"])
      return 0
  | [] => check
  | _ => do IO.eprintln "see the head of Main.lean for how to use this"; return 2
