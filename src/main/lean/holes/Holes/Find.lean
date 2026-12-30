import Holes.Cut
import Ele.Keywords
open Lean Elab
open Ele (Keywords Nearest.search)

/-!
# Finding what a hole may need, in the whole code base

A solver that sees only the end of one file does not know what the rest of the code
offers. For each hole this finds two things:

* the definitions behind the names in its goal, looked up by name;
* the theorems whose statements share the most names with the goal, by keyword search
  (`Ele.Keywords`), where the words are the constants Lean resolved, not pieces of text.

Both come from the state just before the theorem, the one the judge uses. So nothing
found is the theorem itself, a later one, or in a module that this file does not import.
Lean's own library is left out: of the theorems of it that a proof uses, this search
finds few, and a model has seen them already.
-/

namespace Holes

structure Found where
  name : String
  module : String
  /-- Where it starts, in bytes, if it is earlier in the hole's own file. -/
  start : Option Nat := none
  text : String
  deriving ToJson, FromJson, Inhabited

/-- What was found for a problem, best first. -/
structure Finds where
  id : String
  definitions : Array Found
  theorems : Array Found
  /-- The packages' theorems that the removed proof names: what a perfect search would
  find. For measuring the search, and what a solver could gain from a better one. -/
  used : Array Found
  deriving ToJson, FromJson, Inhabited

/-- Where a module's source is, among the packages beside each other in `root`. -/
def sourceOf? (root : System.FilePath) (module : Name) : IO (Option System.FilePath) := do
  let file := "/".intercalate (module.components.map toString) ++ ".lean"
  for d in ← root.readDir do
    let p := d.path / file
    if ← p.pathExists then return some p
  return none

/-- What the conclusion of a statement talks about. -/
partial def conclusion : Expr → Expr
  | .forallE _ _ b _ => conclusion b
  | .mdata _ e => conclusion e
  | e => e

