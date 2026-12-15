import Lean

/-!
# JSON Schema for Lean types

A model is told the shape of a typed answer, or of a tool's arguments, as a
JSON Schema. kyo-ai derives these from Scala types with ZIO Schema; here
`deriving JsonSchema` does it for structures and enumerations, next to
Lean's own `deriving ToJson, FromJson`, so the schema, the encoder and the
decoder all come from one type:

```lean
/-- A search leaf's answer. -/
structure Finding where
  /-- Whether this text contains the answer. -/
  found  : Bool
  /-- The answer, if found. -/
  answer : String
  deriving ToJson, FromJson, JsonSchema
```

Doc comments become `description`s, which is how kyo-ai's `@doc` reaches the
model. An `Option` field is not `required`, matching the derived `FromJson`,
which reads a missing field as `none`. An enumeration (constructors without
arguments) is a string with an `enum` of the constructor names, as the derived
`ToJson` writes it.
-/

namespace EleAi

open Lean

/-- The JSON Schema of a type. -/
class JsonSchema (α : Type) where
  schema : Json

namespace JsonSchema

/-- The schema of `α`. -/
def of (α : Type) [JsonSchema α] : Json := schema (α := α)

/-- Add a description to a schema object. -/
def describe (j : Json) : Option String → Json
  | none => j
  | some d => match j with
    | .obj kvs => .obj (kvs.insert "description" (.str d))
    | j => j

/-- A field's schema, with its doc comment as a description. -/
def field (α : Type) [JsonSchema α] (doc : Option String) : Json := describe (of α) doc

/-- An object with the given properties, all of `required` required, and no
others allowed (as OpenAI's strict mode asks). -/
def object (props : List (String × Json)) (required : List String) (doc : Option String := none) : Json :=
  describe (Json.mkObj [
    ("type", "object"),
    ("properties", Json.mkObj props),
    ("required", toJson required),
    ("additionalProperties", false)]) doc

/-- A string that is one of `names`. Each name's doc comment, if any, is
listed in the description. -/
def enum (names : List (String × Option String)) (doc : Option String := none) : Json :=
  let docs := names.filterMap fun (n, d) => d.map (s!"`{n}`: {·}")
  let desc := match doc, docs with
    | d, [] => d
    | none, ds => some ("; ".intercalate ds)
    | some d, ds => some (d ++ " " ++ "; ".intercalate ds)
  describe (Json.mkObj [("type", "string"), ("enum", toJson (names.map (·.1)))]) desc

instance : JsonSchema String := ⟨Json.mkObj [("type", "string")]⟩
instance : JsonSchema Bool := ⟨Json.mkObj [("type", "boolean")]⟩
instance : JsonSchema Nat := ⟨Json.mkObj [("type", "integer"), ("minimum", 0)]⟩
instance : JsonSchema Int := ⟨Json.mkObj [("type", "integer")]⟩
instance : JsonSchema Float := ⟨Json.mkObj [("type", "number")]⟩
/-- Any JSON value. -/
instance : JsonSchema Json := ⟨Json.mkObj []⟩
instance [JsonSchema α] : JsonSchema (List α) := ⟨Json.mkObj [("type", "array"), ("items", of α)]⟩
instance [JsonSchema α] : JsonSchema (Array α) := ⟨Json.mkObj [("type", "array"), ("items", of α)]⟩
/-- An optional value has its value's schema; the field holding it is not
required. -/
instance [JsonSchema α] : JsonSchema (Option α) := ⟨of α⟩

end JsonSchema

/-! ## `deriving JsonSchema` -/

namespace JsonSchema.Deriving

open Lean Elab Command Meta

/-- The instance for a structure: one property per field. -/
def forStructure (declName : Name) : CommandElabM Unit := do
  let env ← getEnv
  let ctor := getStructureCtor env declName
  let fields ← liftTermElabM do
    forallTelescopeReducing ctor.type fun args _ => args.mapM fun a => do
      let ty ← inferType a
      let n := (← a.fvarId!.getDecl).userName
      let tyStx ← PrettyPrinter.delab ty
      let doc ← findDocString? env (declName ++ n)
      pure (n.toString, tyStx, ty.isAppOf ``Option, doc.map String.trimAscii |>.map (·.toString))
  let entries ← fields.mapM fun (n, ty, _, doc) => do
    let docStx : Term ← match doc with
      | some d => `(some $(quote d))
      | none => `(none)
    `(($(quote n), EleAi.JsonSchema.field $ty $docStx))
  let required := (fields.filter (!·.2.2.1)).map (·.1) |>.toList
  let typeDoc ← findDocString? env declName
  let typeDocStx : Term ← match typeDoc with
    | some d => `(some $(quote d.trimAscii.toString))
    | none => `(none)
  let cmd ← `(instance : EleAi.JsonSchema $(mkCIdent declName) :=
    ⟨EleAi.JsonSchema.object [$entries,*] $(quote required) $typeDocStx⟩)
  elabCommand cmd

/-- The instance for an enumeration: a string naming a constructor. -/
def forEnum (declName : Name) (ctors : List Name) : CommandElabM Unit := do
  let env ← getEnv
  let names ← ctors.mapM fun c => do
    let doc ← findDocString? env c
    let docStx : Term ← match doc with
      | some d => `(some $(quote d.trimAscii.toString))
      | none => `(none)
    `(($(quote c.componentsRev.head!.toString), $docStx))
  let typeDoc ← findDocString? env declName
  let typeDocStx : Term ← match typeDoc with
    | some d => `(some $(quote d.trimAscii.toString))
    | none => `(none)
  let cmd ← `(instance : EleAi.JsonSchema $(mkCIdent declName) :=
    ⟨EleAi.JsonSchema.enum [$names.toArray,*] $typeDocStx⟩)
  elabCommand cmd

def handler (declNames : Array Name) : CommandElabM Bool := do
  let #[declName] := declNames | return false
  let env ← getEnv
  let some (.inductInfo ind) := env.find? declName | return false
  if ind.numParams != 0 || ind.numIndices != 0 then return false
  if isStructure env declName then
    forStructure declName
    return true
  let ctors ← ind.ctors.filterM fun c => do
    let some (.ctorInfo ci) := env.find? c | return false
    pure (ci.numFields == 0)
  if ctors.length == ind.ctors.length then
    forEnum declName ind.ctors
    return true
  return false

initialize registerDerivingHandler ``JsonSchema handler

end JsonSchema.Deriving

end EleAi
