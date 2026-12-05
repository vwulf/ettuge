import LeanTeX.Basic
import LeanTeX.Builtins
import LeanTeX.MkAppN
import LeanTeX.RuleSyntax

/-!
# Extra rules and `mathOf` (not part of upstream LeanTeX)

Opt-in: `import LeanTeX.Extra`. The `LeanTeX` root does not import this, so
projects that pin LeanTeX's default output are unaffected.

* `mathOf c` gives the LaTeX for a constant. For a theorem it is the statement.
  For a definition it is its defining equations, one per line and aligned at
  `=`, with the arguments as named variables. These are the equation lemmas Lean
  itself generates for the definition, so the display is exactly the definition.
* Rules for the core-Lean notation that equations use: `if … then … else`,
  lists (`[]`, `a :: l`, `[a, b]`, `++`, `map`), `%`, and `/` on `Nat`, which
  rounds down and so is written `⌊a/b⌋`.
* Constants are written by their last name component (`next`, not
  `Pingala.next`).
-/

open Lean Meta

namespace LeanTeX.Extra

open scoped MkAppNMacro

/-- A name in roman type: unicode as TeX, and every `_` escaped. In a name like
`mini_level` the underscore is part of the word, not a subscript (LeanTeX's
`toLatex` reads `x_y` as `x` with subscript `y`, which is right for variables
but garbles names: `mini_rw_rule` came out as "minirwr ule"). -/
def romanName (s : String) : String :=
  "\\mathrm{" ++ "\\_".intercalate ((s.splitOn "_").map fun part =>
    part.foldl (fun acc ch => acc ++ ch.toLatex) "") ++ "}"

/-- Constants by their last component, in roman type. -/
latex_pp_rules (kind := const)
  | Expr.const c _ => return LatexData.atomString (romanName c.getString!)

/-! Booleans as logic: `a == b`, `a != b`, `a && b`, `a || b`, `!a`, `decide p`,
and a condition `b = true`, as `=`, `≠`, `∧`, `∨`, `¬`, `p` and `b`. Otherwise
they print as functions (`beq(j, i) = \mathrm{true}`). -/

/-- `a == b` as `a = b`. -/
latex_pp_app_rules (const := BEq.beq)
  | _, #[_, _, a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 50 ++ LatexData.nonAssocOp " = " 50 ++ b.protectLeft 50

/-- `a != b` as `a ≠ b`. -/
latex_pp_app_rules (const := bne)
  | _, #[_, _, a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 50 ++ LatexData.nonAssocOp " \\neq " 50 ++ b.protectLeft 50

/-- `a && b` as `a ∧ b`. -/
latex_pp_app_rules (const := and)
  | _, #[a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 35 ++ LatexData.rightAssocOp " \\land " 35 ++ b.protectLeft 35

/-- `a || b` as `a ∨ b`. -/
latex_pp_app_rules (const := or)
  | _, #[a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 30 ++ LatexData.rightAssocOp " \\lor " 30 ++ b.protectLeft 30

/-- `!a` as `¬a`. -/
latex_pp_app_rules (const := not)
  | _, #[a] => do
    let a ← latexPP a
    return LatexData.rightAssocOp "\\mathop{\\neg} " 40 ++ a.protectLeft 40

/-- `decide p` as `p`: the proposition it decides. -/
latex_pp_app_rules (const := Decidable.decide)
  | _, #[p, _] => latexPP p

/-- A condition `b = true` as `b`. -/
latex_pp_app_rules (const := Eq)
  | _, #[α, b, t] => do
    unless α.isConstOf ``Bool && t.isConstOf ``Bool.true do failure
    latexPP b

/-- `if c then a else b` as cases. -/
latex_pp_app_rules (const := ite)
  | _, #[_, c, _, a, b] => do
    let c ← latexPP c
    let a ← latexPP a
    let b ← latexPP b
    return LatexData.atomString ("\\begin{cases} " ++ a.latex.1 ++ " & \\text{if } " ++ c.latex.1 ++
      " \\\\ " ++ b.latex.1 ++ " & \\text{otherwise} \\end{cases}")

/-- The elements of a list literal `[a, b, c]`, if it is one. -/
partial def listLiteral? : Expr → Option (List Expr)
  | mkAppN (.const ``List.nil _) #[_] => some []
  | mkAppN (.const ``List.cons _) #[_, a, l] => (a :: ·) <$> listLiteral? l
  | _ => none

latex_pp_app_rules (const := List.nil)
  | _, _ => return LatexData.atomString "[\\,]"