/-- The constants in the goal at a hole, and those in its hypotheses. -/
def goalConstants (trees : PersistentArray InfoTree) (p : Problem) (statement : Expr) : IO (Array Name × Array Name) := do
  let some (ctx, ti) := goalInfo? trees p.start | return ((conclusion statement).getUsedConstants, statement.getUsedConstants)
  ctx.runMetaM {} do
    let some g := ti.goalsBefore.head? | return (#[], #[])
    g.withContext do
      let target := (← instantiateMVars (← g.getType)).getUsedConstants
      let mut hyps := #[]
      for d in ← getLCtx do
        unless d.isImplementationDetail do hyps := hyps ++ (← instantiateMVars d.type).getUsedConstants
      return (target, hyps)

/-- Files read so far, by module: a miss is remembered too. -/
abbrev Sources := IO.Ref (Std.HashMap Name (Option (String × FileMap)))

structure Finder where
  root : System.FilePath
  file : File
  module : Name
  /-- The modules of the packages: those with a source in `root`. -/
  sources : Sources

def Finder.source? (f : Finder) (m : Name) : IO (Option (String × FileMap)) := do
  if m == f.module then return some (f.file.src, f.file.ictx.fileMap)
  if let some r := (← f.sources.get)[m]? then return r
  let r ← if (`Init :: `Std :: `Lean :: []).contains m.getRoot then pure none else
    match ← sourceOf? f.root m with
    | some p => let s ← IO.FS.readFile p; pure (some (s, s.toFileMap))
    | none => pure none
  f.sources.modify (·.insert m r)
  return r

def moduleOf (env : Environment) (self n : Name) : Name :=
  match env.getModuleIdxFor? n with
  | some i => env.header.moduleNames[i]!
  | none => self

/-- The bytes of a declaration in its file, if someone wrote it there. -/
def Finder.range? (f : Finder) (env : Environment) (n : Name) : IO (Option (Name × String × Nat × Nat)) := do
  let m := moduleOf env f.module n
  let some (src, map) ← f.source? m | return none
  let some r := declRangeExt.find? env n | return none
  return some (m, src, (map.ofPosition r.range.pos).byteIdx, (map.ofPosition r.range.endPos).byteIdx)

/-- Text without the comment before it. -/
def dropDoc (s : String) : String :=
  if s.startsWith "/--" then ("-/".intercalate ((s.splitOn "-/").drop 1)).trimAsciiStart.toString else s

/-- The part of a theorem's text before its proof: up to the first `:=`, or line that
starts with `|`, outside brackets. -/
def statementOf (s : String) : String := Id.run do
  let mut depth := 0
  let mut out := ""
  let mut lineStart := true
  let mut prev := ' '
  for c in s.toList do
    if "([{⟨".contains c then depth := depth + 1
    else if ")]}⟩".contains c then depth := depth - 1
    else if depth == 0 && (c == '=' && prev == ':') then return (out.dropEnd 1).trimAsciiEnd.toString
    else if depth == 0 && c == '|' && lineStart then return out.trimAsciiEnd.toString
    if c == '\n' then lineStart := true else if c != ' ' then lineStart := false
    out := out.push c
    prev := c
  return out.trimAsciiEnd.toString

/-- The declaration a name comes with: the type of a constructor or a field, else itself. -/
def home (env : Environment) (n : Name) : Name :=
  match env.find? n with
  | some (.ctorInfo c) => c.induct
  | _ => if (env.getProjectionFnInfo? n).isSome then n.getPrefix else n

/-- The definitions behind some names, as written, at most `chars` characters of each. -/
def Finder.definitions (f : Finder) (s : Snap) (names : Array Name) (chars : Nat) : IO (Array Found) := do
  let env := s.cmd.env
  let mut out := #[]
  let mut seen : NameSet := {}
  for n in names do
    let n := home env n
    if seen.contains n then continue
    seen := seen.insert n
    let some c := env.find? n | continue
    unless c matches .defnInfo _ | .inductInfo _ | .opaqueInfo _ do continue
    if (privateToUserName n).isInternalDetail || Meta.isInstanceCore env n then continue
    let some (m, src, a, b) ← f.range? env n | continue
    let text := dropDoc (slice src a b)
    let text := if text.length > chars then (text.take chars).toString ++ " …" else text
    out := out.push { name := (privateToUserName n).toString, module := m.toString, text
                      start := if m == f.module then some a else none }
  return out

/-- A theorem as it was stated, under its full name. A field of a structure is printed by
Lean instead, since what is written there is not a whole statement. -/
def Finder.theorem? (f : Finder) (s : Snap) (n : Name) : IO (Option Found) := do
  let env := s.cmd.env
  let some (m, src, a, b) ← f.range? env n | return none
  let full := (privateToUserName n).toString
  let text ← if (env.getProjectionFnInfo? n).isSome then
      let ctx : Core.Context := {
        fileName := f.file.path.toString, fileMap := f.file.ictx.fileMap, options := s.cmd.scopes.head!.opts }
      let (sig, _) ← (Meta.MetaM.run' (PrettyPrinter.ppSignature n)).toIO ctx { env }
      pure s!"theorem {sig.fmt}"
    else
      -- The name as written may lack its namespace.
      let text := statementOf (dropDoc (slice src a b))
      match text.splitOn "theorem " with
      | _ :: r :: rs =>
        let rest := "theorem ".intercalate (r :: rs)
        pure s!"theorem {full}{rest.dropWhile fun (c : Char) => !(c.isWhitespace || "({[:".contains c)}"
      | _ => pure s!"theorem {full} : {text}"
  return some { name := full, module := m.toString, text, start := if m == f.module then some a else none }

/-- Whether a constant is a theorem that a proof here can name, and that someone wrote. -/
def Finder.isUsable (f : Finder) (env : Environment) (n : Name) (c : ConstantInfo) : IO Bool := do
  unless c matches .thmInfo _ do return false
  if (privateToUserName n).isInternalDetail then return false
  if isPrivateName n && (env.getModuleIdxFor? n).isSome then return false
  return (← f.range? env n).isSome

def constantWords (e : Expr) : List String := e.getUsedConstants.toList.map toString

/-- The theorems nearest to a goal. A name in a hypothesis counts for less than one in
the goal itself: 0.3, chosen on training problems. -/
def nearest (k : Keywords) (names : Array Name) (target hyps : Array Name) (n : Nat) : Array Name :=
  let words (ns : Array Name) := ns.toList.map toString
  let t := words target
  let question := k.ask t ++ (k.ask ((words hyps).filter (!t.contains ·))).map fun (w, x) => (w, 0.3 * x)
  (Nearest.search n k.count (k.score question)).toArray.filterMap fun h =>
    if h.score > 0 then names[h.id]? else none

/-- What to show for each problem of one file. -/
def findFile (root path : System.FilePath) (module : Name) (problems : Array Problem) (n chars : Nat)
    (emit : Finds → IO Unit) : IO Unit := do
  let file ← File.read path
  if let some p := problems.find? (·.fileHash != hashText file.src) then
    throw <| IO.userError s!"{path} has changed since {p.id} was cut"
  let f : Finder := { root, file, module, sources := ← IO.mkRef {} }
  let s ← file.header module
  -- The theorems of the imported modules, once.
  let mut names : Array Name := #[]
  let mut known : Keywords := {}
  for (c, i) in s.cmd.env.constants.map₁.toList do
    if ← f.isUsable s.cmd.env c i then
      names := names.push c
      known := known.push (constantWords i.type)
  let (theirNames, theirs) := (names, known)
  let last := problems.foldl (fun m p => max m (p.cmdStart + 1)) 0
  file.walk (stopAt := last) s fun s stx decl next => do
    let some r := stx.getRange? | return none
    let mine := problems.filter (·.cmdStart == r.start.byteIdx)
    if mine.isEmpty then return none
    let after ← s.elab file.ictx stx next (info := true)
    let some name := theoremName? decl s.cmd.scopes.head!.currNamespace after.cmd.env
      | throw <| IO.userError s!"{module}: no theorem at {r.start.byteIdx}"
    let some c := after.cmd.env.find? name | return some after
    -- And those before this one in the file, by name so that two runs agree.
    let env := s.cmd.env
    let here ← (env.constants.foldStage2 (s := #[]) fun a c i => a.push (c, i)).filterM fun (c, i) => f.isUsable env c i
    let here := here.qsort fun a b => a.1.toString < b.1.toString
    let names := theirNames ++ here.map (·.1)
    let known := here.foldl (fun k (_, i) => k.push (constantWords i.type)) theirs
    for p in mine do
      let (target, hyps) ← goalConstants after.cmd.infoState.trees p c.type
      let theorems ← (nearest known names target hyps n).filterMapM (f.theorem? s)
      let used ← (names.filter fun t => p.lemmas.contains (privateToUserName t).toString).filterMapM (f.theorem? s)
      emit { id := p.id, definitions := ← f.definitions s (target ++ hyps) chars, theorems, used }
    return some { after with cmd := { after.cmd with infoState := {}, messages := {} } }

end Holes
