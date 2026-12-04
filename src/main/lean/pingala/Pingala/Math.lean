import LeanTeX
import LeanTeX.Extra
import Pingala

/-!
# `#math`: a theorem's statement, as mathematics

`#math thm` prints the statement of `thm` as LaTeX, between `$$ … $$`. On the
companion pages a small script typesets it with KaTeX. It is generated from
the declaration itself, so it is exactly what Lean proved.

The printing is done by LeanTeX (Kyle Miller), vendored in `../leantex`.
Below are the rules for this project's names: each procedure is written with
its Sanskrit name, a pattern's length as `|p|`, and so on.
-/

open Lean Elab Command LeanTeX

namespace Pingala.Math

/-- `f a b …` as `name_{a…}(b…)`: the first `nsub` arguments go in the subscript. -/
def fnPrinter (name : String) (nsub : Nat := 0) (sup : String := "") : LatexAppPrinter
  | _, args, _ => do
    if args.size < nsub then failure
    let subs ← (args.extract 0 nsub).mapM fun a => withExtraSmallness 2 <| latexPP a
    let rest ← (args.extract nsub args.size).mapM latexPP
    let base := "\\textit{" ++ name ++ "}"
    let base := if sup.isEmpty then base else base ++ "^{" ++ sup ++ "}"
    let base := if subs.isEmpty then base else
      base ++ "_{" ++ ", ".intercalate (subs.map (·.latex.1)).toList ++ "}"
    if rest.isEmpty then return LatexData.atomString base
    return LatexData.atomString
      (base ++ "\\left(" ++ ", ".intercalate (rest.map (·.latex.1)).toList ++ "\\right)")

@[latex_pp_app const.Pingala.nashta] def pp_nashta := fnPrinter "naṣṭa" 1
@[latex_pp_app const.Pingala.uddishta] def pp_uddishta := fnPrinter "uddiṣṭa"
@[latex_pp_app const.Pingala.placeSum] def pp_placeSum := fnPrinter "place-sum"
@[latex_pp_app const.Pingala.prastara] def pp_prastara := fnPrinter "prastāra" 1
@[latex_pp_app const.Pingala.kedaraPrastara] def pp_kedara := fnPrinter "prastāra" 1 "\\textit{Kedāra}"
@[latex_pp_app const.Pingala.marks] def pp_marks := fnPrinter "marks"
@[latex_pp_app const.Pingala.unstack] def pp_unstack := fnPrinter "unstack"
@[latex_pp_app const.Pingala.adhvayoga] def pp_adhvayoga := fnPrinter "adhvayoga" 1
@[latex_pp_app const.Pingala.countL] def pp_countL := fnPrinter "count" 1 "l"
@[latex_pp_app const.Pingala.meru] def pp_meru := fnPrinter "meru"
@[latex_pp_app const.Pingala.windows3] def pp_windows3 := fnPrinter "windows"
@[latex_pp_app const.Pingala.matra] def pp_matra := fnPrinter "mātrā" 1
@[latex_pp_app const.Pingala.dur] def pp_dur := fnPrinter "dur"
@[latex_pp_app const.Pingala.fibDiag] def pp_fibDiag := fnPrinter "diag" 1
@[latex_pp_app const.Pingala.nashtaM] def pp_nashtaM := fnPrinter "naṣṭa" 1 "M"
@[latex_pp_app const.Pingala.rankM] def pp_rankM := fnPrinter "uddiṣṭa" 0 "M"

latex_pp_rules (kind := const.Pingala.yamata)
  | _ => return LatexData.atomString "\\textit{yamātārājabhānasalagā}"

latex_pp_rules (kind := const.Pingala.Syl.G)
  | _ => return LatexData.atomString "g"
latex_pp_rules (kind := const.Pingala.Syl.L)
  | _ => return LatexData.atomString "l"
latex_pp_rules (kind := const.Pingala.Mark.shunya)
  | _ => return LatexData.atomString "\\textit{śūnya}"
latex_pp_rules (kind := const.Pingala.Mark.dvi)
  | _ => return LatexData.atomString "\\textit{dvi}"
latex_pp_rules (kind := const.Pingala.Mark)
  | _ => return LatexData.atomString "\\textit{Mark}"

/-- A syllable is `g` or `l`. -/
latex_pp_rules (kind := const.Pingala.Syl)
  | _ => return LatexData.atomString "\\{g, l\\}"

/-- `List α` is `α*`, the finite sequences. -/
latex_pp_app_rules (const := List)
  | _, #[α] => do
    let α ← latexPP α
    return α.sup (LatexData.atomString "*")

/-- `fib n` is `Fₙ`. -/
latex_pp_app_rules (const := Pingala.fib)
  | _, #[n] => do
    let n ← withExtraSmallness 2 <| latexPP n
    return (LatexData.atomString "F").sub n

/-- `xs.length` is `|xs|`. -/
latex_pp_app_rules (const := List.length)
  | _, #[_, xs] => do
    let xs ← latexPP xs
    return LatexData.atomString ("\\left|" ++ xs.latex.1 ++ "\\right|")

/-- `l.Pairwise (· ≠ ·)`: no pattern occurs twice. -/
latex_pp_app_rules (const := List.Pairwise)
  | _, #[_, _, l] => do
    let l ← latexPP l
    return LatexData.atomString ("\\textit{distinct}\\left(" ++ l.latex.1 ++ "\\right)")

/-- `#math c` prints, as `$$ … $$` LaTeX, the statement of a theorem `c`, or the
defining equations of a definition `c`. -/
elab tk:"#math " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let s ← liftTermElabM <| LeanTeX.Extra.mathOf c
  logInfoAt tk m!"$${s}$$"

end Pingala.Math
