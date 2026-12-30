import Ledger.Claim

/-!
# The ledger's page, and the checks outside Lean

    lake exe ledger page     write src/main/md/pl/lean-ledger.md
    lake exe ledger check    workflows run the tests that the claims name, every result
                             of the papers is listed, and the page can be made

The page is not in git: the site's build (`pages.yml`) makes it. When each change
committed its own copy, any two changes to the ledger clashed on it.

Run it in this directory. It reads `exported/`, which each package's workflow compares
with what the package's own ledger file, compiled, says.
-/

open Lean System Ledger

/-- Packages with their ledger files, in the page's order. A new package needs no line
here: `allPackages` finds it, and puts it after these. -/
def packages : List (String × String) :=
  [("ele", "EleLedger"), ("proofformer", "ProofFormerLedger"), ("aten-model", "AtenModelLedger"),
   ("aten-model-proofs", "AtenModelProofsLedger"), ("jaxproof", "JaxProofLedger"),
   ("tileproof", "TileProofLedger"), ("tileproof-proofs", "TileProofProofsLedger"),
   ("lmproof", "LMProofLedger"), ("lmproof-proofs", "LMProofProofsLedger"),
   ("lmproof-kv", "LMProofKvLedger"), ("lmproof-search", "LMProofSearchLedger"),
   ("servesim", "ServeSimLedger")]

/-- The papers, `src/main/tex/NAME/NAME.tex`, in the page's order. -/
def papers : List (String × String) :=
  [("ele-paper", "Ele"),
   ("eletts-paper", "EleTts"),
   ("rlm-paper", "λ-RLM"),
   ("lmproof-core", "The Shared Core of lmproof"),
   ("lmproof-paper", "The Models of lmproof"),
   ("lmproof-kv-paper", "Serving a Small Language Model from Lean"),
   ("lookup-paper", "Look It Up, or Say That Nothing Fits"),
   ("proofformer-paper", "ProofFormer"),
   ("torchproof-paper", "torchproof"),
   ("torchproof-proofs", "torchproof, the proofs"),
   ("tileproof-paper", "tileproof"),
   ("tileproof-proofs", "tileproof, the proofs"),
   ("jaxproof-paper", "jaxproof")]

def lean : FilePath := ".."
def root : FilePath := ".." / ".." / ".." / ".."
def workflows : FilePath := root / ".github" / "workflows"
def page : FilePath := root / "src" / "main" / "md" / "pl" / "lean-ledger.md"
def github := "https://github.com/vwulf/ettuge/blob/master"

/-! ## Reading the parts -/

/-- The packages above, then every other one with an export, by name. The package of
`exported/X.json` is the directory that has `X.lean`. -/
def allPackages : IO (List (String × String)) := do
  let mut more := #[]
  for f in ← ("exported" : FilePath).readDir do
    let some file := f.path.fileStem | continue
    if f.path.extension != some "json" || packages.any (·.2 == file) then continue
    let homes ← (← lean.readDir).filterM fun d => (d.path / s!"{file}.lean").pathExists
    let #[home] := homes
      | throw (IO.userError s!"exported/{file}.json: {homes.size} packages have a {file}.lean, not one")
    more := more.push (home.fileName, file)
  return packages ++ (more.qsort (·.1 < ·.1)).toList

