import LeanTeX
import LeanTeX.Extra
import LeanTeX.Source
import NoMagic

/-!
# `#math`: statements and definitions, as mathematics

`#math c` prints, as LaTeX between `$$ … $$`, the statement of a theorem `c`,
or the defining equations of a definition `c`, aligned at `=`. On the companion
pages a small script typesets it with KaTeX. It is generated from the
declaration itself (for a definition, from the equation lemmas Lean proves about
it), so it is exactly what Lean has.

The printing is done by LeanTeX (Kyle Miller), vendored in `../leantex`, with
the shared extras in `LeanTeX.Extra`. Among them: division on `Nat` rounds down,
so it is written with floor brackets, ⌊a/b⌋. A plain fraction would be the
real-number meaning, and the picture would claim more than the theorem does.

One rule is added here: `sumTo n` is written as the sum it stands for.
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

/-- `#math c` prints, as `$$ … $$` LaTeX, the statement of a theorem `c`, or the
defining equations of a definition `c`. -/
elab tk:"#math " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let s ← liftTermElabM <| LeanTeX.Extra.mathOf c
  logInfoAt tk m!"$${s}$$"

end NoMagicCompile.Math
