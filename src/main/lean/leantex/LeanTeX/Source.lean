import Lean

/-!
# `#source`: a declaration as it was written (not part of upstream LeanTeX)

Opt-in: `import LeanTeX.Source`. Meant to sit next to `#math`, so a page can
show a function both as Lean and as mathematics.

`#source c` prints the source text of `c`, read from its file using the
declaration ranges Lean records. `#print` is no substitute: for a recursive
definition it prints the compiled form (`Nat.brecOn …`), not what was written.

The file is the current one if `c` is declared here; otherwise it is found
from the module's `.olean` on Lean's search path: the package's own sources, or
the toolchain's (`Init`, `Std`, `Lean`) for core library names.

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

/-- The `.lean` file of module `mod`. Found from its `.olean` on Lean's search
path, which works the same in `lake build` and in Verso's page rendering:

* in a Lake package, `.oleans` are in `<root>/.lake/build/lib/lean/` and the
  sources in `<root>/`;
* in the toolchain, `.oleans` are in `<sysroot>/lib/lean/` and the sources in
  `<sysroot>/src/lean/`. -/
def sourceFile? (mod : Name) : IO (Option System.FilePath) := do
  let rel : System.FilePath := (System.mkFilePath (mod.components.map toString)).addExtension "lean"
  let olean? ← try pure (some (← findOLean mod)) catch _ => pure none
  let some olean := olean? | return none
  -- the directory the module path is relative to
  let up (p : System.FilePath) (k : Nat) : System.FilePath :=
    (List.range k).foldl (fun (q : System.FilePath) _ => q.parent.getD q) p
  let libDir := up olean mod.components.length
  let candidates := [up libDir 4 / rel, up libDir 2 / "src" / "lean" / rel, libDir / rel]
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
      let some path ← (sourceFile? mod : IO _)
        | throwErrorAt id m!"could not find the source file of module '{mod}'"
      pure (← IO.FS.readFile path, mod.toString)
  let ls := dropDocComment (linesBetween src ranges.range.pos.line ranges.range.endPos.line)
  logInfoAt tk m!"-- {file}\n{"\n".intercalate ls}"

end LeanTeX.Source
