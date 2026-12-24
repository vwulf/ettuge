import Lean.Data.Json
import LeanCheckpoint.Source
import LeanCheckpoint.Paper

/-!
# The report

`collect` elaborates each file with `lake lean <file> -- --json`, which builds the
file's imports first and prints one JSON object per message. Each message goes to
the checkpoint whose lines contain it. A checkpoint fails if it has an error
(a failed `#guard` is an error), warns on any warning (`sorry` among them), and
passes otherwise.

A checkpoint's hash covers its code and the text of its messages, not their line
numbers, so moving a checkpoint keeps its sign-off and changing what it says or
prints does not.
-/

namespace LeanCheckpoint
open Lean

structure Msg where
  line : Nat
  col : Nat
  endLine : Nat
  severity : String
  kind : String
  text : String
deriving ToJson, FromJson, Inhabited

structure SignOff where
  hash : String
  /-- `approved` or `flagged`. -/
  status : String
  reviewer : String
  date : String
  note : String
deriving ToJson, FromJson, Inhabited

/-- A declaration's mathematics: from LeanTeX, a theorem's statement or a
definition's equations as LaTeX; and, when `--paper` names a paper that links to
the declaration, the paper's own statement of it. -/
structure MathItem where
  name : String
  tex : String
  /-- `theorem`, `def`, … -/
  kind : String := ""
  module : String := ""
  line : Nat := 0
  paper : Option Paper.Entry := none
deriving ToJson, FromJson, Inhabited

structure Checkpoint where
  id : String
  title : String
  note : String
  docLine : Nat
  codeStart : Nat
  codeEnd : Nat
  messages : Array Msg
  /-- `pass`, `warn` or `fail`. -/
  result : String
  hash : String
  /-- The last sign-off in the ledger, at any hash. -/
  signoff : Option SignOff
  /-- `signed-off`, `flagged`, `changed` (signed off at another hash) or `open`. -/
  review : String
  /-- The names the checkpoint declares or inspects, as written. -/
  names : Array String := #[]
  /-- Their mathematics, where LeanTeX could render it. -/
  math : Array MathItem := #[]
deriving ToJson, FromJson, Inhabited

structure FileReport where
  module : String
  /-- Path from the repository root. -/
  path : String
  title : String
  intro : String
  imports : Array String
  /-- Every import is from Lean, Std or Mathlib, so the live editor can run the file. -/
  standalone : Bool
  source : String
  checkpoints : Array Checkpoint
  /-- Messages outside every checkpoint. -/
  outside : Array Msg
  /-- `lake lean` failed before elaborating (an import did not build). -/
  buildError : String
  /-- Why there is no mathematics, if there is none (LeanTeX not in the workspace, …). -/
  mathNote : String := ""
deriving ToJson, FromJson, Inhabited

structure Report where
  name : String
  repo : String
  rev : String
  generated : String
  artifact : String
  files : Array FileReport
  /-- The papers' `\newcommand`s, for KaTeX: `\name` ↦ body. -/
  macros : Array (String × String) := #[]
deriving ToJson, FromJson, Inhabited

/-- `owner/name` from a GitHub remote URL (https, ssh or a proxy that keeps the path). -/
def repoOfRemote (url : String) : String :=
  let url := url.trimAscii.toString
  let url := if url.endsWith ".git" then (url.dropEnd 4).toString else url
  let parts := (url.replace ":" "/").splitOn "/" |>.filter (!·.isEmpty)
  match parts.reverse with
  | name :: owner :: _ => s!"{owner}/{name}"
  | _ => ""

def hexHash (s : String) : String :=
  let h := hash s
  let digits := Nat.toDigits 16 h.toNat
  String.ofList (List.replicate (16 - digits.length) '0' ++ digits)

def parseMsg (j : Json) : Option Msg := do
  let pos ← (j.getObjVal? "pos").toOption
  let line ← (pos.getObjValAs? Nat "line").toOption
  let col := (pos.getObjValAs? Nat "column").toOption.getD 0
  let endLine := ((j.getObjVal? "endPos").toOption.bind fun p => (p.getObjValAs? Nat "line").toOption).getD line
  let severity := (j.getObjValAs? String "severity").toOption.getD "information"
  let kind := (j.getObjValAs? String "kind").toOption.getD ""
  let caption := (j.getObjValAs? String "caption").toOption.getD ""
  let data := (j.getObjValAs? String "data").toOption.getD ""
  let text := if caption.isEmpty then data else s!"{caption}:\n{data}"
  pure { line, col, endLine, severity, kind, text }

def resultOf (ms : Array Msg) : String :=
  if ms.any (·.severity == "error") then "fail"
  else if ms.any (·.severity == "warning") then "warn"
  else "pass"

def reviewOf (hash : String) : Option SignOff → String
  | none => "open"
  | some s => if s.hash != hash then "changed" else if s.status == "approved" then "signed-off" else "flagged"

/-- Build a file's report from its source and `lean --json` messages. -/
def fileReport (module path source : String) (msgs : Array Msg)
    (ledger : String → Option SignOff) (buildError : String := "") : FileReport := Id.run do
  let lines := (source.splitOn "\n").toArray
  let (rs, intro) := regions lines
  let mut cps : Array Checkpoint := #[]
  for r in rs do
    let inside := msgs.filter fun m => r.docLine ≤ m.line && m.line ≤ max r.codeEnd r.docLine
    let code := "\n".intercalate ((lines.extract (r.codeStart - 1) r.codeEnd).toList)
    let h := hexHash (r.title ++ "\n" ++ code ++ "\n" ++ "\n".intercalate (inside.toList.map fun m => m.severity ++ ":" ++ m.text))
    let so := ledger s!"{module}#{r.id}"
    cps := cps.push {
      id := r.id, title := r.title, note := r.note, docLine := r.docLine
      codeStart := r.codeStart, codeEnd := r.codeEnd, messages := inside
      names := mentionedNames (lines.extract (r.codeStart - 1) r.codeEnd)
      result := if buildError.isEmpty then resultOf inside else "fail", hash := h, signoff := so, review := reviewOf h so }
  let outside := msgs.filter fun m => !rs.any fun r => r.docLine ≤ m.line && m.line ≤ max r.codeEnd r.docLine
  let imps := imports lines
  let core := ["Init", "Std", "Lean", "Lake", "Mathlib", "Batteries", "Aesop", "Qq", "Plausible"]
  let standalone := imps.all fun i => core.contains ((i.splitOn ".").headD "")
  let (title, introText) := intro.getD (module, "")
  return { module, path, title, intro := introText, imports := imps, standalone, source
           checkpoints := cps, outside, buildError }

/-- Overall: `fail` if a file did not build or any checkpoint or stray message is an error. -/
def Report.result (r : Report) : String :=
  if r.files.any (fun f => !f.buildError.isEmpty || f.outside.any (·.severity == "error")) then "fail"
  else resultOf (r.files.flatMap fun f => f.checkpoints.flatMap (·.messages) ++ f.outside)

end LeanCheckpoint
