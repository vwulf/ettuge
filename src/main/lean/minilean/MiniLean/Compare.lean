import Lean
import MiniLean.DSL

/-!
# Compare: is this what we said we would prove?

MiniLean's counterpart of Lean's `lake comparator`. A *challenge* module states
what is to be proved, apart from any proof: it declares its own copies of the
types and definitions the statements mention, and freezes each statement with

* `mini_statement name (binders…) : statement`

which checks that the statement is a proposition and records it, unproved.

A *solution* module proves the theorems. In a third module that imports both,

* `#mini_compare Challenge.Module against Solution.Module`

rebuilds the two MiniLean environments separately, from the entries each module
(and, for the solution, everything it imports) saved, and fails unless, for
every frozen statement:

1. the solution has a theorem of that name, with the same universe parameters,
   whose stored statement is the frozen one, term for term (`Expr.eqv`);
2. every constant the statement depends on (definitions with their bodies,
   inductive types with their constructors and recursors, transitively) is
   declared identically in both environments.

It reads only what the kernel stored, so it does not depend on how the solution's
statement was displayed or elaborated. Like everything outside the kernel, it is
not trusted for soundness; it checks that the proved statement is the intended one.
-/

namespace MiniLean.Compare

open Lean Elab Command MiniLean.DSL
open MiniLean (Expr ConstInfo)

syntax (name := miniStatement) "mini_statement " ident mini_binder* " : " mini_term : command
syntax (name := miniCompare) "#mini_compare " ident " against " ident : command

@[command_elab miniStatement] def elabStatement : CommandElab := fun stx => do
  match stx with
  | `(mini_statement $n $bs* : $t) =>
    let type ← resolve stx (MiniLean.Raw.binders true (← toBinders bs) (← toRaw t))
    let l ← ok stx (← runM (MiniLean.ensureSort type))
    unless l.isZero do throwErrorAt stx "the statement is not a proposition"
    addEntry (.stmt (nameOf n) type)
  | _ => throwUnsupportedSyntax

/-- Same declaration, compared field by field; terms up to bound-variable names. -/
def same : ConstInfo → ConstInfo → Bool
  | .defn l t v, .defn l' t' v' => l == l' && t.eqv t' && v.eqv v'
  | .thm l t _, .thm l' t' _ => l == l' && t.eqv t'
  | .induct l t p i cs, .induct l' t' p' i' cs' =>
    l == l' && t.eqv t' && p == p' && i == i' && cs == cs'
  | .ctor l t ind k p f, .ctor l' t' ind' k' p' f' =>
    l == l' && t.eqv t' && ind == ind' && k == k' && p == p' && f == f'
  | .recursor l t ind p i cs e, .recursor l' t' ind' p' i' cs' e' =>
    l == l' && t.eqv t' && ind == ind' && p == p' && i == i' && cs == cs' && e == e'
  | _, _ => false

/-- The constants a term mentions. -/
partial def consts : Expr → List MiniLean.Name
  | .const n _ => [n]
  | .app f a => consts f ++ consts a
  | .lam _ t b | .pi _ t b => consts t ++ consts b
  | _ => []

/-- The constants a declaration depends on: its type, a definition's body, an
inductive type's constructors and recursor, a constructor's or recursor's type. -/
def deps (n : MiniLean.Name) : ConstInfo → List MiniLean.Name
  | .defn _ t v => consts t ++ consts v
  | .induct _ t _ _ cs => consts t ++ cs ++ [n ++ ".rec"]
  | .ctor _ t ind .. => consts t ++ [ind]
  | .recursor _ t ind .. => consts t ++ [ind]
  | c => consts c.type

/-- The MiniLean state saved by the given modules, in import order. -/
def stateOf (env : Lean.Environment) (mods : Array Lean.Name) : MiniLean.DSL.State := Id.run do
  let mut s : MiniLean.DSL.State := {}
  for m in env.header.moduleNames do
    if mods.contains m then
      if let some i := env.getModuleIdx? m then
        for e in PersistentEnvExtension.getModuleEntries stateExt env i do
          s := s.apply e
  return s

/-- A module and everything it imports. -/
partial def closure (env : Lean.Environment) (m : Lean.Name) (acc : Array Lean.Name := #[]) :
    Array Lean.Name := Id.run do
  if acc.contains m then return acc
  let mut acc := acc.push m
  if let some i := env.getModuleIdx? m then
    for imp in env.header.moduleData[i.toNat]!.imports do
      acc := closure env imp.module acc
  return acc

@[command_elab miniCompare] def elabCompare : CommandElab := fun stx => do
  match stx with
  | `(#mini_compare $c against $s) =>
    let env ← Lean.getEnv
    for m in [c.getId, s.getId] do
      unless (env.getModuleIdx? m).isSome do
        throwErrorAt stx s!"module '{m}' is not imported here"
    let ch := stateOf env #[c.getId]
    let sol := stateOf env (closure env s.getId)
    if ch.statements.isEmpty then throwErrorAt c "the challenge freezes no statements"
    let mut errors : Array String := #[]
    let mut checked : Array MiniLean.Name := #[]
    let mut todo : List MiniLean.Name := []
    for (n, t) in ch.statements do
      match (sol.env.find? n : Option ConstInfo) with
      | some (.thm lps t' _) =>
        if !lps.isEmpty then
          errors := errors.push s!"theorem '{n}': the solution's has universe parameters {lps}"
        else if !t.eqv t' then
          errors := errors.push s!"theorem '{n}': the statements differ"
      | some c => errors := errors.push s!"'{n}' is a {c.kind} in the solution, not a theorem"
      | none => errors := errors.push s!"the solution has no theorem '{n}'"
      todo := todo ++ consts t
    -- every constant the statements depend on, transitively
    while !todo.isEmpty do
      let n := todo.head!
      todo := todo.tail
      if checked.contains n then continue
      checked := checked.push n
      match (ch.env.find? n : Option ConstInfo), (sol.env.find? n : Option ConstInfo) with
      | some a, some b =>
        if !same a b then errors := errors.push s!"'{n}' is declared differently in the solution"
        todo := todo ++ deps n a
      | some _, none => errors := errors.push s!"the solution does not declare '{n}'"
      | none, _ => errors := errors.push s!"the challenge does not declare '{n}'"
    unless errors.isEmpty do
      throwErrorAt stx ("the solution does not prove the challenge:\n" ++ "\n".intercalate errors.toList)
    let names := checked.toList.mergeSort (· ≤ ·)
    logInfo s!"the solution proves the challenge\n\
      statements: {", ".intercalate (ch.statements.map (·.1))}\n\
      identical in both, with everything they depend on: {", ".intercalate names}"
  | _ => throwUnsupportedSyntax

end MiniLean.Compare
