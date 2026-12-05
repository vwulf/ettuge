import LeanTeX.Extra

/-!
# `#math_index`: every declaration of a library, as mathematics (not upstream)

Opt-in: `import LeanTeX.Index`. For the module pages of a companion site.

`#math_index "Pkg" ["Pkg.Skip", …] "math-index.js"` takes every theorem and
definition declared in a module under `Pkg` (except the skipped modules and
their submodules), if its rendering is not too long,
renders it with `LeanTeX.Extra.mathOf`, and writes

    window.LEAN_MATH = {"Pkg.Mod.name": ["Pkg.Mod", "<latex>"], …};

`leantex.js` then typesets each entry under its declaration on that module's
page. The proof modules themselves import nothing for this: the index is built
by a separate script, run after the build.
-/

open Lean Elab Command Meta

namespace LeanTeX.Index

/-- Types of metaprograms: parsers, macros, elaborators, delaborators. These are
programs about Lean's syntax, not mathematics, so the index leaves them out. -/
def metaTypes : List Name :=
  [``Lean.ParserDescr, ``Lean.TrailingParserDescr, ``Lean.Parser.Parser,
   ``Lean.Parser.TrailingParser, ``Lean.Macro, ``Lean.Elab.Command.CommandElab,
   ``Lean.Elab.Term.TermElab, ``Lean.Elab.Tactic.Tactic,
   ``Lean.PrettyPrinter.Delaborator.Delab, ``Lean.PrettyPrinter.Unexpander]

/-- Is `c` a metaprogram: of a metaprogram type, or about `Syntax`, `CommandElabM`,
`TermElabM`, `TacticM` or `MacroM`? -/
def isMetaprogram (info : ConstantInfo) : Bool :=
  let t := info.type
  metaTypes.any (t.getForallBody.isConstOf ·) ||
    (t.find? fun e => e.isConst && (e.constName! == ``Lean.Syntax ||
      e.constName! == ``Lean.Elab.Command.CommandElabM || e.constName! == ``Lean.Elab.Term.TermElabM ||
      e.constName! == ``Lean.Elab.Tactic.TacticM || e.constName! == ``Lean.MacroM)).isSome

/-- Compiler and elaborator by-products that are not declarations a reader wrote. -/
def isAuxiliary (env : Environment) (c : Name) : Bool :=
  c.isInternalDetail || isAuxRecursor env c || isNoConfusion env c ||
    (Meta.isMatcherCore env c) || c.isInternal ||
    (match c with
     | .str _ s => s.startsWith "eq_" || s == "eq_def" || s.startsWith "match_" ||
         s.startsWith "proof_" || s == "induct" || s == "inj" || s == "injEq" ||
         s == "sizeOf_spec"
     | _ => false)

elab "#math_index " pkg:str " [" skip:str,* "] " out:str : command => do
  let skipNames := skip.getElems.toList.map (·.getString)
  let root := pkg.getString.toName
  let env ← getEnv
  let mut entries : Array (String × Json) := #[]
  for (c, info) in env.constants.toList do
    let some idx := env.getModuleIdxFor? c | continue
    let some mod := env.header.moduleNames[idx.toNat]? | continue
    unless root.isPrefixOf mod && !skipNames.any (·.toName.isPrefixOf mod) do continue
    unless info matches .thmInfo _ || info matches .defnInfo _ do continue
    if isAuxiliary env c || isMetaprogram info then continue
    -- only what a reader wrote: generated declarations have no source range
    if (← findDeclarationRanges? c).isNone then continue
    let tex? ← liftTermElabM do
      try some <$> LeanTeX.Extra.mathOf c catch _ => pure none
    -- a very long rendering (a large `match`) is not worth typesetting
    if let some tex := tex?.filter (·.length ≤ 4000) then
      entries := entries.push (c.toString, Json.arr #[Json.str mod.toString, Json.str tex])
  let sorted := entries.qsort (·.1 < ·.1)
  IO.FS.writeFile out.getString s!"window.LEAN_MATH = {(Json.mkObj sorted.toList).compress};\n"
  logInfo m!"wrote {sorted.size} entries to {out.getString}"

end LeanTeX.Index
