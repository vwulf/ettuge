import LeanCheckpoint.Ledger
import LeanCheckpoint.Paper

/-!
# `lean-checkpoint`

```
lean-checkpoint collect <file.lean>... [--name N] [--out report.json] [--html review.html]
                        [--no-build] [--no-math] [--workspace DIR] [--paper file.tex]...
lean-checkpoint render <report.json> <review.html>
lean-checkpoint status <report.json>
lean-checkpoint ready <file.lean>
lean-checkpoint signoff <file.lean> <id> <hash> <approved|flagged> <reviewer> [--note T] [--date D]
lean-checkpoint set-artifact <file.lean> <name> <slug>
```

`serve` (the page with cells you can edit and run) is `serve/server.py`, which
`bin/lean-checkpoint` starts; it calls `collect` for the page.

`collect` exits 1 when a checkpoint fails, so it can gate a hook or CI.
-/

open Lean LeanCheckpoint

def template : String := include_str "page/review.html"

def run (cmd : String) (args : Array String) (cwd : Option System.FilePath := none) : IO IO.Process.Output :=
  IO.Process.output { cmd, args, cwd }

def runOr (cmd : String) (args : Array String) (cwd : Option System.FilePath := none) (dflt := "") : IO String := do
  try
    let o ← run cmd args cwd
    pure (if o.exitCode == 0 then o.stdout.trimAscii.toString else dflt)
  catch _ => pure dflt

/-- The directory above `file` that holds a lakefile. -/
partial def packageDir (file : System.FilePath) : IO System.FilePath := do
  let rec up (d : System.FilePath) : IO System.FilePath := do
    if (← (d / "lakefile.toml").pathExists) || (← (d / "lakefile.lean").pathExists) then return d
    match d.parent with
    | some p => if p == d then throw (IO.userError s!"no lakefile above {file}") else up p
    | none => throw (IO.userError s!"no lakefile above {file}")
  up (← IO.FS.realPath file).parent.get!

def relTo (base path : System.FilePath) : String :=
  let b := base.toString
  let p := path.toString
  if p.startsWith (b ++ "/") then (p.drop (b.length + 1)).toString else p

def moduleOf (rel : String) : String :=
  let r := if rel.endsWith ".lean" then (rel.dropEnd 5).toString else rel
  r.replace "/" "."

def htmlOf (r : Report) : String :=
  let j := (toJson r).compress.replace "<" "\\u003c"
  template.replace "/*REPORT*/null" j

/-- Write a file, creating its directory first. -/
def writeOut (path : String) (content : String) : IO Unit := do
  if let some d := (System.FilePath.mk path).parent then
    if !d.toString.isEmpty then IO.FS.createDirAll d
  IO.FS.writeFile path content

def flag (args : List String) (name : String) : Option String :=
  match args.dropWhile (· != name) with
  | _ :: v :: _ => some v
  | _ => none

/-- Every value of a flag that may repeat. -/
def flags : List String → String → List String
  | a :: v :: rest, name => if a == name then v :: flags rest name else flags (v :: rest) name
  | _, _ => []

def positional (args : List String) : List String :=
  let valued := ["--name", "--out", "--html", "--note", "--date", "--workspace", "--paper"]
  let rec go : List String → List String
    | [] => []
    | [a] => if a.startsWith "--" then [] else [a]
    | a :: b :: rest =>
      if valued.contains a then go rest
      else if a.startsWith "--" then go (b :: rest)
      else a :: go (b :: rest)
  go args

/-! ## Mathematics beside the code

