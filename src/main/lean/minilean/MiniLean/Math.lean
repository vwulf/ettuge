import MiniLean.DSL

/-!
# `#mini_math` and `#mini_rules`: MiniLean's declarations, as mathematics

The companion pages print MiniLean's terms as MiniLean writes them, with no
notation: `mul two (sumTo n)`. These two commands show the same declarations
the way a mathematician would read them, typeset with KaTeX:

* `#mini_math c`: a theorem's statement; for a definition by `Nat.rec`, the
  two equations that ι-reduction gives it (the `zero` case and the `succ`
  case); for other definitions, `c ≔ value`.
* `#mini_rules I`: an inductive type's constructors as inference rules.

The reading is fixed and small: `add` is `+`, `mul` is `·`, `NatEq` and `Eq`
are `=`, `Nat.zero` is `0`, `Nat.succ x` is `x + 1`, a definition whose value
is a numeral (`two`) is that numeral, and `sumTo n` is `∑_{i=1}^{n} i`.
Everything else is written by name. The terms themselves are MiniLean's own,
from its environment; only the printing is new.

Both print `$$ … $$` LaTeX as an info message, which `leantex.js` typesets.
Nothing in MiniLean depends on this file.
-/

namespace MiniLean.Math

/-- Escape `_` for LaTeX. -/
def esc (s : String) : String := s.replace "_" "\\_"

/-- A name in roman type. -/
def rm (s : String) : String := "\\mathrm{" ++ esc s ++ "}"

/-- `n` if `e` is a numeral: `Nat.zero`, `Nat.succ` of one, or a definition whose value is one. -/
partial def numeral? (env : MiniLean.Env) : Expr → Option Nat
  | .const "Nat.zero" [] => some 0
  | .app (.const "Nat.succ" []) a => (· + 1) <$> numeral? env a
  | .const n [] => match env.find? n with
    | some (.defn _ _ v) => numeral? env v
    | _ => none
  | _ => none

/-- A binder name not already in `ctx`. -/
def fresh (x : String) (ctx : List String) : String :=
  let x := if x == "_" then "x" else x
  if !ctx.contains x then x
  else (List.range 100).map (fun i => x ++ "_" ++ toString (i + 1)) |>.find? (!ctx.contains ·) |>.getD x

/-- LaTeX for `e`, with the bound variables named by `ctx` (innermost first),
and its precedence: 100 for an atom, then 70 `·`, 65 `+`, 50 `=`, 25 `→`, 0 binders. -/
partial def tex (env : MiniLean.Env) (ctx : List String) (e : Expr) : String × Nat :=
  if let some n := numeral? env e then (toString n, 100) else
  match e with
  | .bvar i => (ctx[i]?.getD s!"\\#{i}", 100)
  | .fvar id => (s!"?{id}", 100)
  | .sort l =>
    if Level.isEquiv l .zero then (rm "Prop", 100)
    else if Level.isEquiv l (.succ .zero) then (rm "Type", 100)
    else (rm "Sort" ++ "\\ " ++ toString l, 100)
  | .const "Nat" [] => ("\\mathbb{N}", 100)
  | .const n _ => (rm n, 100)
  | .lam x t b =>
    let x := fresh x ctx
    (s!"({x} : {(tex env ctx t).1}) \\mapsto {(tex env (x :: ctx) b).1}", 0)
  | .pi x t b =>
    if b.hasLooseBVarAt 0 then
      let x := fresh x ctx
      (s!"\\forall {x} : {(tex env ctx t).1},\\ {(tex env (x :: ctx) b).1}", 0)
    else
      (s!"{paren 26 (tex env ctx t)} \\to {paren 25 (tex env ("_" :: ctx) b)}", 25)
  | .app .. =>
    let f := e.getAppFn
    let args := e.getAppArgs
    let arg (i : Nat) := tex env ctx args[i]!
    match f, args.size with
    | .const "add" [], 2 => (s!"{paren 65 (arg 0)} + {paren 66 (arg 1)}", 65)
    | .const "mul" [], 2 => (s!"{paren 70 (arg 0)} \\cdot {paren 71 (arg 1)}", 70)
    | .const "NatEq" [], 2 => (s!"{paren 51 (arg 0)} = {paren 51 (arg 1)}", 50)
    | .const "Eq" _, 3 => (s!"{paren 51 (arg 1)} = {paren 51 (arg 2)}", 50)
    | .const "Nat.succ" [], 1 => (s!"{paren 65 (arg 0)} + 1", 65)
    | .const "sumTo" [], 1 => (s!"\\sum_\{i=1}^\{{(arg 0).1}} i", 65)
    | _, _ =>
      let fs := paren 100 (tex env ctx f)
      (fs ++ "\\left(" ++ ", ".intercalate (args.toList.map fun a => (tex env ctx a).1) ++ "\\right)", 100)
where
  paren (p : Nat) : String × Nat → String
    | (s, q) => if q < p then "\\left(" ++ s ++ "\\right)" else s

