import RetrievalTest.Python
import RetrievalTest.Score
import Std.Data.HashSet

/-!
# The questions, and the passages that a model is shown

200 questions of SQuAD spread over its 48 articles, and 60 about this site in two wordings, each with the passages of every
condition:

* `right`: the passage that the question was written from;
* `wrong`: the closest one by keyword that does not hold an answer;
* `five`: the right one and four such wrong ones, in random order;
* `top5`: the first five that keyword search finds.
-/

namespace RetrievalTest

open Lean (Json ToJson FromJson toJson fromJson?)

structure Item where
  id : String
  set : String
  question : String
  answers : List String
  right : String
  wrong : String
  five : List String
  /-- Where the right passage is in `five`. -/
  «where» : Nat
  top5 : List String
  deriving ToJson, FromJson, Repr, BEq, Inhabited

/-- A question before its passages are found. -/
structure Row where
  passage : String
  question : String
  answers : List String
  reworded : Option String := none

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

/-- Without what comes again, in order. -/
def sorted (xs : Array String) : Array String :=
  (Std.HashSet.ofArray xs).toArray.qsort (· < ·)

/-- How far down the list of the search to look for four wrong passages. -/
def depth : Nat := 100

/-- Each question with its passages, among `docs`, and what the search found, in a sentence for each wording. -/
def findPassages (r : Random) (name : String) (rows : Array Row) (docs : Array String) (first : Nat) :
    IO (Array Item × Random) := do
  let index := docs.foldl (fun (k : Ele.Keywords) d => k.push (words d)) {}
  let mut r := r
  let mut items := #[]
  let mut places : Array (Bool × Option Nat) := #[]
  for row in rows do
    let some g := docs.findIdx? (· == row.passage) | bad s!"a passage of {name} is not in its collection"
    for (question, again) in (row.question, false) :: (row.reworded.map (·, true)).toList do
      let found := ((index.search depth (words question)).map (·.id)).toArray
      places := places.push (again, found.findIdx? (· == g))
      let near := (found.filter fun i => i != g && !holds docs[i]! row.answers).extract 0 4
      if near.size < 4 then bad s!"fewer than four wrong passages for: {question}"
      let (order, r') := r.shuffle (near.push g)
      r := r'
      items := items.push {
        id := s!"{name}-{first + items.size}", set := if again then s!"{name}-reworded" else name
        question, answers := row.answers, right := row.passage, wrong := docs[near[0]!]!
        five := (order.map (docs[·]!)).toList, «where» := (order.findIdx? (· == g)).getD 0
        top5 := ((found.extract 0 5).map (docs[·]!)).toList }
  for again in [false, true] do
    let mine := places.filter (·.1 == again)
    let share := fun (k : Nat) => (mine.filter fun p => p.2.any (· < k)).size
    if !mine.isEmpty then
      IO.println s!"{name}{if again then ", reworded" else ""}: keyword search has the right passage first for {share 1} of {mine.size}, in its first five for {share 5}, among {docs.size} passages"
  return (items, r)

/-! ## SQuAD -/

/-- SQuAD's own file (`dev-v1.1.json`): its questions by article, and all its passages. -/
def readSquad (path : System.FilePath) : IO (Array (String × Array Row) × Array String) := do
  let text ← IO.FS.readFile path
  IO.ofExcept do
    let data ← (← (← Json.parse text).getObjVal? "data").getArr?
    let mut articles := #[]
    let mut passages := #[]
    for article in data do
      let mut rows := #[]
      for paragraph in ← (← article.getObjVal? "paragraphs").getArr? do
        let passage ← (← paragraph.getObjVal? "context").getStr?
        passages := passages.push passage
        for q in ← (← paragraph.getObjVal? "qas").getArr? do
          let answers ← (← (← q.getObjVal? "answers").getArr?).mapM fun a => do (← a.getObjVal? "text").getStr?
          rows := rows.push { passage, question := ← (← q.getObjVal? "question").getStr?, answers := (sorted answers).toList }
      articles := articles.push (← (← article.getObjVal? "title").getStr?, rows)
    return (articles, passages)

/-- A passage of 40 to 200 words, and a shortest answer of one to three. -/
def Row.fits (r : Row) : Bool :=
  let n := (LMProofSearch.Pages.split r.passage.toList).length
  let short := (r.answers.map fun a => (words a).length).min?
  40 ≤ n && n ≤ 200 && short.any fun k => 1 ≤ k && k ≤ 3

/-- `count` questions, the same number from each article but for the last round. -/
def pickSquad (r : Random) (articles : Array (String × Array Row)) (count : Nat) : IO (Array Row × Random) := do
  let mut r := r
  let mut by' := #[]
  for (_, rows) in articles.qsort (·.1 < ·.1) do
    let rows := rows.filter Row.fits
    if rows.isEmpty then continue
    let (rows, r') := r.shuffle rows
    r := r'
    by' := by'.push rows
  let mut out := #[]
  for i in [0:count] do
    let some row := by'[i % by'.size]? >>= (·[i / by'.size]?) | bad "an article has too few questions"
    out := out.push row
  return (out, r)

/-! ## This site -/

/-- The passages of the pages in a folder, not in its subfolders. -/
def folder (dir : System.FilePath) : IO (Array String) := do
  let pages := (← dir.readDir).map (·.path) |>.filter (·.extension == some "md")
  let mut out := #[]
  for p in pages do
    out := out ++ ((LMProofSearch.Pages.passages p.toString (← IO.FS.readFile p)).map (·.text)).toArray
  return out

/-- `questions.txt`: under `@ page`, lines of `words of the passage|answers|question|the same in other words`. -/
def readQuestions (path pages : System.FilePath) : IO (Array Row) := do
  let mut here : List String := []
  let mut out := #[]
  for line in ← IO.FS.lines path do
    if line.startsWith "@" then
      let page := pages / (line.drop 2).toString
      here := (LMProofSearch.Pages.passages page.toString (← IO.FS.readFile page)).map (·.text)
    else if !line.isEmpty && !line.startsWith "#" then
      let [snippet, answers, question, reworded] := line.splitOn "|" | bad s!"not four parts: {line}"
      let answers := answers.splitOn ";"
      let [passage] := here.filter fun p => (p.splitOn snippet).length > 1 | bad s!"not in one passage: {line}"
      if !holds passage answers then bad s!"the passage does not hold the answer: {line}"
      out := out.push { passage, answers, question, reworded := some reworded }
  return out

/-- The folders of the site that the questions are about. -/
def folders : List String := ["pl", "kannada/eke", "deep-dives/textbooks"]

/-- All questions. `pages` is `src/main/md`. -/
def makeItems (squad questions pages : System.FilePath) : IO (Array Item) := do
  let (articles, passages) ← readSquad squad
  let (rows, r) ← pickSquad (.new 0) articles 200
  let (items, r) ← findPassages r "squad" rows (sorted passages) 0
  let mut docs := #[]
  for d in folders do docs := docs ++ (← folder (pages / d))
  let (more, _) ← findPassages r "ettuge" (← readQuestions questions pages) (sorted docs) items.size
  -- One of SQuAD's has its answer in the question.
  return (items ++ more).filter fun i => !holds i.question i.answers

def loadItems (path : System.FilePath) : IO (Array Item) := do
  IO.ofExcept (Json.parse (← IO.FS.readFile path) >>= fromJson?)

end RetrievalTest
