import Ledger

/-!
Write the claims of a compiled ledger file as JSON, one on each line. From the
package's directory:

    lake env lean --run ../ledger/Export.lean EleLedger > ../ledger/exported/EleLedger.json
-/

open Lean Ledger

unsafe def main (args : List String) : IO UInt32 := do
  let [m] := args | throw (IO.userError "which module?")
  initSearchPath (← findSysroot)
  enableInitializersExecution
  let env ← importModules #[{ module := m.toName }] {} (loadExts := true)
  let cs := claimsOf env m.toName
  if cs.isEmpty then throw (IO.userError s!"{m} makes no claims")
  IO.println ("[" ++ ",\n".intercalate (cs.toList.map fun c => (toJson c).compress) ++ "]")
  return 0
