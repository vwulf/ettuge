import Ele.Keywords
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

Vectors are made once, by `index`, and kept in the store's directory: `passages.json`
and `vectors.ele`. Indexing again reads only passages that are new. The vectors stay on
the disk, and each search reads through them (`Ele.Vectors.OnDisk`). The passages and
the keyword index are in memory.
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
  passages : Array Passage
  vectors : Ele.Vectors.OnDisk
  keywords : Ele.Keywords

/-- Which encoder made the vectors. Those of another one mean nothing beside them. -/
def encoderName : String := "all-MiniLM-L6-v2 1110a24, 256 tokens"

private structure Listing where
  encoder : String
  passages : Array Passage
  deriving Lean.ToJson, Lean.FromJson

def Store.of (passages : Array Passage) (vectors : Ele.Vectors.OnDisk) : Store :=
  { passages, vectors, keywords := passages.foldl (fun k p => k.push (words p.text)) {} }

namespace Store

/-- Read a store; `none` if there is none, or one of another encoder. -/
def load (dir : System.FilePath) : IO (Option Store) := do
  unless (← (dir / "passages.json").pathExists) && (← (dir / "vectors.ele").pathExists) do return none
  let listing : Listing ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile (dir / "passages.json")) >>= Lean.fromJson?)
  if listing.encoder != encoderName then return none
  let vectors ← Ele.Vectors.OnDisk.open (dir / "vectors.ele")
  if vectors.count != listing.passages.size then throw (.userError s!"{dir}: vectors for other passages")
  return some (.of listing.passages vectors)

/-- Make a store of these passages in `dir`. A vector that `old` has for the same text is
used again. `old` may be the store that is in `dir` now: its file stays readable until it
is closed. -/
def build (dir : System.FilePath) (encoder : Net) (passages : Array Passage) (old : Option Store := none)
    (progress : Nat → IO Unit := fun _ => pure ()) : IO Store := do
  IO.FS.createDirAll dir
  let known : Std.HashMap String Nat := match old with
    | some s => s.passages.zipIdx.foldl (fun m (p, i) => m.insert p.text i) {}
    | none => {}
  let mut out ← Ele.Vectors.Writer.new (dir / "vectors.ele") 384
  -- A few hundred at a time, so that only their vectors are in memory.
  for lo in [0:passages.size:256] do
    let tasks := (passages.extract lo (lo + 256)).map fun p => (known[p.text]?, Task.spawn fun _ =>
      if known.contains p.text then .empty else embed encoder p.text fast)
    for ((at?, task), i) in tasks.zipIdx lo do
      let row ← match at?, old with
        | some j, some s => s.vectors.rows j 1
        | _, _ =>
          let some v := (Ele.Vectors.empty 384).push task.get | throw (.userError s!"no vector for passage {i}")
          pure v
      out ← out.add row
      if (i + 1) % 100 == 0 then progress (i + 1)
  -- The vectors get their name last, so a store that was cut short does not load.
  if ← (dir / "vectors.ele").pathExists then IO.FS.removeFile (dir / "vectors.ele")
  IO.FS.writeFile (dir / "passages.json") (Lean.toJson ({ encoder := encoderName, passages } : Listing)).compress
  return .of passages (← out.finish)

/-! ## Searching -/

/-- A question, read once. -/
structure Question where
  text : String
  vector : Ele.Vectors

def ask (encoder : Net) (text : String) : Option Question :=
  (Ele.Vectors.empty 384).push (embed encoder text fast) |>.map ({ text, vector := · })

def count (s : Store) : Nat := s.vectors.count

def byWords (s : Store) (k : Nat) (q : Question) : List Hit := s.keywords.search k (words q.text)

def byMeaning (s : Store) (k : Nat) (q : Question) : IO (List Hit) := s.vectors.nearest k q.vector

/-- The best `k` by the ranks in the first 100 of each search. -/
def joined (s : Store) (k : Nat) (q : Question) : IO (List Hit) :=
  return Ele.Nearest.fuse k s.count [s.byWords 100 q, ← s.byMeaning 100 q]

/-- The best `pool` of `joined`, in the order that the re-reader gives them. Scores are
its own, in millionths. -/
def reRead (s : Store) (reader : Net) (k : Nat) (q : Question) (pool : Nat := 20) : IO (List Hit) := do
  let tasks := (← s.joined pool q).toArray.map fun h =>
    (h.id, Task.spawn fun _ => (judge reader q.text s.passages[h.id]!.text fast * 1000000).round.toInt64.toInt)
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
def readTwice (s : Store) (readers : Readers) (q : Question) (best : List Hit) : List Hit :=
  let tasks := (best.take twice).toArray.map fun h =>
    (h, Task.spawn fun _ => (margin readers.span q.text s.passages[h.id]!.text fast * 250000).round.toInt64.toInt)
  let read := tasks.map fun (h, t) => (h.id, h.score + t.get)
  (Ele.Nearest.search twice read.size fun i => read[i]!.2).map fun h => ⟨read[h.id]!.1, h.score⟩

/-- The passages to answer `q` from, best first: `reRead`, then `readTwice`. -/
def read (s : Store) (readers : Readers) (q : Question) : IO (List Hit) :=
  return s.readTwice readers q (← s.reRead readers.score twice q)

end Store
end LMProofSearch
