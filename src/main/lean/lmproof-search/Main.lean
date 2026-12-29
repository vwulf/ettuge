import LMProof.Check
import LMProofSearch

/-!
`lmproof-search`:

    lmproof-search index STORE FILE…           pages (.md), or a JSON array of texts (.json)
    lmproof-search ask STORE QUESTION          the five best passages
    lmproof-search answer STORE IN.json OUT    many questions: IN is [{"id", "question"}, …],
                                               OUT gets a line of JSON for each, with the
                                               passages each search finds, best first
    lmproof-search time                        how long the exact search takes
    lmproof-search                             the checks that need no model
-/

open LMProof LMProof.MiniLM LMProofSearch
open Ele.Nearest (Hit)

def models : System.FilePath := "../lmproof/.lake"

def loadEncoder : IO Net := load (models / "minilm") 256 false
def loadReader : IO Net := load (models / "minilm-rerank") 512 true

def read (path : System.FilePath) : IO (List Pages.Passage) := do
  let text ← IO.FS.readFile path
  if path.extension == some "json" then
    let texts : List String ← IO.ofExcept (Lean.Json.parse text >>= Lean.fromJson?)
    return texts.map ({ page := path.toString, text := · })
  return Pages.passages path.toString text

def index (dir : System.FilePath) (files : List String) : IO Unit := do
  let mut seen : Std.HashSet String := {}
  let mut passages := #[]
  for f in files do
    for p in ← read f do
      if !seen.contains p.text then
        seen := seen.insert p.text
        passages := passages.push p
  let start ← IO.monoMsNow
  let store ← Store.build (← loadEncoder) passages (← Store.load dir) fun i => do
    IO.println s!"{i} of {passages.size} passages, {((← IO.monoMsNow) - start) / 1000} s"
    (← IO.getStdout).flush
  store.save dir
  IO.println s!"{store.count} passages from {files.length} files in {((← IO.monoMsNow) - start) / 1000} s"

def open_ (dir : System.FilePath) : IO Store := do
  let some s ← Store.load dir | throw (.userError s!"no store in {dir}: run `lmproof-search index` first")
  return s

def askOne (dir : System.FilePath) (text : String) : IO Unit := do
  let store ← open_ dir
  let some q := Store.ask (← loadEncoder) text | throw (.userError "no vector for the question")
  for h in store.reRead (← loadReader) 5 q do
    let p := store.passages[h.id]!
    IO.println s!"{h.score.toNat / 1000000 - (-h.score).toNat / 1000000}  {p.page}\n{p.text}\n"

structure Item where
  id : String
  question : String
  deriving Lean.FromJson

def answer (dir : System.FilePath) (input output : System.FilePath) : IO Unit := do
  let store ← open_ dir
  let items : Array Item ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile input) >>= Lean.fromJson?)
  let encoder ← loadEncoder
  let reader ← loadReader
  let out ← IO.FS.Handle.mk output .write
  let start ← IO.monoMsNow
  for i in items do
    let some q := Store.ask encoder i.question | throw (.userError s!"no vector for {i.id}")
    let found (hits : List Hit) := Lean.toJson (hits.map fun h => store.passages[h.id]!.text)
    out.putStrLn (Lean.Json.mkObj [("id", i.id), ("words", found (store.byWords 20 q)),
      ("meaning", found (store.byMeaning 20 q)), ("joined", found (store.joined 20 q)),
      ("reread", found (store.reRead reader 20 q))]).compress
    out.flush
  IO.println s!"{items.size} questions in {((← IO.monoMsNow) - start) / 1000} s"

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
  | ["time"] => do for n in [1000, 10000, 50000] do timeSearch n
                   return 0
  | [] => check
  | _ => do IO.eprintln "see the head of Main.lean for how to use this"; return 2