/-- Open `n` leading λ-binders: their names (outermost first) and the body. -/
def openLams (ctx : List String) : Expr → List String × List String × Expr
  | .lam x _ b =>
    let x := fresh x ctx
    let (xs, ctx', body) := openLams (x :: ctx) b
    (x :: xs, ctx', body)
  | e => ([], ctx, e)

/-- The display for a declaration. -/
def mathOf (env : MiniLean.Env) (n : String) (c : ConstInfo) : String :=
  match c with
  | .defn _ _ v =>
    let (xs, ctx, body) := openLams [] v
    let call (args : List String) := if args.isEmpty then rm n else
      rm n ++ "\\left(" ++ ", ".intercalate args ++ "\\right)"
    let args := body.getAppArgs
    match body.getAppFn, args.size, (args[3]? : Option Expr) with
    | .const "Nat.rec" _, 4, some (.bvar j) =>
      -- `Nat.rec motive z s x` on a parameter `x`: the ι-rules give two equations.
      let i := xs.length - 1 - j
      let z := (tex env ctx args[1]!).1
      match args[2]! with
      | .lam k _ (.lam _ _ sb) =>
        let k := fresh k ctx
        let callAt (s : String) := call (xs.set i s)
        let ih := callAt k
        let step := (tex env (ih :: k :: ctx) sb).1
        "\\begin{aligned} " ++ callAt "0" ++ " &= " ++ z ++ " \\\\ " ++
          callAt (k ++ " + 1") ++ " &= " ++ step ++ " \\end{aligned}"
      | _ => call xs ++ " \\coloneqq " ++ (tex env ctx body).1
    | _, _, _ => call xs ++ " \\coloneqq " ++ (tex env ctx body).1
  | .thm _ t _ => (tex env [] t).1
  | c => rm n ++ " : " ++ (tex env [] c.type).1

/-- The constructors of the inductive type `n`, as inference rules. -/
def rulesOf (env : MiniLean.Env) (n : String) : Except String String := do
  let some (.induct _ ty numParams _ ctors) := env.find? n | throw s!"'{n}' is not a MiniLean inductive type"
  -- the inductive type lives in `Prop` if its type ends in `Prop`
  let rec target : Expr → Expr
    | .pi _ _ b => target b
    | e => e
  let isProp := match target ty with
    | .sort l => Level.isEquiv l .zero
    | _ => false
  let rules ← ctors.mapM fun ctor => do
    let some cinfo := env.find? ctor | throw s!"unknown constructor '{ctor}'"
    -- walk the Π-binders: the first `numParams` are the parameters, the rest the fields
    let rec go (i : Nat) (ctx : List String) (fields : List String) (prems : List String) :
        Expr → List String × List String × List String × Expr
      | .pi x t b =>
        let x := fresh x ctx
        if i < numParams then go (i + 1) (x :: ctx) fields prems b
        else
          let prem := if isProp then (tex env ctx t).1 else x ++ " : " ++ (tex env ctx t).1
          go (i + 1) (x :: ctx) (fields ++ [x]) (prems ++ [prem]) b
      | e => (ctx, fields, prems, e)
    let (ctx, fields, prems, concl) := go 0 [] [] [] cinfo.type
    let concl := (tex env ctx concl).1
    let concl := if isProp then concl else
      (if fields.isEmpty then rm ctor else rm ctor ++ "\\left(" ++ ", ".intercalate fields ++ "\\right)") ++
        " : " ++ concl
    return "\\dfrac{" ++ " \\qquad ".intercalate prems ++ "}{" ++ concl ++ "}\\;" ++ rm ctor
  return " \\qquad\\qquad ".intercalate rules

open Lean Elab Command MiniLean.DSL

/-- `#mini_math c`: a MiniLean declaration, as mathematics. -/
elab tk:"#mini_math " id:ident : command => do
  let n := nameOf id
  let s ← getState
  let some c := s.env.find? n | throwErrorAt id s!"unknown MiniLean constant '{n}'"
  logInfoAt tk m!"$${mathOf s.env n c}$$"

/-- `#mini_rules I`: an inductive type's constructors, as inference rules. -/
elab tk:"#mini_rules " id:ident : command => do
  match rulesOf (← getState).env (nameOf id) with
  | .ok r => logInfoAt tk m!"$${r}$$"
  | .error e => throwErrorAt id e

/-- `#mini_math_index "file.js"`: every `mini_def`, `mini_theorem` and
`mini_inductive`, with the module that declared it, as `#mini_math` (for an
inductive type, `#mini_rules`) shows it, written as
`window.MINI_MATH = {name: [module, latex]}` for the module pages. -/
elab "#mini_math_index " out:str : command => do
  let env ← Lean.getEnv
  let s ← getState
  let mut entries : Array (String × Json) := #[]
  for mod in env.header.moduleNames do
    let some idx := env.getModuleIdx? mod | continue
    for e in PersistentEnvExtension.getModuleEntries stateExt env idx do
      let .decl n c := e | continue
      let tex? := match c with
        | .defn .. | .thm .. => some (mathOf s.env n c)
        | .induct .. => (rulesOf s.env n).toOption
        | _ => none
      if let some tex := tex? then
        entries := entries.push (n, Json.arr #[Json.str mod.toString, Json.str tex])
  IO.FS.writeFile out.getString s!"window.MINI_MATH = {(Json.mkObj entries.toList).compress};\n"
  logInfo m!"wrote {entries.size} entries to {out.getString}"

end MiniLean.Math
