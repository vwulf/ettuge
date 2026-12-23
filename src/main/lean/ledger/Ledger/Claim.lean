import Lean.Data.Json

/-! What the ledger records: claims, and what stands behind them. -/

open Lean

namespace Ledger

/-- What stands behind a claim. -/
inductive Evidence where
  /-- A theorem, or a definition or instance that is the evidence itself. `native`
  says why it also trusts compiled code. -/
  | proof (name module : String) (native : Option String)
  /-- An executable that a workflow runs. -/
  | exe (package name : String)
  /-- A step of a workflow; `""` for the whole workflow. -/
  | step (workflow name : String)
  /-- A file of examples that the build evaluates. -/
  | guard (file : String)
  deriving ToJson, FromJson, Inhabited, Repr, BEq

inductive Mark where
  | proved | tested | argued | trusted | «open»
  deriving ToJson, FromJson, Inhabited, Repr, BEq

structure Claim where
  /-- The area, or the paper. -/
  place : String
  /-- `Theorem 4.2` in a paper; none in an area. -/
  number : Option String := none
  text : String
  mark : Mark
  evidence : Array Evidence := #[]
  /-- For a claim with no evidence, or to say more. -/
  note : String := ""
  deriving ToJson, FromJson, Inhabited, Repr

end Ledger
