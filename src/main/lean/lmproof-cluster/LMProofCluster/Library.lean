import EleAi.Lookup
import Ele

/-!
# Library: a collection of passages that a program reads as a dataset

Two files. `passages.ele` has a record for each passage, and `words.ele` the index of their words (`Ele.KeywordsOnDisk`).
`find` reads them through `Dataset`, so it can be used in a row that names the collection and no other, and it
reads only the records that the question needs.
-/

namespace LMProofCluster

open Ele EleAi
open Lookup (Passage Found)

def passagesFile : String := "passages.ele"
def wordsFile : String := "words.ele"

/-- A passage as a record: how long its source is, its source, its text. -/
def encode (p : Passage) : ByteArray :=
  let s := p.source.toUTF8
  Ele.le8 s.size ++ s ++ p.text.toUTF8

def decode (b : ByteArray) : Option Passage := do
  let n := 8 + Ele.u64 b 0
  return { source := ← String.fromUTF8? (b.extract 8 n), text := ← String.fromUTF8? (b.extract n b.size) }

#guard decode (encode ⟨"ಎಲೆ.md", "A leaf.\n"⟩) == some ⟨"ಎಲೆ.md", "A leaf.\n"⟩ && decode (encode ⟨"", ""⟩) == some ⟨"", ""⟩

/-- Write a collection into a folder. -/
def make (dir : System.FilePath) (ps : Array Passage) : IO Unit := do
  IO.FS.createDirAll dir
  discard <| (← (← Records.Writer.new (dir / passagesFile)).add (ps.map encode)).finish
  let mut w ← Keywords.OnDisk.Writer.new (dir / wordsFile)
  for p in ps do w ← w.add (Lookup.words p.text)
  discard <| w.finish

section
variable {es a b : List Sig}

/-- Read one file of the collection `d`, with `x`. -/
private def reading {α : Type} (d file : String) [Remove (Dataset d) es b]
    (x : Pending (RandomAccess :: Abort RandomAccess.Error :: es) α) : Pending es (Except RandomAccess.Error α) :=
  Abort.run RandomAccess.Error (Dataset.file d file x)

/-- The `n` passages of `d` that fit a question best, best first. -/
def find (d : String) [Remove Async es a] [Remove (Dataset d) es b] (n : Nat) (question : String) :
    Pending es (Except RandomAccess.Error (List Found)) := do
  let rest := Abort RandomAccess.Error :: es
  let hits ← reading d wordsFile do
    let l ← Records.Layout.read
    let index ← Keywords.Directory.read l
    let q ← index.ask l (Std.HashSet.ofList (Lookup.words question)).toList
    Fetch.run (es := Fetch Nat (List Nearest.Hit) :: RandomAccess :: rest) (index.part l n q) (Nearest.gather n 1 index.parts 0 [])
  match hits with
  | .error e => return .error e
  | .ok hits => reading d passagesFile do
    let l ← Records.Layout.read
    let rec texts : List Nearest.Hit → Pending (RandomAccess :: rest) (List Found)
      | [] => .pure []
      | h :: hs => do
        let some passage := decode (← l.get h.id) | RandomAccess.fail s!"passage {h.id} cannot be read"
        return { passage, score := h.score } :: (← texts hs)
    texts (hits.filter (·.score > 0))

end
end LMProofCluster
