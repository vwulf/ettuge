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

/-- Constants whose presence in a type marks a program about Lean itself: its
syntax, its elaborator, its environment. -/
def isLeanInternal (n : Name) : Bool :=
  n == ``Lean.Syntax || n == ``Lean.TSyntax || n == ``Lean.MacroM ||
    n == ``Lean.Environment || n == ``Lean.Name ||
    [`Lean.Parser, `Lean.Elab, `Lean.Meta, `Lean.PrettyPrinter].any (·.isPrefixOf n)

/-- Is `c` a metaprogram: of a metaprogram type, a syntax category, or about Lean's
syntax, elaborator or environment (`Syntax`, `TSyntax`, `CommandElabM`, …)? -/
def isMetaprogram (env : Environment) (c : Name) (info : ConstantInfo) : Bool :=
  let t := info.type
  metaTypes.any (t.getForallBody.isConstOf ·) ||
    Lean.Parser.isParserCategory env c ||
    (t.find? fun e => e.isConst && isLeanInternal e.constName!).isSome

/-- `name(x₁ : A₁, …) : R`: a declaration's signature, its arguments named. -/
def signature (c : Name) (type : Expr) : MetaM String :=
  -- arguments Lean left unnamed (`a✝`, from pattern matching) get readable names
  forallTelescope (LeanTeX.Extra.nameBinders type) fun xs r => do
    let name := LeanTeX.Extra.romanName c.getString!
    -- types as applications, `List(Name)`, not as subscripted families
    let cfg : Config := { familySubscripts := false }
    let args ← xs.mapM fun x => do
      -- `optParam T d` (a default value) is just `T` here
      return (← run_latexPP x cfg) ++ " : " ++ (← run_latexPP (← inferType x).consumeTypeAnnotations cfg)
    let head := if args.isEmpty then name else name ++ "\\left(" ++ ", ".intercalate args.toList ++ "\\right)"
    return head ++ " : " ++ (← run_latexPP r cfg)

/-- A program rather than a formula: it runs in a monad, so its equations would
only show the plumbing. Either its body uses `do` (`bind`, `for`), or its result
type is a monad applied to a value (`M α`, `Except ε α`): a program written with
combinators (`modifyGet`, `withReader`) has no `bind` but is a program all the
same. `Option` is left out: a function returning `Option α` is usually a formula. -/
def isMonadic (info : ConstantInfo) : MetaM Bool := do
  if let some v := info.value? then
    if (v.find? fun e => e.isConstOf ``Bind.bind || e.isConstOf ``ForIn.forIn).isSome then
      return true
  forallTelescope info.type fun _ r => do
    let r ← whnfR r
    let .app m _ := r | return false
    if m.isConstOf ``Option then return false
    try
      return (← synthInstance? (← mkAppM ``Monad #[m])).isSome
    catch _ => return false

/-- Does `c`'s definition show one of Lean's internal `match` helpers
(`foo.match_1`)? Its equations would print it as a function. -/
def usesMatcher (c : Name) : MetaM Bool := do
  let env ← getEnv
  let eqns ← match ← getEqnsFor? c with
    | some eqs => pure eqs
    | none => pure ((← getUnfoldEqnFor? c (nonRec := true)).toArray)
  eqns.anyM fun e => do
    let t ← inferType (← mkConstWithLevelParams e)
    return (t.find? fun x => x.isConst && Meta.isMatcherCore env x.constName!).isSome

/-- What the module page shows for `c`: its statement or equations (`mathOf`).
For a monadic program, one whose equations would show an internal `match`
helper, or when some part has no LaTeX rule (the fallback
`\\operatorname{Lean}[…]`), its signature instead; `none` if even that has no rule. -/
def display (c : Name) (info : ConstantInfo) : MetaM (Option String) := do
  let fallback (s : String) := (s.splitOn "\\operatorname{Lean}").length > 1
  unless (← isMonadic info) || (← usesMatcher c) do
    -- in a definition, types as applications (`ReaderT(Ctx, …)`, `List(Expr)`),
    -- not as nested subscripts; a theorem keeps the usual notation
    let cfg : Config := if info matches .defnInfo _ then { familySubscripts := false } else {}
    let s ← LeanTeX.Extra.mathOf c cfg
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
    if isAuxiliary env c || isMetaprogram env c info then continue
    -- instances (`deriving Repr`, …) and their methods: plumbing, not mathematics
    if Meta.isInstanceCore env c || Meta.isInstanceCore env c.getPrefix then continue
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