/-- Claims of one sentence in two packages are one claim, with the evidence of both. -/
def merge (cs : Array Claim) : Array Claim := cs.foldl (init := #[]) fun out c =>
  match out.findIdx? fun d => d.place == c.place && d.number == c.number && d.text == c.text && d.mark == c.mark with
  | some i => out.modify i fun d => { d with evidence := d.evidence ++ c.evidence }
  | none => out.push c

def readPart (file : String) : IO (Array Claim) := do
  let text ← IO.FS.readFile ("exported" / s!"{file}.json")
  IO.ofExcept (Json.parse text >>= fromJson?)

/-! ## The papers' own numbering -/

/-- A numbered result as its paper has it: the number, and the text in brackets
after `\begin{theorem}`, if there is one. -/
structure Stated where
  number : String
  title : Option String

def hasSub (s sub : String) : Bool := (s.splitOn sub).length > 1

/-- A line of LaTeX without its comment. -/
def uncomment (l : String) : String :=
  let rec go : List Char → List Char
    | '\\' :: c :: cs => '\\' :: c :: go cs
    | '%' :: _ => []
    | c :: cs => c :: go cs
    | [] => []
  String.ofList (go l.toList)

/-- What the brackets at the start hold; brackets and braces inside may nest. -/
def bracketed (s : List Char) : Option String :=
  let rec go (depth : Nat) (acc : List Char) : List Char → Option String
    | [] => none
    | c :: cs =>
      if c == ']' && depth == 1 then some (String.ofList acc.reverse)
      else
        let depth := if c == '[' || c == '{' then depth + 1 else if c == ']' || c == '}' then depth - 1 else depth
        go depth (c :: acc) cs
  match s with
  | '[' :: cs => go 1 [] cs
  | _ => none

/-- Theorems and the rest share one counter with the definitions, by section. -/
def stated (tex : String) : Array Stated := Id.run do
  let text := "\n".intercalate ((tex.splitOn "\n").map uncomment)
  let body := (text.splitOn "\\begin{document}").getD 1 ""
  let mut section_ := 0
  let mut n := 0
  let mut out := #[]
  -- Every command starts a piece: `begin{theorem}[…]…`
  for (piece, rest) in pieces (body.splitOn "\\") do
    if piece.startsWith "section{" then
      section_ := section_ + 1
      n := 0
    for (env, name) in [("theorem", "Theorem"), ("proposition", "Proposition"), ("lemma", "Lemma"),
        ("corollary", "Corollary"), ("definition", "")] do
      let head := "begin{" ++ env ++ "}"
      if piece.startsWith head then
        n := n + 1
        unless name.isEmpty do
          let after := (piece.drop head.length).toString ++ "\\" ++ "\\".intercalate rest
          out := out.push { number := s!"{name} {section_}.{n}", title := bracketed after.toList }
  return out
where
  /-- Each piece with the few after it, enough for a title. -/
  pieces : List String → List (String × List String)
    | [] => []
    | p :: ps => (p, ps.take 40) :: pieces ps

/-- The words of a title, for comparing: runs of letters, in lower case. -/
def wordsOf (s : String) : List String :=
  ((s.map fun c => if c.isAlpha then c.toLower else ' ').splitOn " ").filter (·.length > 2)

/-- A title without its LaTeX commands and their arguments, which are mostly links
to the source. -/
def plain (title : String) : String :=
  let rec go (depth : Nat) (command : Bool) : List Char → List Char
    | [] => []
    | c :: cs =>
      if c == '{' then go (depth + 1) false cs
      else if c == '}' then ' ' :: go (depth - 1) false cs
      else if depth > 0 then go depth false cs
      else if c == '\\' then ' ' :: go 0 true cs
      else if command && c.isAlpha then go 0 true cs
      else c :: go 0 false cs
  String.ofList (go 0 false title.toList)

/-! ## The checks -/

def exists_ (p : FilePath) : IO Bool := p.pathExists

/-- `name` follows `before` in the text, and does not go on after that. -/
def mentions (text before name : String) : Bool :=
  ((text.splitOn (before ++ name)).drop 1).any fun rest =>
    match rest.toList with
    | c :: _ => !(c.isAlphanum || c == '-' || c == '_')
    | [] => true

def lakefile (package : String) : IO String := do
  for f in ["lakefile.lean", "lakefile.toml"] do
    if ← exists_ (lean / package / f) then return ← IO.FS.readFile (lean / package / f)
  return ""

/-- What is wrong with a piece of evidence. -/
def wrong (flows : Array String) : Evidence → IO (Option String)
  | .proof .. => return none  -- Lean has checked it.
  | .exe package name => do
    let lake ← lakefile package
    unless hasSub lake s!"lean_exe «{name}»" || hasSub lake s!"lean_exe {name} "
        || hasSub lake s!"[[lean_exe]]\nname = \"{name}\"" do
      return s!"no executable {name} in {package}"
    unless flows.any fun t => mentions t "bin/" name || mentions t "exe " name do
      return s!"no workflow runs {name}"
    return none
  | .step flow name => do
    unless ← exists_ (workflows / flow) do return s!"no workflow {flow}"
    unless name.isEmpty || hasSub (← IO.FS.readFile (workflows / flow)) s!"- name: {name}\n" do
      return s!"no step '{name}' in {flow}"
    return none
  | .guard file => do
    unless ← exists_ (lean / file) do return s!"no file {file}"
    unless hasSub (← IO.FS.readFile (lean / file)) "#guard" do return s!"no #guard in {file}"
    return none

def problems (cs : Array Claim) : IO (Array String) := do
  let mut bad := #[]
  let mut flows := #[]
  for f in ← workflows.readDir do
    if f.path.extension == some "yml" then flows := flows.push (← IO.FS.readFile f.path)
  for c in cs do
    for e in c.evidence do
      if let some w ← wrong flows e then bad := bad.push s!"{c.place}: {c.text}: {w}"
    if c.number.isSome && !papers.any (·.1 == c.place) then bad := bad.push s!"no paper {c.place} in Main.lean"
  for (paper, _) in papers do
    let inPaper := stated (← IO.FS.readFile (root / "src" / "main" / "tex" / paper / s!"{paper}.tex"))
    let listed := cs.filter fun c => c.place == paper && c.number.isSome
    for s in inPaper do
      match listed.filter (·.number == some s.number) with
      | #[] => bad := bad.push s!"{paper}: {s.number} is not in the ledger"
      | #[c] =>
        if let some t := s.title then
          let here := wordsOf c.text
          unless (wordsOf (plain t)).all here.contains do
            bad := bad.push s!"{paper}: {s.number} is '{c.text}' here, but [{t}] in the paper"
      | _ => bad := bad.push s!"{paper}: {s.number} is in the ledger twice, with different titles or marks"
    for c in listed do
      unless inPaper.any (some ·.number == c.number) do
        bad := bad.push s!"{paper} has no {c.number.getD ""} ({c.text})"
  return bad

/-! ## The page -/

/-- Where a module's file is: in the package that names it, or in the one it compiles
the module from. -/
def fileOf (module : String) : IO String := do
  let path := module.replace "." "/" ++ ".lean"
  for (p, _) in ← allPackages do
    if ← exists_ (lean / p / path) then return s!"src/main/lean/{p}/{path}"
  throw (IO.userError s!"no file for the module {module}")

/-- The last part of a name, or the last two where one alone says little. -/
def short (name : String) : String :=
  match (name.splitOn ".").reverse with
  | a :: b :: _ => if ["run", "head", "tail", "instLawfulApplicative"].contains a then s!"{b}.{a}" else a
  | _ => name

def shown : Evidence → IO String
  | .proof name module native => do
    let why := match native with
      | some w => s!" (also trusts compiled code, {w})"
      | none => ""
    return s!"[`{short name}`]({github}/{← fileOf module}){why}"
  | .exe package name => return s!"[`{name}`]({github}/src/main/lean/{package})"
  | .step flow name => return s!"[{if name.isEmpty then flow else name}]({github}/.github/workflows/{flow})"
  | .guard file => return s!"[examples]({github}/src/main/lean/{file})"

def by_ (c : Claim) : IO String := do
  if c.evidence.isEmpty then return c.note
  return ", ".intercalate (← c.evidence.toList.mapM shown)

def Ledger.Mark.show : Mark → String
  | .proved => "proved" | .tested => "tested" | .argued => "argued" | .trusted => "trusted" | .open => "open"

def render (cs : Array Claim) : IO String := do
  let ours := cs.filter (·.number.isNone)
  let results := cs.filter (·.number.isSome)
  let count (m : Mark) := (ours.filter (·.mark == m)).size
  let proved (cs : Array Claim) := (cs.filter (·.mark == .proved)).size
  let mut out := s!"# The Ledger: What the Lean Stack Proves, Tests and Trusts

*Dec 23, 2026 · Vishwas*

> The ledger is written in Lean, one file in each package ([how]({github}/src/main/lean/ledger)), and a Lean program makes this page from those. A claim marked proved names its theorem in code: if the name is wrong, or the proof uses `sorry` or an axiom beyond Lean's three standard ones, the package does not build. The page says where a proof also trusts compiled code. CI checks that each test named here is run by a workflow.

The [Lean stack](../Essays/lean-stack) has proofs about models and tests of the code around them. It is easy to read a proof as saying more than it does. This page says for each claim which it is.

| Mark | It means | Claims |
|---|---|---|
| **proved** | a theorem that Lean checks, about the definitions in the code | {count .proved} |
| **tested** | a program in CI checks it, on examples or random inputs; it can still be false | {count .tested} |
| **trusted** | assumed: Lean cannot see it, and no test is about it alone | {count .trusted} |
| **open** | not known to hold, or not stated yet | {count .open} |

Where numbers appear, most proofs are about exact arithmetic, and that `Float` comes close is tested, never proved. A few hold on `Float` bit for bit, because the two programs they compare do the same operations in the same order. Their claims say so.
"
  let areas := ours.foldl (init := #[]) fun as c => if as.contains c.place then as else as.push c.place
  for a in areas do
    out := out ++ s!"\n## {a}\n\n| Claim | Mark | By |\n|---|---|---|\n"
    for c in ours do
      if c.place == a then out := out ++ s!"| {c.text} | {c.mark.show} | {← by_ c} |\n"
  out := out ++ s!"\n## The papers\n\nEvery theorem, proposition, lemma and corollary of the stack's papers: {results.size}, of which {proved results} are proved in this repository's Lean. The others are argued on paper, or their proof is not in it yet:\n\n"
  for c in results do
    if c.mark != .proved then
      out := out ++ s!"- [{(papers.lookup c.place).getD c.place}]({c.place}.pdf), {c.number.getD ""}: {c.text}: {c.note}\n"
  for (paper, title) in papers do
    let tex := stated (← IO.FS.readFile (root / "src" / "main" / "tex" / paper / s!"{paper}.tex"))
    let mine := tex.flatMap fun s => results.filter fun c => c.place == paper && c.number == some s.number
    out := out ++ s!"\n### {title}\n\n[PDF]({paper}.pdf) · {proved mine} of {mine.size} proved in Lean\n\n| | Claim | Proved by |\n|---|---|---|\n"
    for c in mine do
      let evidence ← if c.mark == .proved then by_ c else pure (if c.mark == .open then "not here yet, see above" else "on paper only")
      out := out ++ s!"| {c.number.getD ""} | {c.text} | {evidence} |\n"
  return out

def main (args : List String) : IO UInt32 := do
  let mut cs := #[]
  for (_, file) in ← allPackages do cs := cs ++ (← readPart file)
  cs := merge cs
  match args with
  | ["page"] => IO.FS.writeFile page (← render cs); return 0
  | ["check"] =>
    let mut bad ← problems cs
    try discard <| render cs catch e => bad := bad.push s!"the page: {e}"
    for b in bad do IO.eprintln b
    if bad.isEmpty then IO.println s!"{cs.size} claims: the tests they name are run, the papers' results are all here, the page can be made"
    return if bad.isEmpty then 0 else 1
  | _ => IO.eprintln "lake exe ledger check | page"; return 2
