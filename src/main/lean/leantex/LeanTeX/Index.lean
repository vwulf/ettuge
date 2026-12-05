import LeanTeX.Extra

/-!
# `#math_index`: every declaration of a library, as mathematics (not upstream)

Opt-in: `import LeanTeX.Index`. For the module pages of a companion site.

`#math_index "Pkg" ["Pkg.Skip", …] "math-index.js"` takes every theorem and
definition declared in a module under `Pkg` (except the skipped modules and
their submodules), if its rendering is not too long,
renders it with `LeanTeX.Extra.mathOf` (a monadic program, or anything with
no LaTeX rule, by its signature instead; see `display`), and writes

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

/-- `name(x₁ : A₁, …) : R`: a declaration's signature, its arguments named. -/
def signature (c : Name) (type : Expr) : MetaM String :=
  forallTelescope type fun xs r => do
    let name := "\\mathrm{" ++ (Name.mkSimple c.getString!).toLatex ++ "}"
    -- types as applications, `List(Name)`, not as subscripted families
    let cfg : Config := { familySubscripts := false }
    let args ← xs.mapM fun x => do
      return (← run_latexPP x cfg) ++ " : " ++ (← run_latexPP (← inferType x) cfg)
    let head := if args.isEmpty then name else name ++ "\\left(" ++ ", ".intercalate args.toList ++ "\\right)"
    return head ++ " : " ++ (← run_latexPP r cfg)

/-- A program rather than a formula: its body runs in a monad (`do`), so its
equations would only show the plumbing. -/
def isMonadic (info : ConstantInfo) : Bool :=
  match info.value? with
  | some v => (v.find? fun e => e.isConstOf ``Bind.bind || e.isConstOf ``ForIn.forIn).isSome
  | none => false

/-- What the module page shows for `c`: its statement or equations (`mathOf`).
For a monadic program, or when some part has no LaTeX rule (the fallback
`\\operatorname{Lean}[…]`), its signature instead; `none` if even that has no rule. -/
def display (c : Name) (info : ConstantInfo) : MetaM (Option String) := do
  let fallback (s : String) := (s.splitOn "\\operatorname{Lean}").length > 1
  unless isMonadic info do
    let s ← LeanTeX.Extra.mathOf c
    unless fallback s do return some s
  let s ← signature c info.type
  return if fallback s then none else some s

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
    -- structure fields: the structure's declaration already shows them
    if env.isProjectionFn c then continue
    -- only what a reader wrote: generated declarations have no source range
    if (← findDeclarationRanges? c).isNone then continue
    let tex? ← liftTermElabM do
      try display c info catch _ => pure none
    -- a very long rendering (a large `match`) is not worth typesetting
    if let some tex := tex?.filter (·.length ≤ 4000) then
      entries := entries.push (c.toString, Json.arr #[Json.str mod.toString, Json.str tex])
  let sorted := entries.qsort (·.1 < ·.1)
  IO.FS.writeFile out.getString s!"window.LEAN_MATH = {(Json.mkObj sorted.toList).compress};\n"
  logInfo m!"wrote {sorted.size} entries to {out.getString}"

end LeanTeX.Index
