import Holes.Basic
open Lean Elab

/-!
# Walking a file, one command at a time

The state just before a theorem holds what its author had: the imports and what
came earlier in the file. Both the cutter and the judge work from that state, so
the theorem itself and everything after it are simply not there.
-/

namespace Holes

/-- The state before a command. -/
structure Snap where
  cmd : Command.State
  parser : Parser.ModuleParserState

structure File where
  path : System.FilePath
  src : String
  ictx : Parser.InputContext

def File.read (path : System.FilePath) : IO File := do
  let src ← IO.FS.readFile path
  return { path, src, ictx := Parser.mkInputContext src path.toString }

/-- No parallel elaboration (so a command is finished when it returns), and no linters. -/
def baseOptions : Options :=
  (({} : Options).setBool `Elab.async false).setBool `linter.all false

/-- The options with which a package's own lakefile builds it, and that change what Lean accepts or
prints. Without them some of its files fail, and every proof after the failure rests on a `sorry`. -/
def packageOptions (module : Name) : Options :=
  match module.getRoot with
  | `Mathlib => ((baseOptions.setBool `pp.unicode.fun true).setBool `autoImplicit false).set `maxSynthPendingDepth (3 : Nat)
  | _ => baseOptions

def File.header (f : File) (module : Name) : IO Snap := do
  let (header, parser, msgs) ← Parser.parseHeader f.ictx
  let options := packageOptions module
  let (env, msgs) ← processHeader header options msgs f.ictx (mainModule := module)
  if msgs.hasErrors then
    throw <| IO.userError s!"{f.path}: {← msgs.toList.mapM (·.toString)}"
  return { cmd := Command.mkState env {} options, parser }

/-- Parses the next command. -/
def Snap.parse (s : Snap) (ictx : Parser.InputContext) : Syntax × Parser.ModuleParserState × MessageLog :=
  let scope := s.cmd.scopes.head!
  Parser.parseCommand ictx
    { env := s.cmd.env, options := scope.opts, currNamespace := scope.currNamespace, openDecls := scope.openDecls }
    s.parser {}

/-- Runs a command. The messages in the result are this command's alone. -/
def Snap.elab (s : Snap) (ictx : Parser.InputContext) (stx : Syntax) (next : Parser.ModuleParserState)
    (info : Bool := false) (cancel : Option IO.CancelToken := none) : IO Snap := do
  let ctx : Command.Context := {
    cmdPos := s.parser.pos, fileName := ictx.fileName, fileMap := ictx.fileMap, snap? := none, cancelTk? := cancel }
  let st := { s.cmd with messages := {}, infoState := { enabled := info } }
  match ← EIO.toIO' ((Command.elabCommandTopLevel stx ctx).run st) with
  | .ok ((), cmd) => return { cmd, parser := next }
  | .error e => throw <| IO.userError s!"internal error: {← e.toMessageData.toString}"

/-- The theorem in a command, under `open … in` and the like: its whole
`declaration` node. Mutual blocks are left alone. -/
partial def theoremIn? (stx : Syntax) : Option Syntax :=
  if stx.isOfKind ``Parser.Command.declaration then
    if stx[1].isOfKind ``Parser.Command.theorem then some stx else none
  else if stx.isOfKind ``Parser.Command.in then theoremIn? stx[2]
  else none

/-- Commands that only print or test. Skipping them changes nothing later in the file. -/
def isQuiet (stx : Syntax) : Bool :=
  (stx.getKind.toString.splitOn "Command.").getLast! ∈
    ["eval", "evalBang", "check", "print", "printAxioms", "check_failure", "reduce", "printEqns", "printSig"] ||
  stx.isOfKind ``Lean.guardMsgsCmd || stx.isOfKind ``Parser.Command.guardCmd ||
  stx.isOfKind ``Parser.Command.guardExprCmd

/-- The constants a command added. -/
def newConstants (before after : Environment) : Std.HashMap Name ConstantInfo :=
  after.toKernelEnv.constants.foldStage2 (s := {}) fun m n c =>
    if before.toKernelEnv.constants.map₂.contains n then m else m.insert n c

/-- The theorem's full name: the new theorem that ends as its `declId` does. -/
def theoremName? (decl : Syntax) (ns : Name) (env : Environment) : Option Name :=
  let id := decl[1][1][0].getId
  let full := if (`_root_).isPrefixOf id then id.replacePrefix `_root_ .anonymous else ns ++ id
  [full, mkPrivateName env full].find? fun n => (env.find? n).any (· matches .thmInfo _)

/-- The first error among a command's messages. -/
def Snap.error? (s : Snap) : IO (Option String) := do
  for m in s.cmd.messages.toList do
    if m.severity matches .error then return some (← m.data.toString)
  return none

/-- Goes through the file, calling `visit` on each theorem with the state before
it. `visit` also says what the state after it is, or leaves that to `walk`. `broken` is told of any
other command that fails: what comes after it in the file may rest on a `sorry`. -/
partial def File.walk (f : File) (s : Snap) (visit : Snap → Syntax → Syntax → Parser.ModuleParserState → IO (Option Snap))
    (stopAt : Nat := f.src.utf8ByteSize) (broken : String → IO Unit := fun _ => pure ()) : IO Unit := do
  if s.parser.pos.byteIdx ≥ stopAt then return
  let (stx, next, _) := s.parse f.ictx
  if Parser.isTerminalCommand stx then return
  let after? ← match theoremIn? stx with
    | some d => visit s stx d next
    | none => if isQuiet stx then pure (some { s with parser := next }) else pure none
  f.walk (← match after? with
    | some a => pure a
    | none =>
      let after ← s.elab f.ictx stx next
      if let some e ← after.error? then
        broken s!"{f.path}:{(f.ictx.fileMap.toPosition s.parser.pos).line}: {e.takeWhile (· != '\n')}"
      pure after) visit stopAt broken

end Holes
