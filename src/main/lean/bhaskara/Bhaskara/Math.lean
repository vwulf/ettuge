import LeanTeXMathlib
import LeanTeX.Extra
import LeanTeX.Commands
import Bhaskara

/-!
# `#math`: a theorem's statement, as mathematics

`#math thm` prints the statement of `thm` as LaTeX, between `$$ … $$`; on the
companion pages a small script typesets it with KaTeX. The printing is done by
LeanTeX (Kyle Miller), vendored in this project. Below are the rules for this
project's notation: the kept zero `ε`, the khaguṇa `a·ε`, the khahara `a/ε`,
and the relations "infinitesimal", "near" and "asymptotic".
-/

open Lean Elab Command LeanTeX
open scoped MkAppNMacro

namespace Bhaskara.Math

/-- Instance binders and implicit type binders (the field `K` and its
structure) are left out: the statements read "for every kept zero `z`", over
any ordered field. -/
latex_pp_rules (kind := forallE) | e => do
  unless e.binderInfo.isInstImplicit || (e.binderInfo.isImplicit && e.bindingDomain!.isSort) do
    failure
  withBindingBodyUnusedName e fun _ body => latexPP body

/-- Rationals in `K` print as rationals. -/
latex_pp_app_rules (const := Rat.cast)
  | _, #[_, _, q] => latexPP q

/-- `z.ε`, the kept zero, is `ε`. -/
latex_pp_app_rules (const := Bhaskara.Kha.ε)
  | _, _ => return LatexData.atomString "\\varepsilon"

/-- `khaguna z a` is `a · ε`. -/
latex_pp_app_rules (const := Bhaskara.khaguna)
  | _, args => do
    if args.isEmpty then failure
    let a ← latexPP args.back!
    let a := if a.latex.1.all Char.isAlphanum then a.latex.1 else "\\left(" ++ a.latex.1 ++ "\\right)"
    return LatexData.atomString (a ++ " \\cdot \\varepsilon")

/-- `khahara z a` is `a / ε`. -/
latex_pp_app_rules (const := Bhaskara.khahara)
  | _, args => do
    if args.isEmpty then failure
    let a ← latexPP args.back!
    return LatexData.atomString ("\\frac{" ++ a.latex.1 ++ "}{\\varepsilon}")

/-- `IsInfinitesimal x` is `x ≈ 0`. -/
latex_pp_app_rules (const := Bhaskara.IsInfinitesimal)
  | _, args => do
    if args.isEmpty then failure
    let x ← latexPP args.back!
    return LatexData.atomString (x.latex.1 ++ " \\approx 0")

/-- `IsInfinite x` is `|x| = ∞`. -/
latex_pp_app_rules (const := Bhaskara.IsInfinite)
  | _, args => do
    if args.isEmpty then failure
    let x ← latexPP args.back!
    return LatexData.atomString ("\\left|" ++ x.latex.1 ++ "\\right| \\text{ is infinite}")

/-- `Near x y` is `x ≈ y`. -/
latex_pp_app_rules (const := Bhaskara.Near)
  | _, args => do
    if args.size < 2 then failure
    let x ← latexPP args[args.size - 2]!
    let y ← latexPP args.back!
    return LatexData.atomString (x.latex.1 ++ " \\approx " ++ y.latex.1)

/-- `Asymp x y` is `x ∼ y`. -/
latex_pp_app_rules (const := Bhaskara.Asymp)
  | _, args => do
    if args.size < 2 then failure
    let x ← latexPP args[args.size - 2]!
    let y ← latexPP args.back!
    return LatexData.atomString (x.latex.1 ++ " \\sim " ++ y.latex.1)

/-- A named function of one argument, `f(x)`. -/
def fnName (name : String) : LatexAppPrinter
  | _, args, _ => do
    if args.isEmpty then failure
    let x ← latexPP args.back!
    return LatexData.atomString (name ++ "\\left(" ++ x.latex.1 ++ "\\right)")

@[latex_pp_app const.Bhaskara.lilavati] def pp_lilavati := fnName "L"
@[latex_pp_app const.Bhaskara.bija135] def pp_bija135 := fnName "B_{135}"
@[latex_pp_app const.Bhaskara.bija136] def pp_bija136 := fnName "B_{136}"

/-- `surrealOmega` is `ω`; the surreal kept zero `surrealKha` is written `ε`. -/
latex_pp_rules (kind := const.Bhaskara.surrealOmega) | _ => return LatexData.atomString "\\omega"
latex_pp_rules (kind := const.Bhaskara.surrealKha) | _ => return LatexData.atomString "\\varepsilon"

end Bhaskara.Math
