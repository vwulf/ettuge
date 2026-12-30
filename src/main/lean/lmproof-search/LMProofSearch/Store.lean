import Ele.KeywordsOnDisk
import Ele.OnDisk
import LMProof.MiniLM
import LMProofKv.Batch
import LMProofSearch.Pages

/-!
# A store of passages, and four ways to search it

* `byWords`: BM25 (`Ele.Keywords`).
* `byMeaning`: the passages whose vectors are closest to the question's (`Ele.Vectors`).
  Both return the true best of all passages by their own score.
* `joined`: both, joined by rank. They miss different passages.
* `reRead`: the best `pool` of `joined`, put in order by a model that reads the question
  beside each passage.

A store is a directory of four files: `passages.ele`, the texts (`Ele.Records`); `words.ele`,
the keyword index (`Ele.Keywords.OnDisk`); `vectors.ele` (`Ele.Vectors.OnDisk`); and
`store.json`, which names the encoder. All of it stays on the disk. In memory is a rough copy
of the vectors, 198 bytes a passage. Vectors are made once, by `index`: indexing again reads
only passages that are new.
-/

namespace LMProofSearch

open LMProof LMProof.MiniLM
open Ele.Nearest (Hit)
open Pages (Passage)

/-- lmproof's loops, run as lmproof-kv's C. -/
def fast : Bert.Kernels where
  mat n o i x w := LMProofKv.Batch.matPacked n o i x (LMProofKv.Batch.packRows i 0 o .empty w)
  attention batch n H hd q k v := Id.run do
    let w := H * hd
    let mut out := FloatArray.emptyWithCapacity (batch * n * w)
    for b in [0:batch] do
      let cut (x : FloatArray) := if batch == 1 then x else LMProofKv.Batch.cut x (b * n * w) ((b + 1) * n * w)
      let (q, k, v) := (cut q, cut k, cut v)
      for i in [0:n] do
        out := LMProofKv.Fast.appendRow out
          (LMProofKv.Fast.attendRow H H hd n (LMProofKv.Batch.cut q (i * w) ((i + 1) * w)) k v)
    return out

/-- Words as the keyword search counts them: lower case, no accents, no punctuation, and
without *a*, *an* and *the*. -/
def words (text : String) : List String :=
  let plain := (text.toList.flatMap BertText.fold).map fun c =>
    if Unicode.isLetter c || Unicode.isNumber c || c == '_' then c else ' '
  (Pages.split plain).filter fun w => w != "a" && w != "an" && w != "the"

structure Store where
  passages : Ele.Records
  vectors : Ele.Vectors.OnDisk
  keywords : Ele.Keywords.OnDisk

/-- Which encoder made the vectors. Those of another one mean nothing beside them. -/
def encoderName : String := "all-MiniLM-L6-v2 1110a24, 256 tokens"

private structure Info where
  encoder : String
  deriving Lean.ToJson, Lean.FromJson

/-- A passage as a record: how long the page's name is, the name and the text. -/
def record (p : Passage) : ByteArray := Ele.le8 p.page.utf8ByteSize ++ p.page.toUTF8 ++ p.text.toUTF8

def passageOf (b : ByteArray) : Except String Passage := do
  let n := 8 + Ele.u64 b 0
  let some page := String.fromUTF8? (b.extract 8 n) | throw "a page's name is not UTF-8"
  let some text := String.fromUTF8? (b.extract n b.size) | throw "a passage is not UTF-8"
  return { page, text }

namespace Store

def count (s : Store) : Nat := s.vectors.count

def passage (s : Store) (i : Nat) : IO Passage := do IO.ofExcept (passageOf (← s.passages.get i))

/-- Name the encoder of the vectors in `dir`. -/
def sign (dir : System.FilePath) : IO Unit :=
  IO.FS.writeFile (dir / "store.json") (Lean.toJson ({ encoder := encoderName } : Info)).compress

/-- Open a store; `none` if there is none, or one of another encoder. -/
def load (dir : System.FilePath) (uncached := false) : IO (Option Store) := do
  unless (← (dir / "store.json").pathExists) && (← (dir / "vectors.ele").pathExists) do return none
  let info : Info ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile (dir / "store.json")) >>= Lean.fromJson?)
  if info.encoder != encoderName then return none
  let s : Store := {
    passages := ← Ele.Records.open (dir / "passages.ele") uncached
    vectors := ← Ele.Vectors.OnDisk.open (dir / "vectors.ele") uncached
    keywords := ← Ele.Keywords.OnDisk.open (dir / "words.ele") uncached }
  if s.passages.count != s.count || s.keywords.count != s.count then
    throw (.userError s!"{dir}: its files are of different collections")
  return some s

/-! ## Making one -/

/-- A store being made, some passages at a time. Only what `Ele`'s writers keep is in
memory, and 16 bytes or so for each passage, to know those that come again. -/
structure Builder where
  dir : System.FilePath
  encoder : Net
  /-- The store whose vectors are used again. -/
  old : Option Store
  /-- By a text's hash, its number in `old` and here. A text counts as known only after it
  was read back and compared. -/
  known : Std.HashMap UInt64 Nat := {}
  seen : Std.HashMap UInt64 Nat := {}
  passages : Ele.Records.Writer
  words : Ele.Keywords.OnDisk.Writer
  vectors : Ele.Vectors.Writer

namespace Builder

private def textOf (b : ByteArray) : IO String := return (← IO.ofExcept (passageOf b)).text

