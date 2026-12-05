import Lean

/-!
# `#source`: a declaration as it was written (not part of upstream LeanTeX)

Opt-in: `import LeanTeX.Source`. Meant to sit next to `#math`, so a page can
show a function both as Lean and as mathematics.

`#source c` prints the source text of `c`, read from its file using the
declaration ranges Lean records. `#print` is no substitute: for a recursive
definition it prints the compiled form (`Nat.brecOn …`), not what was written.

The file is looked up, in order:

* in the current module, if `c` is declared here;
* in the current package, next to the module being elaborated;
* in the toolchain's own sources (`Init`, `Std`, `Lean`), for core library names.

Leading comments are left out (the page usually says the same in prose).
-/

open Lean Elab Command

namespace LeanTeX.Source

/-- The lines `first … last` (1-based, inclusive) of `src`. -/
def linesBetween (src : String) (first last : Nat) : List String :=
  ((src.splitOn "\n").drop (first - 1)).take (last + 1 - first)

/-- Does `l`, ignoring leading whitespace, start with `p`? -/
def startsTrimmed (l p : String) : Bool :=
  p.toList.isPrefixOf (l.toList.dropWhile Char.isWhitespace)

/-- Does `l`, ignoring trailing whitespace, end with `p`? -/
def endsTrimmed (l p : String) : Bool :=
  p.toList.reverse.isPrefixOf (l.toList.reverse.dropWhile Char.isWhitespace)

/-- Drop leading comments: doc comments, block comments and `--` lines. -/
partial def dropDocComment (ls : List String) : List String :=
  match ls with
  | l :: rest =>
    if startsTrimmed l "/-" then
      match ls.findIdx? (endsTrimmed · "-/") with
      | some i => dropDocComment (ls.drop (i + 1))
      | none => ls
    else if startsTrimmed l "--" then dropDocComment rest
    else ls
  | [] => []

/-- The `.lean` file of module `mod`, if one of the known places has it. -/
def sourceFile? (mod : Name) : CommandElabM (Option System.FilePath) := do
  let rel : System.FilePath := (System.mkFilePath (mod.components.map toString)).addExtension "lean"
  -- the package root: the current file's path minus the current module's path
  let here : System.FilePath := ← getFileName
  let depth := (← getMainModule).components.length
  let root := (List.range depth).foldl (fun (p : System.FilePath) _ => p.parent.getD p) here
  let candidates := [root / rel]
  let candidates ← try
      let sysroot ← Lean.findSysroot
      pure (candidates ++ [sysroot / "src" / "lean" / rel])
    catch _ => pure candidates
  for p in candidates do
    if ← p.pathExists then return some p
  return none

/-- `#source c` prints the source text of `c`, as written. -/
elab tk:"#source " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let some ranges ← liftCoreM <| findDeclarationRanges? c
    | throwErrorAt id m!"no source position recorded for '{c}'"
  let env ← getEnv
  let (src, file) ← match env.getModuleIdxFor? c with
    | none => pure ((← getFileMap).source, (← getMainModule).toString)
    | some idx =>
      let mod := env.header.moduleNames[idx.toNat]!
      let some path ← sourceFile? mod
        | throwErrorAt id m!"could not find the source file of module '{mod}'"
      pure (← IO.FS.readFile path, mod.toString)
  let ls := dropDocComment (linesBetween src ranges.range.pos.line ranges.range.endPos.line)
  logInfoAt tk m!"-- {file}\n{"\n".intercalate ls}"

end LeanTeX.Source
