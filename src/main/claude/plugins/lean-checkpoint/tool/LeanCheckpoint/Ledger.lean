import LeanCheckpoint.Report

/-!
# The sign-off ledger

`checkpoints.signoff.json`, beside the package's lakefile and committed with it:

```json
{ "artifacts": { "<work name>": "<review page slug>" },
  "signoffs":  { "<Module>#<checkpoint id>": { "hash": …, "status": "approved", … } } }
```

A sign-off names the hash it was given at, so a checkpoint whose code or output
changes afterwards shows as `changed` until someone reviews it again.
-/

namespace LeanCheckpoint
open Lean

structure Ledger where
  artifacts : Std.HashMap String String := {}
  signoffs : Std.HashMap String SignOff := {}

def ledgerFile (pkgDir : System.FilePath) : System.FilePath := pkgDir / "checkpoints.signoff.json"

def Ledger.load (pkgDir : System.FilePath) : IO Ledger := do
  let f := ledgerFile pkgDir
  unless ← f.pathExists do return {}
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile f))
  let mut l : Ledger := {}
  if let .ok (.obj kvs) := j.getObjVal? "artifacts" then
    for ⟨k, v⟩ in kvs.toArray do
      if let .ok s := v.getStr? then l := { l with artifacts := l.artifacts.insert k s }
  if let .ok (.obj kvs) := j.getObjVal? "signoffs" then
    for ⟨k, v⟩ in kvs.toArray do
      if let .ok s := fromJson? (α := SignOff) v then l := { l with signoffs := l.signoffs.insert k s }
  return l

/-- Sorted keys, so the file diffs cleanly. -/
def Ledger.save (l : Ledger) (pkgDir : System.FilePath) : IO Unit := do
  let arts := l.artifacts.toArray.qsort (·.1 < ·.1) |>.map fun (k, v) => (k, Json.str v)
  let sos := l.signoffs.toArray.qsort (·.1 < ·.1) |>.map fun (k, v) => (k, toJson v)
  let j := Json.mkObj [("artifacts", Json.mkObj arts.toList), ("signoffs", Json.mkObj sos.toList)]
  IO.FS.writeFile (ledgerFile pkgDir) (j.pretty ++ "\n")

end LeanCheckpoint
