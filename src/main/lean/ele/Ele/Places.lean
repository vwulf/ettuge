import Ele.Dataset
import Lean.Data.Json

/-!
# Places: what the names in a row stand for

A program says `Dataset "wiki"`. Where that is differs from one machine to the
next, so a file says it, named by `ELE_PLACES`:

```json
{"datasets": {
  "wiki": {"here": "/srv/wiki", "cluster": {"claim": "shared", "folder": "wiki"}},
  "news": {"cluster": {"claim": "news"}}},
 "services": {
  "model": {"cluster": {"service": "llama", "port": 8080}}},
 "secrets": {
  "model-key": {"cluster": {"secret": "llama", "key": "token"}}}}
```

`here` is a folder of this machine, for a program in a container of its own.
`cluster` is a Kubernetes volume claim, and a folder in it, or all of it if none
is given. The claim is made by whoever runs the cluster.

For a `Service` it is a Kubernetes Service and one of its ports. That a program can be held to
one service on this machine, outside a cluster, is not possible yet.

For a `Secret` it is a Kubernetes Secret and one of the keys in it, and on a cluster only, too. The
file says where a secret is, and never what it is.

A name that a program needs and the file lacks stops it from starting. A dataset
that lies inside another is refused: a program that may read the outer one could read both,
though its row names one. So are two names for one service or one secret.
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

/-- A service on a cluster. -/
structure Served where
  name    : String
  /-- The Kubernetes Service. -/
  service : String
  port    : Nat
  deriving Repr, BEq

/-- A secret on a cluster: where it is, and not what it is. -/
structure Held where
  name   : String
  /-- The Kubernetes Secret. -/
  secret : String
  /-- Which of the texts in it. -/
  key    : String
  deriving Repr, BEq, ToJson, FromJson

/-- What Kubernetes takes as a key in a Secret, and is a file's name. -/
def keyOk (s : String) : Bool :=
  !s.isEmpty && s.length ≤ 100 && s.toList.all (fun c => c.isAlphanum || c == '-' || c == '_' || c == '.') && !s.startsWith ".."

#guard keyOk "tls.key" && keyOk ".env" && !keyOk ".." && !keyOk "a/b" && !keyOk "" && !keyOk "é"

/-- What the file says. -/
structure Places where
  /-- Each dataset's name and its folder on this machine. -/
  here    : List (String × String) := []
  cluster : List Shared := []
  services : List Served := []
  secrets : List Held := []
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

private def parseServices (j : Json) : Except String (List Served) := do
  let mut found : List Served := []
  for (n, j) in (← (j.getObj?).mapError fun _ => "services should be an object").toList do
    unless nameOk n do throw s!"not a name for a service: {repr n}"
    let some j := (← only n ["cluster"] j).lookup "cluster" | throw s!"{n} has no place on a cluster"
    let l ← only s!"{n}: cluster" ["service", "port"] j
    let some service := l.lookup "service" | throw s!"{n}: cluster has no service"
    let service ← string s!"{n}: service" service
    unless nameOk service do throw s!"{n}: not a name for a service: {repr service}"
    let some port := (l.lookup "port").bind (·.getNat?.toOption) | throw s!"{n}: cluster has no port"
    unless 0 < port && port < 65536 do throw s!"{n}: not a port: {port}"
    if let some o := found.find? fun o => o.service == service && o.port == port then
      throw s!"{o.name} and {n} are the same service, so who may reach one could reach both"
    found := found ++ [{ name := n, service, port }]
  return found

private def parseSecrets (j : Json) : Except String (List Held) := do
  let mut found : List Held := []
  for (n, j) in (← (j.getObj?).mapError fun _ => "secrets should be an object").toList do
    unless nameOk n do throw s!"not a name for a secret: {repr n}"
    -- What stands here may be a key that somebody put in by mistake, so no message repeats it.
    let some j := (← (only n ["cluster"] j).mapError fun _ => s!"{n} should have a cluster, and nothing else").lookup "cluster"
      | throw s!"{n} has no place on a cluster"
    let l ← (only n ["secret", "key"] j).mapError fun _ => s!"{n}: cluster should have a secret and a key, and nothing else"
    let some secret := (l.lookup "secret").bind (·.getStr?.toOption) | throw s!"{n}: cluster has no secret"
    let some key := (l.lookup "key").bind (·.getStr?.toOption) | throw s!"{n}: cluster has no key"
    unless nameOk secret do throw s!"{n}: secret should be the name of a Kubernetes Secret"
    unless keyOk key do throw s!"{n}: key should be the name of a key in it"
    if let some o := found.find? fun o => o.secret == secret && o.key == key then
      throw s!"{o.name} and {n} are the same secret, so who is given one is given both"
    found := found ++ [{ name := n, secret, key }]
  return found