/-- `[a, b, c]` for a literal list, `a :: l` otherwise. -/
latex_pp_app_rules (const := List.cons)
  | f, #[α, a, l] => do
    if let some xs := listLiteral? (mkAppN f #[α, a, l]) then
      let xs ← xs.mapM latexPP
      return LatexData.atomString ("[" ++ ", ".intercalate (xs.map (·.latex.1)) ++ "]")
    let a ← latexPP a
    let l ← latexPP l
    return a.protectRight 67 ++ LatexData.rightAssocOp " \\mathbin{::} " 67 ++ l.protectLeft 67

def_latex_binop HAppend.hAppend " \\mathbin{+\\!\\!+} " 65 .left
def_latex_binop HMod.hMod " \\bmod " 70 .left

/-- `a / b` on `Nat` is `⌊a/b⌋`: natural-number division rounds down. -/
latex_pp_app_rules (const := HDiv.hDiv)
  | _, #[α, _, _, _, a, b] => do
    unless α.isConstOf ``Nat do failure
    let a ← withExtraSmallness 1 <| latexPP a
    let b ← withExtraSmallness 1 <| latexPP b
    return LatexData.atomString
      ("\\left\\lfloor " ++ (LatexData.frac a b).latex.1 ++ " \\right\\rfloor")

/-- `l.map f` as `map(f, l)`. -/
latex_pp_app_rules (const := List.map)
  | _, #[_, _, f, l] => do
    let f ← latexPP f
    let l ← latexPP l
    return LatexData.atomString ("\\mathrm{map}\\left(" ++ f.latex.1 ++ ", " ++ l.latex.1 ++ "\\right)")

/-- `n` is `m + 1` for a literal `1`? Then `m`. -/
def predOf? : Expr → Option Expr
  | mkAppN (.const ``HAdd.hAdd _) #[_, _, _, _, m, one] =>
    if one.nat? == some 1 || one.rawNatLit? == some 1 then some m else none
  | _ => none

/-- `a + 1 + 1` is `a + 2`. -/
latex_pp_app_rules (const := HAdd.hAdd)
  | _, #[_, _, _, _, a, b] => do
    unless b.nat? == some 1 || b.rawNatLit? == some 1 do failure
    let some x := predOf? a | failure
    let x ← latexPP x
    return x.protectRight 65 ++ LatexData.leftAssocOp " + " 65 ++ LatexData.atomString "2"

/-- `xs.length` is `|xs|`. -/
latex_pp_app_rules (const := List.length)
  | _, #[_, xs] => do
    let xs ← latexPP xs
    return LatexData.atomString ("\\left|" ++ xs.latex.1 ++ "\\right|")

/-- `f 0 + f 1 + ⋯ + f (n − 1)` as `∑_{i=0}^{n-1} f(i)`; when `n = m + 1` the top is `m`. -/
def sumBelow (f n : Expr) : LatexPrinterM LatexData := do
  let top ← withExtraSmallness 2 <| match predOf? n with
    | some m => latexPP m
    | none => do
      let n ← latexPP n
      return n ++ LatexData.atomString " - 1"
  let body (name : Name) (pbody : LatexData) : LatexData :=
    let pbody := pbody.protectLeft 66
    let psum := ((LatexData.atomString "\\sum" |>.bigger 1).sub
        (LatexData.atomString (name.toLatex ++ " = 0"))).sup top ++ pbody
    psum |>.resetBP (lbp := .Infinity) |>.mergeBP (rbp := .NonAssoc 65)
  if f.isLambda then
    withBindingBodyUnusedName' f `i fun name b => do return body name (← latexPP b)
  else
    let f ← latexPP f
    return body `i (f ++ LatexData.atomString "(i)")

/-- Readable names for inaccessible binders (`x✝`): `n, m, j, i` for numbers,
`p, q, s` otherwise, avoiding the other binder names. -/
partial def nameBinders (t : Expr) : Expr :=
  go t (collect t [])
where
  collect : Expr → List Name → List Name
    | .forallE n _ b _, acc => collect b (n :: acc)
    | _, acc => acc
  go : Expr → List Name → Expr
    | .forallE n d b bi, used =>
      if n.hasMacroScopes || n.isInaccessibleUserName then
        let cands := if d.isConstOf ``Nat then ["n", "m", "j", "i"] else ["p", "q", "s", "t"]
        let n' := (cands.map Name.mkSimple).find? (!used.contains ·) |>.getD n
        .forallE n' d (go b (n' :: used)) bi
      else .forallE n d (go b used) bi
    | e, _ => e

/-- The defining equations of `c`, opened up and aligned at `=`. -/
def defEquations (c : Name) (cfg : Config := {}) : MetaM (Array String) := do
  let eqns ← match ← getEqnsFor? c with
    | some eqs => pure eqs
    | none => match ← getUnfoldEqnFor? c (nonRec := true) with
      | some u => pure #[u]
      | none => pure #[]
  eqns.mapM fun e => do
    let t := nameBinders (← inferType (← mkConstWithLevelParams e))
    forallTelescope t fun _ body => do
      if let some (_, lhs, rhs) := body.eq? then
        return (← run_latexPP lhs cfg) ++ " &= " ++ (← run_latexPP rhs cfg)
      else
        run_latexPP body cfg

/-- LaTeX for a constant: a theorem's statement, or a definition's equations. -/
def mathOf (c : Name) (cfg : Config := {}) : MetaM String := do
  let info ← getConstInfo c
  if info matches .defnInfo _ then
    let lines ← defEquations c cfg
    unless lines.isEmpty do
      return "\\begin{aligned} " ++ " \\\\ ".intercalate lines.toList ++ " \\end{aligned}"
  run_latexPP info.type cfg

end LeanTeX.Extra
