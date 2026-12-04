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

/-- Constants by their last component, in roman type. -/
latex_pp_rules (kind := const)
  | Expr.const c _ => return LatexData.atomString ("\\mathrm{" ++ (Name.mkSimple (c.getString!)).toLatex ++ "}")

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

/-- The defining equations of `c`, opened up and aligned at `=`. -/
def defEquations (c : Name) : MetaM (Array String) := do
  let eqns ← match ← getEqnsFor? c with
    | some eqs => pure eqs
    | none => match ← getUnfoldEqnFor? c (nonRec := true) with
      | some u => pure #[u]
      | none => pure #[]
  eqns.mapM fun e => do
    let t ← inferType (← mkConstWithLevelParams e)
    forallTelescope t fun _ body => do
      if let some (_, lhs, rhs) := body.eq? then
        return (← run_latexPP lhs {}) ++ " &= " ++ (← run_latexPP rhs {})
      else
        run_latexPP body {}

/-- LaTeX for a constant: a theorem's statement, or a definition's equations. -/
def mathOf (c : Name) : MetaM String := do
  let info ← getConstInfo c
  if info matches .defnInfo _ then
    let lines ← defEquations c
    unless lines.isEmpty do
      return "\\begin{aligned} " ++ " \\\\ ".intercalate lines.toList ++ " \\end{aligned}"
  run_latexPP info.type {}

end LeanTeX.Extra