/-- `old` may be the store that is in `dir` now: its files stay readable until it is closed. -/
def new (dir : System.FilePath) (encoder : Net) (old : Option Store := none) : IO Builder := do
  IO.FS.createDirAll dir
  let mut known := {}
  if let some s := old then
    for i in [0:s.count] do known := known.insert (hash (← s.passage i).text) i
  return { dir, encoder, old, known
           passages := ← Ele.Records.Writer.new (dir / "passages.ele")
           words := ← Ele.Keywords.OnDisk.Writer.new (dir / "words.ele")
           vectors := ← Ele.Vectors.Writer.new (dir / "vectors.ele") 384 }

def count (b : Builder) : Nat := b.passages.count

/-- Add those of `ps` whose text is not there yet. A few hundred at a time are read by the
encoder at once. Use only the `Builder` it returns. -/
def add (b : Builder) (ps : Array Passage) : IO Builder := do
  let mut { dir, encoder, old, known, seen, passages, words, vectors } := b
  let mut fresh : Array (Passage × Option Nat) := #[]
  let lo := passages.count
  for p in ps do
    let h := hash p.text
    if let some i := seen[h]? then
      let there ← if i < lo then textOf (← passages.get i) else pure fresh[i - lo]!.1.text
      if there == p.text then continue
    seen := seen.insert h (lo + fresh.size)
    let mut before := none
    if let (some i, some s) := (known[h]?, old) then
      if (← s.passage i).text == p.text then before := some i
    fresh := fresh.push (p, before)
  let tasks : Array (Passage × Option Nat × Task FloatArray) := fresh.map fun (p, before) =>
    (p, before, if before.isSome then Task.pure .empty else Task.spawn fun _ => embed encoder p.text fast)
  passages ← passages.add (fresh.map fun (p, _) => record p)
  for (p, before, task) in tasks do
    let row : Ele.Vectors ← match before, old with
      | some i, some s => s.vectors.rows i 1
      | _, _ =>
        let some v := (Ele.Vectors.empty 384).push task.get | throw (.userError s!"no vector for a passage of {p.page}")
        pure v
    vectors ← vectors.add row
    words ← words.add (LMProofSearch.words p.text)
  return { dir, encoder, old, known, seen, passages, words, vectors }

/-- Give the files their names, the vectors' last, so a store that was cut short does not load. -/
def finish (b : Builder) : IO Store := do
  if ← (b.dir / "vectors.ele").pathExists then IO.FS.removeFile (b.dir / "vectors.ele")
  let passages ← b.passages.finish
  let keywords ← b.words.finish
  sign b.dir
  return { passages, keywords, vectors := ← b.vectors.finish }

end Builder

/-! ## Searching -/

/-- A question, read once. -/
structure Question where
  text : String
  vector : Ele.Vectors

def ask (encoder : Net) (text : String) : Option Question :=
  (Ele.Vectors.empty 384).push (embed encoder text fast) |>.map ({ text, vector := · })

def byWords (s : Store) (k : Nat) (q : Question) : IO (List Hit) := s.keywords.search k (words q.text)

def byMeaning (s : Store) (k : Nat) (q : Question) : IO (List Hit) := s.vectors.nearest k q.vector

/-- The best `k` by the ranks in the first 100 of each search. -/
def joined (s : Store) (k : Nat) (q : Question) : IO (List Hit) :=
  return Ele.Nearest.fuse k [← s.byWords 100 q, ← s.byMeaning 100 q]

/-- The best `pool` of `joined`, in the order that the re-reader gives them. Scores are
its own, in millionths. -/
def reRead (s : Store) (reader : Net) (k : Nat) (q : Question) (pool : Nat := 20) : IO (List Hit) := do
  let tasks ← (← s.joined pool q).toArray.mapM fun h => do
    let text := (← s.passage h.id).text
    return (h.id, Task.spawn fun _ => (judge reader q.text text fast * 1000000).round.toInt64.toInt)
  let judged := tasks.map fun (id, t) => (id, t.get)
  return (Ele.Nearest.search k judged.size fun i => judged[i]!.2).map fun h => ⟨judged[h.id]!.1, h.score⟩

/-- The two models that read a question and a passage together. -/
structure Readers where
  /-- Gives a pair one score: `judge`. -/
  score : Net
  /-- Looks for the answer's words: `margin`. -/
  span : Net

/-- How many of the re-read passages are read a second time, for the answer's words. -/
def twice : Nat := 5

/-- The best `twice` of `reRead`, read again for the words of an answer and put in order
by both readings: the re-reader's score and a quarter of the reader's margin, in
millionths. A question in other words than its passage gets a low score from the
re-reader, which was trained on what people click, and often a good margin. -/
def readTwice (s : Store) (readers : Readers) (q : Question) (best : List Hit) : IO (List Hit) := do
  let tasks ← (best.take twice).toArray.mapM fun h => do
    let text := (← s.passage h.id).text
    return (h, Task.spawn fun _ => (margin readers.span q.text text fast * 250000).round.toInt64.toInt)
  let read := tasks.map fun (h, t) => (h.id, h.score + t.get)
  return (Ele.Nearest.search twice read.size fun i => read[i]!.2).map fun h => ⟨read[h.id]!.1, h.score⟩

/-- The passages to answer `q` from, best first: `reRead`, then `readTwice`. -/
def read (s : Store) (readers : Readers) (q : Question) : IO (List Hit) := do
  s.readTwice readers q (← s.reRead readers.score twice q)

end Store
end LMProofSearch
