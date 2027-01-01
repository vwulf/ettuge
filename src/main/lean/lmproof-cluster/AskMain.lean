import LMProofCluster.Readers
import RetrievalTest.Questions

/-!
# `lmproof-ask`

    lmproof-ask wiki --deploy NAME [--replicas N] -- QUESTION… stay    answers from Wikipedia's passages, on the cluster
    lmproof-ask site --deploy NAME -- QUESTION… stay                   and this one from this site's pages
    lmproof-ask here DIR ADDRESS:PORT QUESTION…       the same on this machine, without a container
    lmproof-ask make-wiki SQUAD.json DIR              make the one collection, from SQuAD's own file
    lmproof-ask make-site PAGES DIR                   and the other, from `src/main/md`
    lmproof-ask find DIR QUESTION                     the passages that fit best, with their scores
    lmproof-ask scores DIR ITEMS.json SET             the best score for each of a set of questions
    lmproof-ask judge ITEMS.json LOG…                 how many of the answers in the programs' output are right
-/

open LMProofCluster Ele EleAi
open RetrievalTest (Item loadItems)

def makeWiki (squad dir : System.FilePath) : IO Unit := do
  let (articles, passages) ← RetrievalTest.readSquad squad
  let titles : Std.HashMap String String := articles.foldl (fun m (t, rows) => rows.foldl (fun m r => m.insert r.passage t) m) {}
  make dir ((RetrievalTest.sorted passages).map fun p => { source := titles.getD p "Wikipedia", text := p })

def makeSite (pages dir : System.FilePath) : IO Unit := do
  let mut ps : Array Lookup.Passage := #[]
  for d in RetrievalTest.folders do
    for f in ((← (pages / d).readDir).filter (·.path.extension == some "md")).qsort (·.fileName < ·.fileName) do
      for p in LMProofSearch.Pages.passages f.path.toString (← IO.FS.readFile f.path) do
        unless ps.any (·.text == p.text) do ps := ps.push { source := s!"{d}/{f.fileName}", text := p.text }
  make dir ps

def search (dir : System.FilePath) (n : Nat) (q : String) : IO (List Lookup.Found) := do
  let ex : Exec [Dataset "d"] := Exec.cons (Dataset.io dir) Exec.nil
  let some r ← Runtime.run (es := [Async, Dataset "d"]) ex (find "d" n q) | throw <| IO.userError "stopped"
  IO.ofExcept (r.mapError (·.message))

/-- The answers that `line` wrote, among whatever else there is. -/
def judge (items : Array Item) (logs : List System.FilePath) : IO Unit := do
  for log in logs do
    let mut (asked, cited, right, nothing, failed) := (0, 0, 0, 0, 0)
    for l in ← IO.FS.lines log do
      let .ok j := Lean.Json.parse l | continue
      let get k := (j.getObjVal? k).toOption.bind (·.getStr?.toOption)
      let some q := get "question" | continue
      let some i := items.find? (·.question == q) | continue
      asked := asked + 1
      if (get "error").isSome then failed := failed + 1
      match get "answer" with
      | some a => cited := cited + 1; if RetrievalTest.holds a i.answers then right := right + 1
      | none => if (j.getObjVal? "nothing").isOk then nothing := nothing + 1
    IO.println s!"{log}: {asked} asked, {right} right, {cited - right} wrong, {nothing} not answered, {failed} failed"

def main (args : List String) : IO UInt32 := do
  match args with
  | "wiki" :: as => runReader "wiki" as
  | "site" :: as => runReader "site" as
  | "here" :: dir :: there :: qs => readHere "here" dir there qs
  | ["make-wiki", squad, dir] => makeWiki squad dir; return 0
  | ["make-site", pages, dir] => makeSite pages dir; return 0
  | ["find", dir, q] => for f in ← search dir 5 q do IO.println s!"{f.score}  {f.passage.source}\n{f.passage.text}\n"
                        return 0
  | ["scores", dir, items, set] =>
    for i in (← loadItems items).filter (·.set == set) do
      let best := (← search dir 1 i.question).head?
      IO.println s!"{(best.map (·.score)).getD 0} {best.any fun f => f.passage.text == i.right}"
    return 0
  | "judge" :: items :: logs => judge (← loadItems items) (logs.map System.FilePath.mk); return 0
  | _ => IO.eprintln "lmproof-ask wiki|site --deploy NAME … | here DIR ADDRESS:PORT QUESTION… | make-wiki SQUAD.json DIR | make-site PAGES DIR | find DIR QUESTION | scores DIR ITEMS.json SET | judge ITEMS.json LOG…"; return 2
