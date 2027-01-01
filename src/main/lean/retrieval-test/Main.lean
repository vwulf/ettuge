import RetrievalTest

/-!
`retrieval-test`:

    retrieval-test items SQUAD.json QUESTIONS.txt PAGES ITEMS.json     make the questions; PAGES is the site's src/main/md
    retrieval-test ask MODEL_DIR ITEMS.json OUT.jsonl CONDITIONS [--half] [--bf16 | --f16]
                                               answers, a line of JSON each. CONDITIONS: a comma-separated list of none,
                                               right, wrong, top1, top5, rev5, five. In 32-bit floats unless told otherwise,
                                               on the GPU if there is one. --half takes every other SQuAD question. Answers
                                               that OUT has are kept
    retrieval-test table ITEMS.json NAME=A.jsonl[,B.jsonl] …           the shares of right answers
    retrieval-test compare ITEMS.json A.jsonl[,B.jsonl] C.jsonl[,D.jsonl]      two runs of the same questions
    retrieval-test no-model MODEL_DIR ITEMS.json                       what needs no model, only its tokenizer
    retrieval-test                                                     the checks that need no model

Answers and items are in the format of `src/main/python/retrieval-test`.
-/

open RetrievalTest MlxProof

def files (arg : String) : IO (Array Answer) :=
  (arg.splitOn ",").foldlM (fun all f => return all ++ (← readAnswers (System.FilePath.mk f))) #[]

/-- Of SQuAD's questions, those with an even number. -/
def half (items : Array Item) : Array Item :=
  items.filter fun i => i.set != "squad" || ((i.id.drop 6).toString.toNat?.any (· % 2 == 0))

def ask (model items out conds : String) (rest : List String) : IO UInt32 := do
  let mut cs := []
  for name in conds.splitOn "," do
    let some c := Cond.of? name | IO.eprintln s!"no condition {name}"; return 2
    cs := cs ++ [c]
  if let some other := rest.find? (!["--half", "--bf16", "--f16"].contains ·) then IO.eprintln s!"what is {other}?"; return 2
  let t := if rest.contains "--bf16" then DType.bf16 else if rest.contains "--f16" then .f16 else .f32
  let all ← loadItems items
  let R ← Reader.open t model
  askAll R (if rest.contains "--half" then half all else all) cs out
  return 0

/-! ## Without a model -/

def common : List String :=
  "what which who whom whose when where how many much on is are was were do does did of in to for from by with and or that this it its as at be have has had".splitOn " "

/-- Cut after one of `.!?;:` where spaces follow. -/
def sentences (text : String) : List String := Id.run do
  let mut out := #[]
  let mut now := ""
  let mut gap := false
  for c in text.toList do
    if c == ' ' && (gap || now.toList.getLast?.any (".!?;:".toList.contains ·)) then gap := true
    else
      if gap then out := out.push now; now := ""; gap := false
      now := now.push c
  return (if gap then (out.push now).push "" else out.push now).toList

#guard sentences "One. Two;  three.four? " == ["One.", "Two;", "three.four?", ""]

/-- The sentence that shares the most words with the question, the first of them. -/
def bestSentence (question passage : String) : String :=
  let asks := Std.HashSet.ofList ((words question).filter (!common.contains ·))
  let share := fun s => ((Std.HashSet.ofList (words s)).filter asks.contains).size
  let best := (sentences passage).foldl (fun (b : Option (String × Nat)) s =>
    let n := share s
    if b.all (·.2 < n) then some (s, n) else b) none
  (best.map (·.1)).getD ""

def noModel (dir items : String) : IO Unit := do
  let tok ← LMProof.HfTokenizer.load (System.FilePath.mk dir / "tokenizer.json")
  let all ← loadItems items
  let text := fun (ids : List Nat) => lossy ⟨(tok.decode ids).toArray⟩
  for set in sets do
    let mine := all.filter (·.set == set)
    let mut stretch := 0.0
    let mut sentence := 0
    let mut short := 0
    for i in mine do
      let some ids := tok.encode i.right | throw (.userError s!"{i.id} does not encode")
      let starts := max 1 (ids.length - 31)
      let hits := (List.range starts).filter fun k => holds (text ((ids.drop k).take 32)) i.answers
      stretch := stretch + hits.length.toFloat / starts.toFloat
      let best := bestSentence i.question i.right
      if holds best i.answers then sentence := sentence + 1
      let some ids := tok.encode best | throw (.userError s!"{i.id} does not encode")
      if holds (text (ids.take 32)) i.answers then short := short + 1
    let n := mine.size.toFloat
    IO.println s!"{set}: a random stretch of 32 tokens {percent (stretch / n)}, the best sentence {percent (Float.ofNat sentence / n)}, its first 32 tokens {percent (Float.ofNat short / n)}"

/-! ## Checks -/

/-- A made-up collection, through all steps but the model. -/
def check : IO UInt32 := do
  let docs := (Array.range 30).map fun k => s!"Town {k} lies by river {k % 7} and was founded in {1500 + k} by its {k}th mayor"
  let rows : Array Row := (Array.range 10).map fun k =>
    { passage := docs[3 * k]!, question := s!"When was town {3 * k} founded?", answers := [s!"{1500 + 3 * k}"], reworded := some s!"Since when is there a town {3 * k}?" }
  let (items, _) ← findPassages (.new 0) "made" rows docs 0
  let mut ok := items.size == 20
  for i in items do
    -- What each condition promises.
    ok := ok && holds i.right i.answers && !holds i.wrong i.answers && i.five.length == 5 && i.five[i.where]? == some i.right
      && (i.five.filter (holds · i.answers)).length == 1 && i.top5.length == 5
  let back ← IO.ofExcept (Lean.Json.parse (Lean.toJson items).compress >>= Lean.fromJson? (α := Array Item))
  ok := ok && back == items
  let answers := items.flatMap fun i => #[{ id := i.id, cond := "right", out := i.right : Answer }, { id := i.id, cond := "wrong", out := i.wrong }]
  let right := judge items answers
  ok := ok && items.all fun i => right[(i.id, "right")]? == some true && right[(i.id, "wrong")]? == some false
  IO.println (if ok then "all checks pass" else "FAIL")
  return if ok then 0 else 1

def main : List String → IO UInt32
  | ["items", squad, questions, pages, out] => do
    let items ← makeItems squad questions pages
    IO.FS.writeFile out (Lean.toJson items).compress
    IO.println s!"{items.size} questions"
    return 0
  | "ask" :: model :: items :: out :: conds :: rest => ask model items out conds rest
  | "table" :: items :: runs => do
    let all ← loadItems items
    let runs ← runs.mapM fun run => do
      let [name, fs] := run.splitOn "=" | throw (.userError s!"not NAME=FILES: {run}")
      return (name, judge all (← files fs))
    table all runs
    return 0
  | ["compare", items, a, b] => do compare (← loadItems items) (← files a) (← files b); return 0
  | ["no-model", dir, items] => do noModel dir items; return 0
  | [] => check
  | _ => do IO.eprintln "see the head of Main.lean for how to use this"; return 2
