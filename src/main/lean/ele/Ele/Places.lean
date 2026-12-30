import Ele.Dataset
import Lean.Data.Json

/-!
# Places: what the names in a row stand for

A program says `Dataset "wiki"`. Where that is differs from one machine to the
next, so a file says it, named by `ELE_PLACES`:

```json
{"datasets": {
  "wiki": {"here": "/srv/wiki", "cluster": {"claim": "shared", "folder": "wiki"}},
  "news": {"cluster": {"claim": "news"}}}}
```

`here` is a folder of this machine, for a program in a container of its own.
`cluster` is a Kubernetes volume claim, and a folder in it, or all of it if none
is given. The claim is made by whoever runs the cluster.

A name that a program needs and the file lacks stops it from starting. A dataset
that lies inside another is refused: a program that may read the outer one could read both,
though its row names one.
-/

namespace Ele

open Lean (Json ToJson FromJson)

/-- What Kubernetes takes as a name, and short enough to add to. -/
def nameOk (s : String) : Bool :=
  !s.isEmpty && s.length ≤ 40 && s.toList.all (fun c => c.isDigit || c == '-' || ('a' ≤ c && c ≤ 'z')) &&
    !s.startsWith "-" && !s.endsWith "-"

#guard nameOk "my-app2"
#guard !nameOk "My app" && !nameOk "-x" && !nameOk "" && !nameOk "a/b" && !nameOk ".."

/-- A dataset on a cluster. -/
structure Shared where
  name   : String
  claim  : String
  /-- In the claim's volume, with no `..` in it. Empty is all of it. -/
  folder : String := ""
  deriving Repr, BEq, ToJson, FromJson

/-- What the file says. -/
structure Places where
  /-- Each dataset's name and its folder on this machine. -/
  here    : List (String × String) := []
  cluster : List Shared := []
  deriving Repr, BEq, Inhabited

namespace Places

def envVar : String := "ELE_PLACES"

/-- The first of `names` that `there` lacks. -/
def missing (names there : List String) : Option String := names.find? (!there.contains ·)

/-- **If none is missing, all are there.** -/
theorem missing_none {names there : List String} (h : missing names there = none) : ∀ n ∈ names, n ∈ there := by
  intro n hn
  have := List.find?_eq_none.1 h n hn
  simpa using this

/-- Two different entries of which one holds the other. -/
def overlap (l : List (String × List String)) : Option (String × String) :=
  l.findSome? fun (n, a) => (l.find? fun (m, b) => n != m && a.isPrefixOf b).map fun (m, _) => (n, m)

private def only (what : String) (keys : List String) (j : Json) : Except String (List (String × Json)) := do
  let o ← (j.getObj?).mapError fun _ => s!"{what} should be an object"
  let l := o.toList
  if let some (k, _) := l.find? fun (k, _) => !keys.contains k then throw s!"{what} has {repr k}, which means nothing here"
  return l

private def string (what : String) (j : Json) : Except String String := j.getStr?.mapError fun _ => s!"{what} should be a string"

private def folder (what : String) (j : Json) : Except String (List String) := do
  let s ← string what j
  let some segs := Files.Path.normalize s | throw s!"{what} climbs out with '..': {repr s}"
  return segs

def parse (text : String) : Except String Places := do
  let top ← only "the file" ["datasets"] (← Json.parse text)
  let some sets := top.lookup "datasets" | return {}
  let sets := (← (sets.getObj?).mapError fun _ => "datasets should be an object").toList
  let mut here := []
  let mut cluster := []
  for (n, j) in sets do
    unless nameOk n do throw s!"not a name for a dataset: {repr n}"
    for (k, j) in ← only n ["here", "cluster"] j do
      if k == "here" then
        unless (← string s!"{n}: here" j).startsWith "/" do throw s!"{n}: here should begin with a /"
        here := here ++ [(n, ← folder s!"{n}: here" j)]
      else
        let l ← only s!"{n}: cluster" ["claim", "folder"] j
        let some claim := l.lookup "claim" | throw s!"{n}: cluster has no claim"
        let claim ← string s!"{n}: claim" claim
        unless nameOk claim do throw s!"{n}: not a name for a claim: {repr claim}"
        let segs ← match l.lookup "folder" with
          | some f => folder s!"{n}: folder" f
          | none => pure []
        cluster := cluster ++ [(n, claim, segs)]
  for l in [here, cluster.map fun (n, c, segs) => (n, c :: segs)] do
    if let some (a, b) := overlap l then throw s!"the dataset {b} lies inside {a}, so who may read {a} could read both"
  return { here := here.map fun (n, segs) => (n, "/" ++ Files.Path.render segs)
           cluster := cluster.map fun (n, claim, segs) => { name := n, claim, folder := Files.Path.render segs } }

/-- The file that `ELE_PLACES` names. `need` are the datasets it is wanted for. -/
def load (need : List String) : IO Places := do
  if need.isEmpty then return {}
  let some file := (← IO.getEnv envVar).filter (!·.isEmpty)
    | throw <| IO.userError s!"this program reads {", ".intercalate need}: name the file that says where that is in {envVar}"
  match parse (← IO.FS.readFile file) with
  | .ok p => return p
  | .error e => throw <| IO.userError s!"{file}: {e}"

/-- Stop if one of `need` is not in `there`. -/
def require (need there : List String) (whither : String) : IO Unit := do
  if let some n := missing need there then
    throw <| IO.userError s!"the row names the dataset {n}, and {envVar} does not say where it is {whither}"

section Examples
private def says (s : String) : Option Places := (parse s).toOption
#guard says "{\"datasets\":{\"wiki\":{\"here\":\"/srv//wiki/\",\"cluster\":{\"claim\":\"shared\",\"folder\":\"a/wiki\"}},\"news\":{\"cluster\":{\"claim\":\"news\"}}}}" ==
  some { here := [("wiki", "/srv/wiki")], cluster := [{ name := "news", claim := "news" }, { name := "wiki", claim := "shared", folder := "a/wiki" }] }
private def one (cluster : String) := says ("{\"datasets\":{\"a\":{\"cluster\":{\"claim\":\"c\",\"folder\":\"x\"}},\"b\":{\"cluster\":" ++ cluster ++ "}}}")
#guard (one "{\"claim\":\"c\",\"folder\":\"xy\"}").isSome && (one "{\"claim\":\"d\",\"folder\":\"x\"}").isSome
-- The same folder, one inside it, and the whole claim that holds it.
#guard (one "{\"claim\":\"c\",\"folder\":\"x\"}").isNone && (one "{\"claim\":\"c\",\"folder\":\"x/y\"}").isNone && (one "{\"claim\":\"c\"}").isNone
#guard (one "{\"claim\":\"c\",\"folder\":\"../y\"}").isNone && (one "{\"claim\":\"c\",\"foldr\":\"y\"}").isNone && (one "{\"folder\":\"y\"}").isNone
#guard missing ["wiki", "news"] ["wiki"] == some "news"
end Examples

end Places
end Ele
