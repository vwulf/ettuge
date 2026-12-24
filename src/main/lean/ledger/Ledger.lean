import Lean
import Ledger.Claim

/-!
# The ledger, as Lean commands

Each package of the stack has a file of claims (`EleLedger.lean` and so on), which
its build compiles. A claim is a sentence for people and what stands behind it:

```
area "Ele, fibers"
claim "Every program on the pure scheduler comes to a stop" proved Ele.Trace.traced_ends
claim "A timeout as a race of fibers ends by its deadline" tested exe "ele-props/ele-props"
claim "Lean's tasks do what their documentation says" trusted "they are not Lean code"
claim "`Http` over TLS and real networks" open "the checks use plain HTTP"

paper "ele-paper"
result "Theorem 11.5" "Progress" proved Ele.Trace.traced_ends Ele.Trace.turn
```

`proved` takes names of theorems, not strings. The file does not compile if a name
is wrong, if it is not a theorem, or if its proof uses `sorry` or an axiom beyond
Lean's three. Two exceptions have to be written out, and the page shows them:

* `(by_def f)`: the definition itself is the evidence, as when Lean accepts a
  recursion because it ends. It must not be `partial` or `unsafe`.
* `(native t "why")`: the proof, or one inside the definition `t`, also trusts compiled code (`native_decide`).

What the sentence says and what the theorem says is for a reader to compare.
`Export.lean` writes a compiled file's claims to `exported/`. `Main.lean` makes the page
from those and checks what the packages cannot: the workflows and the papers.
-/

open Lean Elab Command

namespace Ledger

initialize claims : SimplePersistentEnvExtension Claim (Array Claim) ←
  registerSimplePersistentEnvExtension {
    addEntryFn := Array.push
    addImportedFn := fun _ => #[]
  }

/-- The area or paper that the claims after it belong to, and which it is. -/
initialize place : EnvExtension (Option (Bool × String)) ← registerEnvExtension (pure none)

declare_syntax_cat proofItem (behavior := both)
syntax ident : proofItem
syntax "(" &"by_def" ident ")" : proofItem
syntax "(" &"native" ident str ")" : proofItem

declare_syntax_cat testItem (behavior := both)
syntax &"exe" str : testItem
syntax &"step" str (str)? : testItem
syntax &"guard" str : testItem

declare_syntax_cat behind (behavior := both)
syntax &"proved" (ppSpace proofItem)+ : behind
syntax &"tested" (ppSpace testItem)+ : behind
/-- Argued on paper, not in Lean. -/
syntax &"argued" str : behind
syntax &"trusted" str : behind
syntax "open " str : behind

/-- The claims after this are about `name`. -/
syntax (name := areaCmd) "area " str : command
/-- The results after this are the paper's, `src/main/tex/name/name.tex`. -/
syntax (name := paperCmd) "paper " str : command
/-- A claim about the current area. -/
syntax (name := claimCmd) "claim " str ppSpace behind : command
/-- A numbered statement of the current paper. -/
syntax (name := resultCmd) "result " str ppSpace str ppSpace behind : command

/-- The evidence that a constant is, or an error at its name. -/
def proof (id : Ident) (byDef : Bool) (native : Option String) : CommandElabM Evidence := do
  let n ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let env ← getEnv
  let some info := env.find? n | throwErrorAt id "unknown constant '{n}'"
  let isTheorem ← liftTermElabM (Meta.isProp info.type)
  if byDef || (native.isSome && !isTheorem) then
    unless info matches .defnInfo { safety := .safe, .. } do
      throwErrorAt id "'{n}' is not a definition that Lean accepts as total"
  else
    unless isTheorem do
      throwErrorAt id "'{n}' is not a theorem; if the definition itself is the evidence, write (by_def {n})"
  let axioms ← liftCoreM <| collectAxioms n
  if axioms.contains ``sorryAx then throwErrorAt id "the proof of '{n}' uses sorry"
  let extra := axioms.filter fun a => !#[``propext, ``Classical.choice, ``Quot.sound].contains a
  let compiled := extra.filter fun a => (a.toString.splitOn "._native.native_decide.").length > 1
  if native.isNone then
    unless extra.isEmpty do throwErrorAt id "'{n}' depends on the axioms {extra}"
  else
    unless extra == compiled do throwErrorAt id "'{n}' depends on the axioms {extra}"
    if extra.isEmpty then throwErrorAt id "'{n}' does not trust compiled code: write its name alone"
  let some i := env.getModuleIdxFor? n | throwErrorAt id "'{n}' is declared in the ledger itself"
  return .proof n.toString env.header.moduleNames[i.toNat]!.toString native

def proofItem : TSyntax `proofItem → CommandElabM Evidence
  | `(proofItem| $id:ident) => proof id false none
  | `(proofItem| (by_def $id)) => proof id true none
  | `(proofItem| (native $id $why)) => proof id false why.getString
  | _ => throwUnsupportedSyntax

def testItem : TSyntax `testItem → CommandElabM Evidence
  | `(testItem| exe $s) =>
    match s.getString.splitOn "/" with
    | [p, n] => return .exe p n
    | _ => throwErrorAt s "write \"package/executable\""
  | `(testItem| step $w $[$s]?) => return .step w.getString ((s.map (·.getString)).getD "")
  | `(testItem| guard $s) => return .guard s.getString
  | _ => throwUnsupportedSyntax

def behind : TSyntax `behind → CommandElabM (Mark × Array Evidence × String)
  | `(behind| proved $ps*) => return (.proved, ← ps.mapM proofItem, "")
  | `(behind| tested $ts*) => return (.tested, ← ts.mapM testItem, "")
  | `(behind| argued $s) => return (.argued, #[], s.getString)
  | `(behind| trusted $s) => return (.trusted, #[], s.getString)
  | `(behind| open $s) => return (.«open», #[], s.getString)
  | _ => throwUnsupportedSyntax

def add (number : Option String) (text : String) (b : TSyntax `behind) : CommandElabM Unit := do
  let some (isPaper, place) := place.getState (← getEnv) | throwError "say first which `area` or `paper` this is about"
  if isPaper != number.isSome then
    throwError "a paper has results (`result \"Theorem 1.2\" …`), an area has claims (`claim …`)"
  let (mark, evidence, note) ← behind b
  modifyEnv (claims.addEntry · { place, number, text, mark, evidence, note })

elab_rules : command
  | `(area $s) => modifyEnv (place.setState · (some (false, s.getString)))
  | `(paper $s) => modifyEnv (place.setState · (some (true, s.getString)))
  | `(claim $s $b) => add none s.getString b
  | `(result $n $s $b) => add (some n.getString) s.getString b

/-- The claims that the module `m` makes. -/
def claimsOf (env : Environment) (m : Name) : Array Claim :=
  match env.getModuleIdx? m with
  | some i => claims.getModuleEntries env i
  | none => #[]

end Ledger
