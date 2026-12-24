import LeanCheckpoint.Ledger

/-!
# `lean-checkpoint`

```
lean-checkpoint collect <file.lean>... [--name N] [--out report.json] [--html review.html]
                        [--no-build] [--workspace DIR]
lean-checkpoint render <report.json> <review.html>
lean-checkpoint status <report.json>
lean-checkpoint signoff <file.lean> <id> <hash> <approved|flagged> <reviewer> [--note T] [--date D]
lean-checkpoint set-artifact <file.lean> <name> <slug>
```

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

def positional (args : List String) : List String :=
  let valued := ["--name", "--out", "--html", "--note", "--date", "--workspace"]
  let rec go : List String → List String
    | [] => []
    | [a] => if a.startsWith "--" then [] else [a]
    | a :: b :: rest =>
      if valued.contains a then go rest
      else if a.startsWith "--" then go (b :: rest)
      else a :: go (b :: rest)
  go args

def collectFile (path : String) (noBuild : Bool) (workspace : Option String) : IO FileReport := do
  let file ← IO.FS.realPath path
  let pkg ← packageDir file
  -- Lake runs here: the file's own package, or `--workspace`, e.g. one that builds
  -- only the core modules of a package that otherwise needs Mathlib.
  let ws ← match workspace with
    | some w => IO.FS.realPath w
    | none => pure pkg
  let root ← runOr "git" #["-C", pkg.toString, "rev-parse", "--show-toplevel"] (dflt := pkg.toString)
  let rel := relTo pkg file
  let source ← IO.FS.readFile file
  let target := if ws == pkg then rel else file.toString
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
  let ledger ← Ledger.load pkg
  let realRoot ← IO.FS.realPath root
  pure (fileReport (moduleOf rel) (relTo realRoot file) source msgs (ledger.signoffs.get? ·) buildError)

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
  let reports ← files.toArray.mapM (collectFile · noBuild (flag args "--workspace"))
  let pkg ← packageDir (← IO.FS.realPath files.head!)
  let name := (flag args "--name").getD (reports[0]!.module)
  let ledger ← Ledger.load pkg
  let rev ← runOr "git" #["-C", pkg.toString, "rev-parse", "HEAD"]
  let remote ← runOr "git" #["-C", pkg.toString, "remote", "get-url", "origin"]
  let date ← runOr "date" #["-u", "+%Y-%m-%dT%H:%M:%SZ"]
  let r : Report := {
    name, repo := repoOfRemote remote, rev, generated := date
    artifact := (ledger.artifacts.get? name).getD "", files := reports }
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
    IO.eprintln "usage: lean-checkpoint collect|render|status|signoff|set-artifact (see Main.lean)"
    return 2