def parse (text : String) : Except String Places := do
  let top ← only "the file" ["datasets", "services", "secrets"] (← Json.parse text)
  let services ← match top.lookup "services" with
    | some j => parseServices j
    | none => pure []
  let secrets ← match top.lookup "secrets" with
    | some j => parseSecrets j
    | none => pure []
  let some sets := top.lookup "datasets" | return { services, secrets }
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
  return { services, secrets, here := here.map fun (n, segs) => (n, "/" ++ Files.Path.render segs)
           cluster := cluster.map fun (n, claim, segs) => { name := n, claim, folder := Files.Path.render segs } }

/-- The file that `ELE_PLACES` names. `need` are the datasets, services and secrets it is wanted for. -/
def load (need : List String) : IO Places := do
  if need.isEmpty then return {}
  let some file := (← IO.getEnv envVar).filter (!·.isEmpty)
    | throw <| IO.userError s!"this program needs {", ".intercalate need}: name the file that says where that is in {envVar}"
  match parse (← IO.FS.readFile file) with
  | .ok p => return p
  | .error e => throw <| IO.userError s!"{file}: {e}"

/-- Stop if one of `need` is not in `there`. -/
def require (need there : List String) (whither : String) (what : String := "dataset") : IO Unit := do
  if let some n := missing need there then
    throw <| IO.userError s!"the row names the {what} {n}, and {envVar} does not say where it is {whither}"

section Examples
private def says (s : String) : Option Places := (parse s).toOption
#guard says "{\"datasets\":{\"wiki\":{\"here\":\"/srv//wiki/\",\"cluster\":{\"claim\":\"shared\",\"folder\":\"a/wiki\"}},\"news\":{\"cluster\":{\"claim\":\"news\"}}}}" ==
  some { here := [("wiki", "/srv/wiki")], cluster := [{ name := "news", claim := "news" }, { name := "wiki", claim := "shared", folder := "a/wiki" }] }
private def one (cluster : String) := says ("{\"datasets\":{\"a\":{\"cluster\":{\"claim\":\"c\",\"folder\":\"x\"}},\"b\":{\"cluster\":" ++ cluster ++ "}}}")
#guard (one "{\"claim\":\"c\",\"folder\":\"xy\"}").isSome && (one "{\"claim\":\"d\",\"folder\":\"x\"}").isSome
-- The same folder, one inside it, and the whole claim that holds it.
#guard (one "{\"claim\":\"c\",\"folder\":\"x\"}").isNone && (one "{\"claim\":\"c\",\"folder\":\"x/y\"}").isNone && (one "{\"claim\":\"c\"}").isNone
#guard (one "{\"claim\":\"c\",\"folder\":\"../y\"}").isNone && (one "{\"claim\":\"c\",\"foldr\":\"y\"}").isNone && (one "{\"folder\":\"y\"}").isNone
private def served (l : String) := says ("{\"services\":{" ++ l ++ "}}")
private def at_ (n s : String) (port : String := "80") := s!"\"{n}\":\{\"cluster\":\{\"service\":\"{s}\",\"port\":{port}}}"
#guard served (at_ "model" "llama" "8080") == some { services := [{ name := "model", service := "llama", port := 8080 }] }
#guard (served (at_ "a" "s" ++ "," ++ at_ "b" "s" "81")).isSome && (served (at_ "a" "s" ++ "," ++ at_ "b" "s")).isNone
#guard (served (at_ "a" "s" "0")).isNone && (served (at_ "a" "s" "65536")).isNone && (served (at_ "a" "s t")).isNone && (served "\"a\":{}").isNone
private def held (l : String) := parse ("{\"secrets\":{" ++ l ++ "}}")
private def in_ (n s k : String) := s!"\"{n}\":\{\"cluster\":\{\"secret\":\"{s}\",\"key\":\"{k}\"}}"
#guard (held (in_ "a" "s" "k")).toOption == some { secrets := [{ name := "a", secret := "s", key := "k" }] }
#guard (held (in_ "a" "s" "k" ++ "," ++ in_ "b" "s" "l")).toBool && !(held (in_ "a" "s" "k" ++ "," ++ in_ "b" "s" "k")).toBool
#guard !(held (in_ "a" "s" "../k")).toBool
-- A key put into the file by mistake is not repeated.
#guard [in_ "a" "Sk 123" "k", in_ "a" "s" "Sk 123", "\"a\":\"Sk 123\"", "\"a\":{\"Sk 123\":1}", "\"a\":{\"cluster\":{\"Sk 123\":1}}"].all fun t =>
  match held t with | .ok _ => false | .error e => (e.splitOn "123").length == 1
#guard missing ["wiki", "news"] ["wiki"] == some "news"
end Examples

end Places
end Ele
