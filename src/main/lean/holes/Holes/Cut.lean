import Holes.Walk
open Lean Elab

/-!
# Cutting problems out of a file

Each theorem gives one whole-proof problem. A proof written with tactics also
gives a problem for the last step of each of its blocks, and one for each nested
block of two steps or more.
-/

namespace Holes

/-- The steps of a block of tactics, if this is one. -/
def blockSteps? (stx : Syntax) : Option (Array Syntax) :=
  if stx.isOfKind ``Parser.Tactic.tacticSeq1Indented then some (stx[0].getSepArgs.filter (!·.isMissing))
  else if stx.isOfKind ``Parser.Tactic.tacticSeqBracketed then some (stx[1].getSepArgs.filter (!·.isMissing))
  else none

/-- Every block of tactics inside, outermost first. -/
partial def blocks (stx : Syntax) : Array (Array Syntax) :=
  let here := (blockSteps? stx).toArray
  stx.getArgs.foldl (fun acc a => acc ++ blocks a) here

def countSteps (stx : Syntax) : Nat := (blocks stx).foldl (· + ·.size) 0

/-- The goals before the tactics starting at a byte: the outermost record there. -/
def goalInfo? (trees : PersistentArray InfoTree) (start : Nat) : Option (ContextInfo × TacticInfo) := do
  let found := trees.foldl (init := (none : Option (ContextInfo × TacticInfo × Nat))) fun acc t =>
    t.foldInfo (init := acc) fun ctx info acc => Id.run do
      let .ofTacticInfo ti := info | return acc
      let some r := ti.stx.getRange? (canonicalOnly := true) | return acc
      if r.start.byteIdx != start || ti.goalsBefore.isEmpty then return acc
      match acc with
      | some (_, _, stop) => if stop ≥ r.stop.byteIdx then return acc else return some (ctx, ti, r.stop.byteIdx)
      | none => return some (ctx, ti, r.stop.byteIdx)
  let (ctx, ti, _) ← found
  return ({ ctx with mctx := ti.mctxBefore }, ti)

/-- Those goals, as Lean prints them. -/
def goalAt (trees : PersistentArray InfoTree) (start : Nat) : IO String := do
  let some (ctx, ti) := goalInfo? trees start | return ""
  ctx.runMetaM {} do
    let gs ← ti.goalsBefore.mapM fun g => return toString (← Meta.ppGoal g)
    return "\n\n".intercalate gs

