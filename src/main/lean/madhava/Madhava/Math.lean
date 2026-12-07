import LeanTeXMathlib
import LeanTeX.Extra
import LeanTeX.Commands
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
    LeanTeX.Extra.sumBelow f s.appArg!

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

/-- `T x N` is `T_N(x)`, the partial sum `x − x³/3 + x⁵/5 − ⋯`. -/
latex_pp_app_rules (const := Madhava.T)
  | _, #[x, N] => do
    let x ← latexPP x
    let N ← withExtraSmallness 2 <| latexPP N
    return LatexData.atomString ("T_{" ++ N.latex.1 ++ "}\\left(" ++ x.latex.1 ++ "\\right)")

@[latex_pp_app const.Madhava.M12] def pp_M12 := seqName "M"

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

/-- `cgn j`, the sign pattern `1, 0, −1, 0, …` of the cosine series. -/
latex_pp_app_rules (const := Madhava.cgn)
  | _, #[j] => do
    let j ← latexPP j
    return LatexData.atomString ("\\operatorname{cgn}(" ++ j.latex.1 ++ ")")

/-- `sank m k`, the `k`-th repeated sum, is `𝒮_k(m)`. -/
latex_pp_app_rules (const := Madhava.sank)
  | _, #[m, k] => do
    let m ← latexPP m
    let k ← withExtraSmallness 2 <| latexPP k
    return LatexData.atomString ("\\mathcal{S}_{" ++ k.latex.1 ++ "}(" ++ m.latex.1 ++ ")")

/-- `cco m k`, twice the `k`-th cosine coefficient, is `𝒞_k(m)`. -/
latex_pp_app_rules (const := Madhava.cco)
  | _, #[m, k] => do
    let m ← latexPP m
    let k ← withExtraSmallness 2 <| latexPP k
    return LatexData.atomString ("\\mathcal{C}_{" ++ k.latex.1 ++ "}(" ++ m.latex.1 ++ ")")

/-- A base for `^{2}`: bare if a single symbol, else in parentheses. -/
def powBase (s : LatexData) : String :=
  if s.latex.1.all Char.isAlphanum then s.latex.1 else "\\left(" ++ s.latex.1 ++ "\\right)"

/-- `tanOf s` is `s/√(1−s²)`, sine over cosine. -/
latex_pp_app_rules (const := Madhava.tanOf)
  | _, #[s] => do
    let s ← latexPP s
    return LatexData.atomString ("\\frac{" ++ s.latex.1 ++ "}{\\sqrt{1 - " ++
      powBase s ++ "^{2}}}")

/-- `cotOf s` is `√(1−s²)/s`. -/
latex_pp_app_rules (const := Madhava.cotOf)
  | _, #[s] => do
    let s ← latexPP s
    return LatexData.atomString ("\\frac{\\sqrt{1 - " ++ powBase s ++
      "^{2}}}{" ++ s.latex.1 ++ "}")

/-- `Q N c m` is `Q_N(c; m)`. -/
latex_pp_app_rules (const := Madhava.Q)
  | _, #[N, c, m] => do
    let N ← withExtraSmallness 2 <| latexPP N
    let c ← latexPP c
    let m ← latexPP m
    return LatexData.atomString ("Q_{" ++ N.latex.1 ++ "}\\left(" ++ c.latex.1 ++ ";\\, " ++
      m.latex.1 ++ "\\right)")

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
    -- a bare sequence `f` is read as `n ↦ f n`, so it prints as `f(n)` or `fₙ`
    let f ← if f.isLambda then pure f else
      match ← Meta.etaExpand f with
      | .lam _ d b bi => pure (Expr.lam `n d b bi)
      | _ => failure
    withBindingBodyUnusedName' f `k fun name body => do
      let body ← latexPP body
      return LatexData.ofString ("\\lim_{" ++ name.toLatex ++ " \\to \\infty} " ++
        body.latex.1 ++ " = " ++ a.latex.1)

/-- `∑' j, f j` over the naturals. -/
latex_pp_app_rules (const := tsum)
  | _, args => do
    let some f := args.find? (·.isLambda) | failure
    withBindingBodyUnusedName' f `j fun name body => do
      let body ← latexPP body
      return LatexData.ofString ("\\sum_{" ++ name.toLatex ++ " = 0}^{\\infty} " ++ body.latex.1)

end Madhava.Math
