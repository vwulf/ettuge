import LeanTeXMathlib
import LeanTeX.Extra
import Madhava

/-!
# `#math`: a theorem's statement, as mathematics

`#math thm` prints the statement of `thm` as LaTeX, between `$$ … $$`. On the
companion pages a small script typesets it with KaTeX. It is generated from
the declaration itself, so it is exactly what Lean proved.

The printing is done by LeanTeX (Kyle Miller), vendored in this project. Below
are the rules for the notation of these files: `π`, `|x|`, `Lₙ`, the corrected
sums, the corrections `F₁ F₂ F₃ F_H`, limits and infinite sums.
-/

open Lean Elab Command LeanTeX
open scoped MkAppNMacro

namespace Madhava.Math

latex_pp_rules (kind := const.Real.pi)
  | _ => return LatexData.atomString "\\pi"

latex_pp_app_rules (const := abs)
  | _, args => do
    if args.isEmpty then failure
    let x ← latexPP args.back!
    return LatexData.atomString ("\\left|" ++ x.latex.1 ++ "\\right|")

/-- `∑ i ∈ range n, f i` is `∑_{i=0}^{n-1} f(i)`; with `n = m + 1`, the top is `m`. -/
latex_pp_app_rules (const := Finset.sum)
  | _, #[_, _, _, s, f] => do
    unless s.isAppOfArity ``Finset.range 1 do failure
    let n := s.appArg!
    let top ← withExtraSmallness 2 <|
      match n with
      | mkAppN (.const ``HAdd.hAdd _) #[_, _, _, _, m, one] =>
        if one.nat? == some 1 || one.rawNatLit? == some 1 then latexPP m
        else do
          let n ← latexPP n
          return n ++ LatexData.atomString " - 1"
      | _ => do
        let n ← latexPP n
        return n ++ LatexData.atomString " - 1"
    withBindingBodyUnusedName' f `i fun name body => do
      let pbody ← latexPP body
      let pbody := pbody.protectLeft 66
      let psum := ((LatexData.atomString "\\sum" |>.bigger 1).sub
          (LatexData.atomString (name.toLatex ++ " = 0"))).sup top ++ pbody
      return psum |>.resetBP (lbp := .Infinity) |>.mergeBP (rbp := .NonAssoc 65)

/-- `L n` is `Lₙ`, the partial sum of `1 − 1/3 + 1/5 − ⋯`. -/
latex_pp_app_rules (const := Madhava.L)
  | _, #[n] => do
    let n ← withExtraSmallness 2 <| latexPP n
    return (LatexData.atomString "L").sub n

/-- `corrected F n` is `Lₙ + (−1)ⁿ F(n)`. -/
def correctedPrinter : LatexAppPrinter
  | _, #[F, n], _ => do
    let F ← latexPP F
    let n ← latexPP n
    let s := "\\left(L_{" ++ n.latex.1 ++ "} + (-1)^{" ++ n.latex.1 ++ "}\\, " ++
      F.latex.1 ++ "(" ++ n.latex.1 ++ ")\\right)"
    return LatexData.atomString s
  | _, _, _ => failure

@[latex_pp_app const.Madhava.corrected] def pp_corrected := correctedPrinter

latex_pp_rules (kind := const.Madhava.F1) | _ => return LatexData.atomString "F_1"
latex_pp_rules (kind := const.Madhava.F2) | _ => return LatexData.atomString "F_2"
latex_pp_rules (kind := const.Madhava.F3) | _ => return LatexData.atomString "F_3"
latex_pp_rules (kind := const.Madhava.FH) | _ => return LatexData.atomString "F_H"
latex_pp_rules (kind := const.Madhava.FE) | _ => return LatexData.atomString "F_E"
latex_pp_rules (kind := const.Madhava.madhavaPi)
  | _ => return LatexData.atomString "\\pi_{\\text{M}}"

/-- A named sequence `s N`, written `s_N`. -/
def seqName (name : String) : LatexAppPrinter
  | _, #[n], _ => do
    let n ← withExtraSmallness 2 <| latexPP n
    return (LatexData.atomString name).sub n
  | _, _, _ => failure

@[latex_pp_app const.Madhava.nila] def pp_nila := seqName "\\mathcal{N}"
@[latex_pp_app const.Madhava.fast] def pp_fast := seqName "Q"
@[latex_pp_app const.Madhava.half] def pp_half := seqName "H"
@[latex_pp_app const.Madhava.halfC] def pp_halfC := seqName "\\widehat{H}"
@[latex_pp_app const.Madhava.kunjaraA] def pp_kA := seqName "K"
@[latex_pp_app const.Madhava.kunjaraB] def pp_kB := seqName "K'"

/-! The walkthrough's computable copies, in `ℚ`, print like the real ones. -/

@[latex_pp_app const.Madhava.Walkthrough.correctedq] def pp_correctedq := correctedPrinter
@[latex_pp_app const.Madhava.Walkthrough.Lq] def pp_Lq := seqName "L"
@[latex_pp_app const.Madhava.Walkthrough.fastq] def pp_fastq := seqName "Q"
@[latex_pp_app const.Madhava.Walkthrough.nilaq] def pp_nilaq := seqName "\\mathcal{N}"
latex_pp_rules (kind := const.Madhava.Walkthrough.F2q) | _ => return LatexData.atomString "F_2"
latex_pp_rules (kind := const.Madhava.Walkthrough.F3q) | _ => return LatexData.atomString "F_3"

/-- `sgn j`, the sign pattern `0, 1, 0, −1, …` of the sine series. -/
latex_pp_app_rules (const := Madhava.sgn)
  | _, #[j] => do
    let j ← latexPP j
    return LatexData.atomString ("\\operatorname{sgn}(" ++ j.latex.1 ++ ")")

/-- `n !`. -/
latex_pp_app_rules (const := Nat.factorial)
  | _, #[n] => do
    let n ← latexPP n
    return n.protectRight 1024 ++ LatexData.atomString "!"

/-- `Tendsto f atTop (𝓝 a)` is `lim f = a`. -/
latex_pp_app_rules (const := Filter.Tendsto)
  | _, #[_, _, f, _, l] => do
    unless l.isAppOf ``nhds do failure
    let a ← latexPP l.appArg!
    if f.isLambda then
      withBindingBodyUnusedName' f `k fun name body => do
        let body ← latexPP body
        return LatexData.ofString ("\\lim_{" ++ name.toLatex ++ " \\to \\infty} " ++
          body.latex.1 ++ " = " ++ a.latex.1)
    else
      let f ← latexPP f
      return LatexData.ofString ("\\lim_{N \\to \\infty} " ++ f.latex.1 ++ "_N = " ++ a.latex.1)

/-- `∑' j, f j` over the naturals. -/
latex_pp_app_rules (const := tsum)
  | _, args => do
    let some f := args.find? (·.isLambda) | failure
    withBindingBodyUnusedName' f `j fun name body => do
      let body ← latexPP body
      return LatexData.ofString ("\\sum_{" ++ name.toLatex ++ " = 0}^{\\infty} " ++ body.latex.1)

/-- `#math c` prints, as `$$ … $$` LaTeX, the statement of a theorem `c`, or the
defining equations of a definition `c`. -/
elab tk:"#math " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let s ← liftTermElabM <| LeanTeX.Extra.mathOf c
  logInfoAt tk m!"$${s}$$"

end Madhava.Math
