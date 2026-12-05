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

/-! ## `#math_calc`: an induction proof's step, as a calculation -/

open Meta in
/-- Strip what elaboration wraps around a proof: metadata, `id`, `show … from`,
`have this := e; this`. -/
partial def strip (e : Expr) : Expr :=
  let e := e.consumeMData
  match e with
  | .letE _ _ v (.bvar 0) _ => strip v
  | _ =>
    match e.getAppFnArgs with
    | (``id, #[_, x]) => strip x
    | _ => if e.isApp && e.getAppFn.isLambda then strip e.headBeta else e

/-- The steps of a chain `h₁.trans (h₂.trans …)`, in order. -/
partial def transLeaves (e : Expr) : Array Expr :=
  let e := strip e
  match e.getAppFnArgs with
  | (``Eq.trans, #[_, _, _, _, p, q]) => transLeaves p ++ transLeaves q
  | _ => #[e]

open Meta in
/-- The justification of one step: the lemma's name, or the hypothesis used. -/
partial def why (e : Expr) : MetaM String := do
  let e := strip e
  match e.getAppFnArgs with
  | (``Eq.symm, #[_, _, _, h]) => return (← why h) ++ ", reversed"
  | (``congrArg, #[_, _, _, _, _, h]) =>
    if h.isFVar then return (← h.fvarId!.getUserName).toString else why h
  | _ => match e.getAppFn with
    | .const c _ => return c.getString!
    | .fvar f => return (← f.getUserName).toString
    | _ => return ""

open Meta in
/-- `#math_calc thm`, for a theorem proved by `Nat.rec motive base step n` whose
step is a chain of equations: the base case, the induction hypothesis, and the
step as an aligned calculation, each line with the lemma that justifies it. All
of it is read from the proof term. -/
elab tk:"#math_calc " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let s ← liftTermElabM do
    let some v := (← getConstInfo c).value? (allowOpaque := true)
      | throwError "'{c}' has no proof term"
    lambdaTelescope v fun _ body => do
      let body := strip body
      let args := body.getAppArgs
      unless body.getAppFn.isConstOf ``Nat.rec && args.size ≥ 3 do
        throwError "'{c}' is not proved by `Nat.rec motive base step n`"
      let motive := args[0]!
      let base ← run_latexPP (mkApp motive (mkNatLit 0)).headBeta {}
      lambdaTelescope args[2]! fun xs sbody => do
        let ih := xs.back!
        let ihT ← run_latexPP (← instantiateMVars (← inferType ih)).headBeta {}
        let mut lines := #[s!"&\\text\{base: }\\ {base} \\quad \\text\{(both sides compute to the same value)}",
          s!"&\\text\{step, assuming }{ihT}:"]
        let mut first := true
        for l in transLeaves sbody do
          let t ← instantiateMVars (← inferType l)
          let some (_, a, b) := t.eq? | throwError "a step of the chain is not an equation"
          let w ← why l
          let just := if w.isEmpty then "" else " \\quad \\text{(" ++ w.replace "_" "\\_" ++ ")}"
          if first then
            lines := lines.push ((← run_latexPP a {}) ++ " &= " ++ (← run_latexPP b {}) ++ just)
            first := false
          else
            lines := lines.push ("&= " ++ (← run_latexPP b {}) ++ just)
        return "\\begin{aligned} " ++ " \\\\ ".intercalate lines.toList ++ " \\end{aligned}"
  logInfoAt tk m!"$${s}$$"

/-- The connectives as symbols, not words. -/
latex_pp_app_rules (const := And)
  | _, #[a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 35 ++ LatexData.rightAssocOp " \\land " 35 ++ b.protectLeft 35

latex_pp_app_rules (const := Or)
  | _, #[a, b] => do
    let a ← latexPP a
    let b ← latexPP b
    return a.protectRight 30 ++ LatexData.rightAssocOp " \\lor " 30 ++ b.protectLeft 30

latex_pp_rules (kind := const.False)
  | _ => return LatexData.atomString "\\bot"

latex_pp_rules (kind := const.True)
  | _ => return LatexData.atomString "\\top"

/-! ## `#math_rules`: an inductive proposition's introduction rules -/

open Meta in
/-- `#math_rules I`, for an inductive type `I`: each constructor as an inference
rule, its proof arguments above the line and the type it builds below. This is
Curry–Howard read off the declaration: the constructors of `And` are the
introduction rule for ∧. Arguments that are not proofs (such as the witness of
`Exists`) become free variables of the rule. -/
elab tk:"#math_rules " id:ident : command => do
  let c ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let s ← liftTermElabM do
    let .inductInfo info ← getConstInfo c
      | throwError "'{c}' is not an inductive type"
    if info.ctors.isEmpty then
      let t ← run_latexPP (← mkConstWithLevelParams c) {}
      return "\\text{no rule concludes } " ++ t ++ "\\text{: it has no constructors}"
    let rules ← info.ctors.mapM fun ctor => do
      let ctorC ← mkConstWithLevelParams ctor
      let t ← inferType ctorC
      forallTelescope t fun xs concl => do
        let fields := xs.extract info.numParams xs.size
        let mut prems : Array String := #[]
        let mut concl' := ""
        if ← isProp concl then
          -- a proposition: the proof arguments are the premises
          for x in fields do
            if ← isProof x then
              prems := prems.push (← run_latexPP (← inferType x) {})
          concl' ← run_latexPP concl {}
        else
          -- data: a typing rule, `x : T` for each field
          for x in fields do
            prems := prems.push ((← run_latexPP x {}) ++ " : " ++ (← run_latexPP (← inferType x) {}))
          concl' := (← run_latexPP (mkAppN ctorC xs) {}) ++ " : " ++ (← run_latexPP concl {})
        let concl := concl'
        let name := "\\mathrm{" ++ (ctor.toString.replace "_" "\\_") ++ "}"
        return "\\dfrac{" ++ " \\qquad ".intercalate prems.toList ++ "}{" ++ concl ++ "}\\;" ++ name
    return " \\qquad\\qquad ".intercalate rules
  logInfoAt tk m!"$${s}$$"

end NoMagicCompile.Math