/-- The theorems named in a range of the source. -/
def lemmasIn (env : Environment) (self : Name) (trees : PersistentArray InfoTree) (start stop : Nat) : Array String :=
  let names := trees.foldl (init := (#[] : Array (Nat × Name))) fun acc t =>
    t.foldInfo (init := acc) fun _ info acc => Id.run do
      let .ofTermInfo ti := info | return acc
      unless ti.stx.isIdent do return acc
      let some r := ti.stx.getRange? (canonicalOnly := true) | return acc
      if r.start.byteIdx < start || r.stop.byteIdx > stop then return acc
      let some n := ti.expr.getAppFn.constName? | return acc
      if n == self then return acc
      unless wasOriginallyTheorem env n do return acc
      return acc.push (r.start.byteIdx, n)
  let sorted := names.qsort (fun a b => a.1 < b.1)
  sorted.foldl (init := #[]) fun acc (_, n) =>
    let s := (privateToUserName n).toString
    if acc.contains s then acc else acc.push s

/-- A piece of source, whose first line starts at column `col`, as an answer
under `exact`, keeping its layout. -/
def underExact (col : Nat) (intro text : String) : String := s!"exact{intro}\n{spaces (col + 1)}" ++
  "\n".intercalate (match text.splitOn "\n" with
    | [] => []
    | l :: ls => l :: ls.map fun l => if l.all Char.isWhitespace then "" else " " ++ l)

structure Where where
  pkg : String
  file : String
  module : Name

/-- The problems of one theorem, from its syntax and the records Lean left. -/
def cutTheorem (w : Where) (f : File) (stx decl : Syntax) (name : Name) (env : Environment)
    (trees : PersistentArray InfoTree) : IO (Array Problem) := do
  let some cr := stx.getRange? | return #[]
  let some dr := decl.getRange? | return #[]
  let val := decl[1][3]
  let some vr := val.getRange? | return #[]
  let col (b : Nat) := (f.ictx.fileMap.toPosition ⟨b⟩).column
  let user := (privateToUserName name).toString
  let mk (cut : Cut) (start stop indent : Nat) (before goal reference : String) (steps : Nat) : Problem := {
    id := s!"{w.pkg}/{w.module}/{user}/{match cut with | .whole => "whole" | .branch => "branch" | .step => "step"}" ++
      (if cut matches .whole then "" else s!"@{start - cr.start.byteIdx}")
    pkg := w.pkg, file := w.file, module := w.module.toString, fileHash := hashText f.src
    split := splitOf w.module.toString, theoremName := user
    cmdStart := cr.start.byteIdx, cmdStop := cr.stop.byteIdx
    cut, level := cut.level, start, stop, before, indent
    statement := (slice f.src dr.start.byteIdx vr.start.byteIdx).trimAsciiEnd.toString
    goal, lemmas := lemmasIn env name trees start stop, steps, reference }
  let mut out := #[]
  -- The whole proof.
  let wind := col dr.start.byteIdx + 2
  let before := s!":= by\n{spaces wind}"
  let (goal, reference) ← do
    let after (b : Nat) := slice f.src b vr.stop.byteIdx
    if val.isOfKind ``Parser.Command.declValSimple then
      let body := val[1]
      let some br := body.getRange? | return #[]
      let term := underExact (col br.start.byteIdx) "" (after br.start.byteIdx)
      if body.isOfKind ``Parser.Term.byTactic then
        let some sr := body[1].getRange? | return #[]
        let c := col sr.start.byteIdx
        let r := (dedentRest? c (slice f.src sr.start.byteIdx sr.stop.byteIdx)).map
          (· ++ slice f.src sr.stop.byteIdx vr.stop.byteIdx)
        pure (← goalAt trees sr.start.byteIdx, r.getD term)
      else pure ("", term)
    else if val.isOfKind ``Parser.Command.whereStructInst then
      let some fr := val[1].getRange? | return #[]
      pure ("", underExact (col fr.start.byteIdx) " {" (after fr.start.byteIdx) ++ " }")
    else pure ("", underExact (col vr.start.byteIdx) " @fun" (after vr.start.byteIdx))
  out := out.push (mk .whole vr.start.byteIdx vr.stop.byteIdx wind before goal reference (countSteps val))
  -- Its blocks.
  let bs := blocks val
  let root := if val.isOfKind ``Parser.Command.declValSimple && val[1].isOfKind ``Parser.Term.byTactic then
    (blocks val[1][1])[0]? else none
  let rootStart := (root.bind (·[0]?)).bind (·.getPos?)
  let mut seen : Std.HashSet Nat := {}
  for steps in bs do
    let some first := steps[0]? | continue
    let some last := steps.back? | continue
    let (some fr, some lr) := (first.getRange? (canonicalOnly := true), last.getRange? (canonicalOnly := true)) | continue
    let isRoot := some fr.start == rootStart
    let hole (cut : Cut) (a b n : Nat) : IO (Option Problem) := do
      let some reference := dedentRest? (col a) (slice f.src a b) | return none
      let goal ← goalAt trees a
      if goal.isEmpty then return none
      return some (mk cut a b (col a) "" goal reference n)
    -- A nested block, whole.
    if !isRoot && steps.size ≥ 2 then
      if let some p ← hole .branch fr.start.byteIdx lr.stop.byteIdx (steps.foldl (· + 1 + countSteps ·) 0) then out := out.push p
    -- The last step, if it has no blocks of its own and is not the whole proof.
    if (blocks last).isEmpty && !(isRoot && steps.size == 1) && !seen.contains lr.start.byteIdx then
      seen := seen.insert lr.start.byteIdx
      if let some p ← hole .step lr.start.byteIdx lr.stop.byteIdx 1 then out := out.push p
  return out

/-- Every problem of a file, in order. A theorem that does not elaborate cleanly
here, or whose proof already has a `sorry`, gives none and is reported. -/
def cutFile (w : Where) (path : System.FilePath) : IO (Array Problem × Array String) := do
  let f ← File.read path
  let out ← IO.mkRef #[]
  let skipped ← IO.mkRef #[]
  let s ← f.header w.module
  f.walk s (broken := fun e => skipped.modify (·.push e)) fun s stx decl next => do
    let after ← s.elab f.ictx stx next (info := true)
    let id := decl[1][1][0].getId
    match ← after.error? with
    | some e => skipped.modify (·.push s!"{w.module} {id}: {e.takeWhile (· != '\n')}")
    | none =>
      match theoremName? decl s.cmd.scopes.head!.currNamespace after.cmd.env with
      | some name =>
        let ps ← cutTheorem w f stx decl name after.cmd.env after.cmd.infoState.trees
        out.modify (· ++ ps)
      | none => skipped.modify (·.push s!"{w.module} {id}: its constant was not found")
    return some { after with cmd := { after.cmd with infoState := {}, messages := {} } }
  return (← out.get, ← skipped.get)

end Holes
