import Holes.Walk
open Lean Elab

/-!
# The judge

An answer is accepted when all of these hold:

1. The declaration with the answer in its hole parses as exactly one command of
   the same kind, with nothing left over.
2. The answer has no syntax that runs programs while Lean checks it.
3. Lean elaborates it without an error, from the state just before the theorem,
   so neither the theorem nor anything later exists to lean on.
4. The theorem it makes has the original's statement, compared as terms.
5. The kernel accepts every constant it added, checked again from that same
   state. This does not rely on what the elaborator did.
6. The proof rests on no axiom beyond Lean's three standard ones, which also
   rules out `sorry` and `native_decide`.
-/

namespace Holes

def standardAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- Syntax that runs a program at elaboration time, or reads files. -/
def forbiddenKinds : List Name :=
  [``Lean.Parser.Tactic.runTac, ``Lean.byElab, ``Parser.Term.unsafe, ``Lean.includeStr]

partial def forbidden? (stx : Syntax) : Option Name :=
  if forbiddenKinds.contains stx.getKind then some stx.getKind
  else stx.getArgs.findSome? forbidden?

/-- The axioms an imported constant rests on, as its own module recorded them when it was built. -/
def recordedAxioms (elab_ : Environment) (n : Name) : Array Name :=
  let _ : MonadEnv (StateM Environment) := { getEnv := get, modifyEnv := modify }
  ((collectAxioms n : StateM Environment (Array Name)).run elab_).1

/-- The first axiom beyond the standard three that a constant rests on.
`clean` remembers constants found to rest on none.

A file that starts with `module` sees an imported theorem without its proof, and the kernel is
then told of it as an axiom. For those the record of the module it comes from is used. An axiom
is in its own record, so one that somebody declared is still refused. -/
partial def badAxiom? (elab_ : Environment) (env : Kernel.Environment) (n : Name) : StateM NameSet (Option Name) := do
  if (← get).contains n then return none
  modify (·.insert n)
  let some c := env.find? n | return some n
  if c matches .axiomInfo _ then
    unless standardAxioms.contains n do
      if (elab_.getModuleIdxFor? n).isNone then return some n
      if let some a := (recordedAxioms elab_ n).find? (!standardAxioms.contains ·) then return some a
      return none
  for m in c.getUsedConstantsAsSet do
    if let some a ← badAxiom? elab_ env m then return some a
  return none

/-- What the judge knows about a theorem before it sees any answer. -/
structure Target where
  file : File
  snap : Snap
  kind : SyntaxNodeKind
  name : Name
  type : Expr
  levels : List Name

def firstLine (s : String) : String := ((s.splitOn "\n").headD "").take 160 |>.toString

/-- Judges one filled-in declaration. `clean` carries over between answers to
one theorem, for constants from before the theorem only. -/
def Target.judge (t : Target) (cmdStart : Nat) (filled : String) (wallMs : Nat) (clean : IO.Ref NameSet) :
    IO (Except (String × String) Unit) := do
  let src := slice t.file.src 0 cmdStart ++ filled ++ "\n"
  let ictx := Parser.mkInputContext src t.file.path.toString
  let (stx, next, msgs) := t.snap.parse ictx
  if let some m := msgs.toList.find? (·.severity matches .error) then
    return .error ("does not parse", firstLine (← m.data.toString))
  if stx.getKind != t.kind || (theoremIn? stx).isNone then return .error ("changes the command", toString stx.getKind)
  if next.pos.byteIdx < src.utf8ByteSize then
    return .error ("text after the proof", firstLine (slice src next.pos.byteIdx src.utf8ByteSize))
  if let some k := forbidden? stx then return .error ("forbidden syntax", toString k)
  -- Elaborate it, with a limit on the clock beside Lean's own heartbeats.
  let tk ← IO.CancelToken.new
  let finished ← IO.mkRef false
  let deadline := (← IO.monoMsNow) + wallMs
  let _ ← IO.asTask (prio := .dedicated) do
    while !(← finished.get) do
      if (← IO.monoMsNow) ≥ deadline then tk.set; break
      IO.sleep 20
  let after ← (t.snap.elab ictx stx next (cancel := some tk)).toBaseIO
  finished.set true
  if ← tk.isSet then return .error ("too slow", s!"over {wallMs} ms")
  let after ← IO.ofExcept after
  if let some e ← after.error? then return .error ("error", firstLine e)
  -- The kernel again, from before the theorem.
  let env0 := t.snap.cmd.env
  let news := newConstants env0 after.cmd.env
  let env ← try env0.toKernelEnv.replay news catch e => return .error ("kernel rejects it", firstLine e.toString)
  let some (.thmInfo c) := env.find? t.name | return .error ("theorem missing", toString t.name)
  if c.type != t.type || c.levelParams != t.levels then return .error ("changes the statement", "")
  let (bad?, seen) := (badAxiom? env0 env t.name).run (← clean.get)
  if let some a := bad? then
    return .error (if a == ``sorryAx then ("sorry", "") else ("new axiom", toString a))
  clean.set (news.fold (fun s n _ => s.erase n) seen)
  return .ok ()

/-- Judges a batch for one file. The jobs must be sorted by `cmdStart`. `emit` is
told when a job starts and what its verdict is. -/
def judgeFile (path : System.FilePath) (module : Name) (jobs : Array (Nat × Problem × Answer)) (wallMs : Nat)
    (starts : Nat → IO Unit) (emit : Nat → Verdict → IO Unit) : IO Unit := do
  let f ← File.read path
  let h := hashText f.src
  let verdict (a : Answer) (r : Except (String × String) Unit) (ms : Nat) : Verdict := match r with
    | .ok () => { id := a.id, by_ := a.by_, ok := true, why := "accepted", ms }
    | .error (why, detail) => { id := a.id, by_ := a.by_, ok := false, why, detail, ms }
  let (stale, jobs) := jobs.partition (·.2.1.fileHash != h)
  for (i, _, a) in stale do emit i (verdict a (.error ("the file has changed", path.toString)) 0)
  if jobs.isEmpty then return
  let left ← IO.mkRef jobs
  let s ← f.header module
  f.walk (stopAt := (jobs.back?.map (·.2.1.cmdStart + 1)).getD 0) s fun s stx decl next => do
    let some r := stx.getRange? | return none
    let (mine, rest) := (← left.get).partition (·.2.1.cmdStart == r.start.byteIdx)
    if mine.isEmpty then return none
    left.set rest
    let after ← s.elab f.ictx stx next
    let some name := theoremName? decl s.cmd.scopes.head!.currNamespace after.cmd.env
      | for (i, _, a) in mine do emit i (verdict a (.error ("theorem missing", "")) 0)
        return some after
    let some c := after.cmd.env.find? name | return some after
    let t : Target := { file := f, snap := s, kind := stx.getKind, name, type := c.type, levels := c.levelParams }
    let clean ← IO.mkRef ({} : NameSet)
    for (i, p, a) in mine do
      starts i
      let t0 ← IO.monoMsNow
      let r ← try t.judge p.cmdStart (p.fill f.src a.answer) wallMs clean
        catch e => pure (.error ("error", firstLine e.toString))
      emit i (verdict a r ((← IO.monoMsNow) - t0))
    return some after
  for (i, _, a) in ← left.get do emit i (verdict a (.error ("theorem missing", "")) 0)

end Holes
