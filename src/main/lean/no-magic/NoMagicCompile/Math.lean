import LeanTeX
import NoMagic

/-!
# `#math`: a theorem's statement, as mathematics

`#math thm` prints the statement of `thm` as LaTeX, between `$$ … $$`. On the
companion pages a small script typesets it with KaTeX. It is generated from
the declaration itself, so it is exactly what Lean proved.

The printing is done by LeanTeX (Kyle Miller), vendored in `../leantex`. Two
rules are added here:

* `sumTo n` is written as the sum it stands for, 1 + 2 + ⋯ + n.
* Division on `Nat` rounds down, so it is written with floor brackets, ⌊a/b⌋.
  LeanTeX's default would print a plain fraction, which is the real-number
  meaning: the picture would claim more than the theorem does. A display of a
  statement has to be as faithful as the statement.
-/

open Lean Elab Command LeanTeX

namespace NoMagicCompile.Math

/-- `sumTo n` is `∑_{i=1}^{n} i`. -/
latex_pp_app_rules (const := NoMagic.sumTo)
  | _, #[n] => do
    let n ← withExtraSmallness 2 <| latexPP n
    let sigma := ((LatexData.atomString "\\sum" |>.bigger 1).sub (LatexData.atomString "i=1")).sup n
    return (sigma ++ LatexData.atomString "i")
      |>.resetBP (lbp := .Infinity) |>.mergeBP (rbp := .NonAssoc 65)

/-- `a / b` on `Nat` is `⌊a/b⌋`: natural-number division rounds down. -/
latex_pp_app_rules (const := HDiv.hDiv)
  | _, #[α, _, _, _, a, b] => do
    unless α.isConstOf ``Nat do failure
    let a ← withExtraSmallness 1 <| latexPP a
    let b ← withExtraSmallness 1 <| latexPP b
    return LatexData.atomString
      ("\\left\\lfloor " ++ (LatexData.frac a b).latex.1 ++ " \\right\\rfloor")

/-- `#math thm` prints the statement of `thm` as `$$ … $$` LaTeX. -/
elab tk:"#math " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let info ← getConstInfo c
  let s ← liftTermElabM <| run_latexPP info.type {}
  logInfoAt tk m!"$${s}$$"

end NoMagicCompile.Math