With LeanTeX in the workspace, the file is elaborated once with two additions:
`import LeanTeX.Index` after its imports, and at the end a command that finds each
name a checkpoint declares or inspects and logs its statement or equations as
LaTeX (`LeanTeX.Index.display`, as the companion sites' `#math_index` does). The
file on disk imports nothing for it, and a failing checkpoint does not hide the
others' mathematics. Message lines are mapped back to the file's own. -/

def hasLeanTeX (ws : System.FilePath) : IO Bool := do
  for f in ["lake-manifest.json", "lakefile.toml", "lakefile.lean"] do
    let p := ws / f
    if ← p.pathExists then
      if ((← IO.FS.readFile p).splitOn "leantex").length > 1 then return true
  return false

def leanStr (s : String) : String := (Json.str s).compress

def mathTail (wants : Array (String × String)) : String :=
  let pairs := ", ".intercalate (wants.toList.map fun (a, b) => s!"({leanStr a}, {leanStr b})")
  s!"

open Lean Elab Command Meta in
#eval show CommandElabM Unit from do
  let env ← getEnv
  let modOf (c : Name) : Option Name := do
    let i ← env.getModuleIdxFor? c
    env.header.moduleNames[i.toNat]?
  let all := env.constants.toList.map (·.1) |>.filter fun c => !LeanTeX.Index.isAuxiliary env c
  for (cp, s) in ([{pairs}] : List (String × String)) do
    let n := s.toName
    let suffix (c : Name) := n.components.reverse.isPrefixOf c.components.reverse
    let cands := if env.contains n then [n] else all.filter suffix
    -- declared in this file, else the only match
    let here := cands.filter (modOf · |>.isNone)
    let pick := if here.length == 1 then here else cands
    let [c] := pick | continue
    let some info := env.find? c | continue
    let tex? ← liftTermElabM do
      try LeanTeX.Index.display c info catch _ => pure none
    let kind := match info with
      | .thmInfo _ => \"theorem\" | .defnInfo _ => \"def\" | .axiomInfo _ => \"axiom\"
      | .inductInfo _ => \"inductive\" | .opaqueInfo _ => \"opaque\" | _ => \"other\"
    let mod := (modOf c).map (·.toString) |>.getD \"\"
    let (line, endLine) := match ← findDeclarationRanges? c with
      | some r => (r.range.pos.line, r.range.endPos.line)
      | none => (0, 0)
    if let some tex := tex? then
      logInfo m!\"LCMATH \{(Json.mkObj [(\"cp\", Json.str cp), (\"name\", Json.str c.toString), (\"tex\", Json.str tex), (\"kind\", Json.str kind), (\"module\", Json.str mod), (\"line\", toJson line), (\"endLine\", toJson endLine)]).compress}\"
"

/-! ## Before the first run

Lake clones every dependency of a package before it checks any file, whether or not
the file uses them, and it compiles Mathlib from source if its prebuilt files are
missing. Both can take minutes (the second, hours), so say so, show Lake's own
progress, and fetch Mathlib's prebuilt files when the file needs them. -/

/-- The git dependencies in the workspace's manifest whose clones are missing. -/
def missingDeps (ws : System.FilePath) : IO (Array String) := do
  let manifest := ws / "lake-manifest.json"
  unless ← manifest.pathExists do return #[]
  let .ok j := Json.parse (← IO.FS.readFile manifest) | return #[]
  let dir := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
  let pkgs := (j.getObjValAs? (Array Json) "packages").toOption.getD #[]
  pkgs.filterMapM fun p => do
    let .ok "git" := p.getObjValAs? String "type" | return none
    let .ok name := p.getObjValAs? String "name" | return none
    return if ← (ws / dir / name).pathExists then none else some name

/-- The modules a file imports, from its header. -/
def importsOf (source : String) : List String :=
  (source.splitOn "\n").filterMap fun l =>
    let ws := (l.splitOn " ").filter (!·.isEmpty)
    match ws.dropWhile (["public", "meta"].contains ·) with
    | "import" :: rest => (rest.dropWhile (["all"].contains ·)).head?.map (·.trimAscii.toString)
    | _ => none

/-- Whether `file` imports Mathlib, directly or through modules of its own package. -/
partial def needsMathlib (pkg file : System.FilePath) : IO Bool := do
  let rec go (seen : Std.HashSet String) : List System.FilePath → IO Bool
    | [] => return false
    | f :: rest => do
      if seen.contains f.toString || !(← f.pathExists) then go seen rest
      else
        let ms := importsOf (← IO.FS.readFile f)
        if ms.any (fun m => m == "Mathlib" || m.startsWith "Mathlib.") then return true
        go (seen.insert f.toString) (ms.map (fun m => pkg / (m.replace "." "/" ++ ".lean")) ++ rest)
  go {} [file]

/-- Whether the workspace depends on Mathlib and lacks its built files. -/
def mathlibUnbuilt (ws : System.FilePath) : IO Bool := do
  let manifest := ws / "lake-manifest.json"
  unless ← manifest.pathExists do return false
  let .ok j := Json.parse (← IO.FS.readFile manifest) | return false
  let dir := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
  let pkgs := (j.getObjValAs? (Array Json) "packages").toOption.getD #[]
  unless pkgs.any (fun p => (p.getObjValAs? String "name").toOption == some "mathlib"
      && (p.getObjValAs? String "type").toOption == some "git") do return false
  return !(← (ws / dir / "mathlib" / ".lake" / "build" / "lib" / "lean" / "Mathlib").pathExists)

/-- Run a command with its output on our stderr, so its progress shows. -/
def runShown (cmd : String) (args : Array String) (cwd : System.FilePath) : IO UInt32 := do
  let child ← IO.Process.spawn { cmd := "sh", args := #["-c", "exec \"$@\" >&2", "sh", cmd] ++ args, cwd }
  child.wait

/-- Fetch what a first run needs, saying what is being waited for. -/
def prepare (ws pkg file : System.FilePath) : IO Unit := do
  let missing ← missingDeps ws
  if !missing.isEmpty then
    IO.eprintln s!"lean-checkpoint: first run in {ws}: Lake downloads {missing.size} dependencies before it can check anything ({", ".intercalate missing.toList}). This happens once and can take a few minutes."
    if (← runShown "lake" #["env", "true"] ws) != 0 then
      IO.eprintln "lean-checkpoint: the download failed; Lean's own error follows."
      return
  if (← needsMathlib pkg file) && (← mathlibUnbuilt ws) then
    IO.eprintln "lean-checkpoint: this file uses Mathlib, whose prebuilt files are missing. Running `lake exe cache get` (once; a few GB)."
    if (← runShown "lake" #["exe", "cache", "get"] ws) != 0 then
      throw (IO.userError s!"`lake exe cache get` failed in {ws}; not checking, because Lake would compile Mathlib from source")

/-- What a check of `file` would have to download first, if anything. -/
def notReady (path : String) : IO (Option String) := do
  let file ← IO.FS.realPath path
  let pkg ← packageDir file
  let missing ← missingDeps pkg
  if !missing.isEmpty then
    return some s!"{missing.size} dependencies are not downloaded yet; run `lake env true` in {pkg}"
  if (← needsMathlib pkg file) && (← mathlibUnbuilt pkg) then
    return some s!"Mathlib's prebuilt files are missing; run `lake exe cache get` in {pkg}"
  return none

/-- Run Lean on `target` in `ws`; JSON messages, and the build error if Lean never ran. -/
def elaborate (ws : System.FilePath) (target : String) (noBuild : Bool) : IO (Array Msg × String) := do
  let args := if noBuild then #["env", "lean", "--json", target] else #["lean", target, "--", "--json"]
  IO.eprintln s!"lean-checkpoint: lake {" ".intercalate args.toList}  (in {ws})"
  let out ← try run "lake" args ws catch e =>
    pure { exitCode := 127, stdout := "", stderr := s!"could not run lake: {e}" }
  let lines := (out.stdout.splitOn "\n").filter (·.trimAsciiStart.toString.startsWith "{")
  let msgs := lines.toArray.filterMap fun l => (Json.parse l).toOption.bind parseMsg
  let other := (out.stdout.splitOn "\n").filter (fun l => !l.trimAsciiStart.toString.startsWith "{") |> "\n".intercalate
  let buildError :=
    if out.exitCode != 0 && msgs.isEmpty then
      let t := (other ++ "\n" ++ out.stderr).trimAscii.toString
      if t.isEmpty then s!"lake exited with code {out.exitCode} and printed nothing" else t
    else ""
  return (msgs, buildError)

def collectFile (path : String) (noBuild : Bool) (workspace : Option String) (math : Bool)
    (papers : Array Paper.Paper := #[]) : IO FileReport := do
  let file ← IO.FS.realPath path
  let pkg ← packageDir file
  -- Lake runs here: the file's own package, or `--workspace`, e.g. one that builds
  -- only the core modules of a package that otherwise needs Mathlib.
  let ws ← match workspace with
    | some w => IO.FS.realPath w
    | none => pure pkg
  prepare ws pkg file
  let root ← runOr "git" #["-C", pkg.toString, "rev-parse", "--show-toplevel"] (dflt := pkg.toString)
  let rel := relTo pkg file
  let source ← IO.FS.readFile file
  let srcLines := (source.splitOn "\n").toArray
  let target := if ws == pkg then rel else file.toString
  let wants := (regions srcLines).1.flatMap fun r =>
    (mentionedNames (srcLines.extract (r.codeStart - 1) r.codeEnd)).map (r.id, ·)
  let leantex ← hasLeanTeX ws
  let mut msgs : Array Msg := #[]
  let mut buildError := ""
  let mut mathNote := ""
  let mut items : Std.HashMap String (Array MathItem) := {}
  if math && !wants.isEmpty && leantex then
    -- the file plus LeanTeX, in a scratch copy
    let k := ((srcLines.toList.zipIdx.filter fun (l, _) => l.trimAscii.toString.startsWith "import ").getLast?.map (·.2 + 1)).getD 0
    let aug := srcLines.extract 0 k ++ #["import LeanTeX.Index"] ++ srcLines.extract k srcLines.size
    let dir := ws / ".lake" / "lean-checkpoint"
    IO.FS.createDirAll dir
    let scratch := dir / ((moduleOf rel).replace "." "_" ++ ".lean")
    IO.FS.writeFile scratch ("\n".intercalate aug.toList ++ mathTail wants)
    let (ms, be) ← elaborate ws scratch.toString noBuild
    if be.isEmpty then
      for m in ms do
        if m.text.startsWith "LCMATH " then
          let some j := (Json.parse (m.text.drop 7).toString).toOption | continue
          let some cp := (j.getObjValAs? String "cp").toOption | continue
          let some name := (j.getObjValAs? String "name").toOption | continue
          let some tex := (j.getObjValAs? String "tex").toOption | continue
          let kind := (j.getObjValAs? String "kind").toOption.getD ""
          -- a declaration in this file has no module in its own environment
          let module := match (j.getObjValAs? String "module").toOption with
            | some "" | none => moduleOf rel
            | some m => m
          let line := (j.getObjValAs? Nat "line").toOption.getD 0
          let endLine := (j.getObjValAs? Nat "endLine").toOption.getD line
          let path := module.replace "." "/" ++ ".lean"
          -- the paper result that links into the declaration (or its doc comment above)
          let paper := papers.findSome? fun p => p.entries.find? fun e =>
            e.refs.any fun (f, n) => (f == path || f.endsWith ("/" ++ path)) && line ≤ n + 3 && n ≤ endLine
          items := items.insert cp (((items.get? cp).getD #[]).push { name, tex, kind, module, line, paper })
        else if m.line == k + 1 then
          mathNote := s!"No mathematics: `import LeanTeX.Index` failed: {m.text}"
        else
          let back (l : Nat) := if l > k + 1 then l - 1 else l
          let m := { m with line := back m.line, endLine := back m.endLine }
          if m.line ≤ srcLines.size then msgs := msgs.push m
          else if m.severity == "error" then mathNote := s!"The LeanTeX step failed: {m.text}"
    else
      mathNote := s!"No mathematics: the run with LeanTeX did not build.\n{be.take 800}"
      (msgs, buildError) ← elaborate ws target noBuild
  else
    if math && !wants.isEmpty then
      mathNote := s!"No mathematics: LeanTeX is not a dependency of {ws}. Add it (documentation only, as No Magic does) to show each statement as math."
    (msgs, buildError) ← elaborate ws target noBuild
  let ledger ← Ledger.load pkg
  let realRoot ← IO.FS.realPath root
  let rep := fileReport (moduleOf rel) (relTo realRoot file) source msgs (ledger.signoffs.get? ·) buildError
  return { rep with
    mathNote
    checkpoints := rep.checkpoints.map fun c => { c with math := (items.get? c.id).getD #[] } }

def summary (r : Report) : String := Id.run do
  let mut s := s!"{r.name}: {r.result}\n"
  for f in r.files do
    s := s ++ s!"  {f.module} ({f.path})\n"
    if !f.buildError.isEmpty then s := s ++ s!"    BUILD FAILED\n{f.buildError}\n"
    for c in f.checkpoints do
      s := s ++ s!"    [{c.result}] [{c.review}] {c.id} ({c.hash})\n"
      for m in c.messages do
        if m.severity != "information" then
          s := s ++ s!"        line {m.line} {m.severity}: {(m.text.splitOn "\n").headD ""}\n"
    for m in f.outside do
      if m.severity != "information" then
        s := s ++ s!"    outside checkpoints, line {m.line} {m.severity}: {(m.text.splitOn "\n").headD ""}\n"
  return s

def collect (args : List String) : IO UInt32 := do
  let files := positional args
  if files.isEmpty then throw (IO.userError "collect: give at least one .lean file")
  let noBuild := args.contains "--no-build"
  let papers ← (flags args "--paper").toArray.mapM fun (p : String) => do
    pure (Paper.parse ((System.FilePath.fileName p).getD p) (← IO.FS.readFile p))
  for p in papers do
    IO.eprintln s!"lean-checkpoint: {p.file}: {p.entries.size} results link to Lean"
  let reports ← files.toArray.mapM (collectFile · noBuild (flag args "--workspace") (!args.contains "--no-math") papers)
  let pkg ← packageDir (← IO.FS.realPath files.head!)
  let name := (flag args "--name").getD (reports[0]!.module)
  let ledger ← Ledger.load pkg
  let rev ← runOr "git" #["-C", pkg.toString, "rev-parse", "HEAD"]
  let remote ← runOr "git" #["-C", pkg.toString, "remote", "get-url", "origin"]
  let date ← runOr "date" #["-u", "+%Y-%m-%dT%H:%M:%SZ"]
  let r : Report := {
    name, repo := repoOfRemote remote, rev, generated := date
    artifact := (ledger.artifacts.get? name).getD "", files := reports
    macros := papers.foldl (· ++ ·.macros) #[] }
  let json := (toJson r).pretty
  match flag args "--out" with
  | some o => writeOut o json
  | none => pure ()
  match flag args "--html" with
  | some h => writeOut h (htmlOf r)
  | none => pure ()
  if (flag args "--out").isNone && (flag args "--html").isNone then IO.println json
  IO.eprint (summary r)
  return if r.result == "fail" then 1 else 0

def loadReport (p : String) : IO Report := do
  IO.ofExcept (fromJson? (← IO.ofExcept (Json.parse (← IO.FS.readFile p))))

def main (args : List String) : IO UInt32 := do
  match args with
  | "collect" :: rest => collect rest
  | ["ready", file] =>
    match ← notReady file with
    | some why => IO.println why; return 3
    | none => return 0
  | ["render", rep, out] =>
    writeOut out (htmlOf (← loadReport rep)); return 0
  | ["status", rep] =>
    let r ← loadReport rep
    IO.print (summary r); return if r.result == "fail" then 1 else 0
  | "signoff" :: rest =>
    match positional rest with
    | [file, id, h, status, reviewer] =>
      unless status == "approved" || status == "flagged" do
        throw (IO.userError "status must be approved or flagged")
      let f ← IO.FS.realPath file
      let pkg ← packageDir f
      let date ← match flag rest "--date" with
        | some d => pure d
        | none => runOr "date" #["-u", "+%Y-%m-%dT%H:%M:%SZ"]
      let l ← Ledger.load pkg
      let key := s!"{moduleOf (relTo pkg f)}#{id}"
      let so : SignOff := { hash := h, status, reviewer, date, note := (flag rest "--note").getD "" }
      ({ l with signoffs := l.signoffs.insert key so }).save pkg
      IO.println s!"{key}: {status} at {h}"; return 0
    | _ => throw (IO.userError "signoff <file.lean> <id> <hash> <approved|flagged> <reviewer> [--note T] [--date D]")
  | ["set-artifact", file, name, slug] =>
    let pkg ← packageDir (← IO.FS.realPath file)
    let l ← Ledger.load pkg
    ({ l with artifacts := l.artifacts.insert name slug }).save pkg
    return 0
  | _ =>
    IO.eprintln "usage: lean-checkpoint collect|serve|render|status|signoff|set-artifact (see Main.lean)"
    return 2
