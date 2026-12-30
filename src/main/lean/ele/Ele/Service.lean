import Ele.Http
import Lean.Data.Json
import Std.Async.UDP

/-!
# Service: HTTP to one server, by name

`Http` in a row is the whole network. A program that asks a model server questions
does not need that. It needs one server, and here the server's name is in the type:

```lean
def ask : Pending [Service "model", Console] Unit := do
  match ← Service.attempt "model" { url := "/v1/models" } with
  | .ok r => Console.println r.body
  | .error e => Console.println (repr e).pretty
```

This program can speak to `model`, and has no operation that speaks to another server.
`Ele.Perms` reads the names off the row, and on a cluster `Ele.Sealed` lets the pod
send to those services and nowhere else (`Ele.Gate`).

A request's `url` is a path. If there is a scheme and a host in front of it, they are
dropped, and the request goes to the named service all the same (`aim_there`). So a
program written with `Http`, such as an LLM client, can be run on a service unchanged:

```lean
program |> LLM.via OpenAI.provider cfg |> Service.via "model"
```

Where the service is, the file named by `ELE_PLACES` says (`Ele.Places`).
-/

namespace Ele

inductive ServiceOp (name : String) where
  | ask (o : HttpOp)

/-- Speaking HTTP to the service called `name`, with all that `Http` can do: requests and streams. -/
abbrev Service (name : String) : Sig := { Op := ServiceOp name, Ret := fun | .ask o => Http.Ret o }

namespace Service
variable {es es' : List Sig} {α : Type}

/-- Send a request, and get the response or why there is none. -/
def attempt (name : String) [Member (Service name) es] (req : Http.Request) : Pending es (Except HttpError Http.Response) :=
  (send (Service name) (.ask (.send req))).bind fun r => .pure (Http.check r)

/-- Run a program that uses `Http` on this one service. -/
def via (name : String) [Remove Http es es'] [Member (Service name) es'] (x : Pending es α) : Pending es' α :=
  x.handle (e := Http) .pure fun o k => (send (Service name) (.ask o)).bind k

/-! ## Handlers -/

/-- What follows the scheme and the host of a URL, without the slash it begins with. -/
def pathOf (url : String) : String :=
  let rest := match url.splitOn "://" with
    | before :: after@(_ :: _) => if before.contains '/' then url else (("://".intercalate after).dropWhile (· != '/')).toString
    | _ => url
  if rest.startsWith "/" then (rest.drop 1).toString else rest

/-- The same path at `there`, an address and a port. -/
def aim (there url : String) : String := "http://" ++ there ++ "/" ++ pathOf url

/-- **Whatever URL the program gives, the request is to `there`.** -/
theorem aim_there (there url : String) : ∃ path, aim there url = "http://" ++ there ++ "/" ++ path := ⟨_, rfl⟩

#guard aim "10.0.0.1:80" "http://localhost:8080/v1/chat?x=http://a/b" == "http://10.0.0.1:80/v1/chat?x=http://a/b"
#guard aim "h" "/a" == "http://h/a" && aim "h" "a" == "http://h/a" && aim "h" "https://other" == "http://h/" && aim "h" "" == "http://h/"
#guard aim "h" "/a?u=http://b/c" == "http://h/a?u=http://b/c" && aim "h" "@other/x" == "http://h/@other/x"

/-- Answer with a pure function, as `Http.runWith` does: for tests. -/
def runWith {name : String} [Remove (Service name) es es'] (f : Http.Request → Except HttpError Http.Response)
    (x : Pending es α) : Pending es' α :=
  Pending.handleS (e := Service name) (fun _ a => .pure a)
    (fun (st : Http.Served) o k => match o with | .ask o => let (st', r) := st.step f o; k st' r) {} x

-- A program written with `Http`, run on a service.
#guard (((Http.attempt (es := [Http, Service "m"]) { url := "http://x/a" }).bind fun r => .pure (r.toOption.map (·.body))) |>
  via (es' := [Service "m"]) "m" |> runWith (name := "m") fun r => .ok { status := 200, body := "got " ++ pathOf r.url }).run == some "got a"

/-- Speak to it for real, at `there`. -/
def at_ {name : String} (there : String) (s : Http.Streams) : (o : (Service name).Op) → IO ((Service name).Ret o)
  | .ask (.send r) => Http.io s (.send { r with url := aim there r.url })
  | .ask (.openStream r) => Http.io s (.openStream { r with url := aim there r.url })
  | .ask (.next i) => Http.io s (.next i)
  | .ask (.read i) => Http.io s (.read i)
  | .ask (.close i) => Http.io s (.close i)

/-- Where a container is told each of its services is: pairs of a name and an address with a port. -/
def envVar : String := "ELE_SERVICES"

open Lean (Json) in
def pairsJson (l : List (String × String)) : String := (Lean.toJson (l.map fun (a, b) => [a, b])).compress

open Lean (Json) in
def readPairs (text : String) : Except String (List (String × String)) := do
  let l : List (List String) ← Lean.fromJson? (← Json.parse text)
  l.mapM fun | [a, b] => .ok (a, b) | _ => .error "not a pair"

#guard (readPairs (pairsJson [("a", "x y"), ("b", "")])).toOption == some [("a", "x y"), ("b", "")]

/-- What the container was told. -/
def told : IO (List (String × String)) := do
  let some t := ← IO.getEnv envVar | return []
  match readPairs t with
  | .ok l => return l
  | .error e => throw <| IO.userError s!"{envVar}: {e}"

/-- The handler of a program in its container (`Ele.Sealed`), for the service where it was told that it is. -/
def io (name : String) (s : Http.Streams) : IO ((o : (Service name).Op) → IO ((Service name).Ret o)) := do
  let some there := (← told).lookup name | throw <| IO.userError s!"nobody said where the service {name} is"
  return at_ there s

/-! ## Looking before starting -/

open Std.Net in
/-- Whether a datagram can leave this machine, to an address that is set aside for examples and has
nobody behind it. The kernel answers at once: a filter or a missing route is an error to the sender. -/
def leaks : IO Bool := do
  try
    let s ← Std.Async.UDP.Socket.mk
    let some addr := IPv4Addr.ofString "192.0.2.1" | return true
    (s.send "?".toUTF8 (some (.v4 { addr, port := 9 }))).block
    return true
  catch _ => return false

/-- What is wrong with the network, if the row has `names` and not `Http`. -/
def check (names : List String) : IO (Option String) := do
  let there ← told
  if let some n := names.find? fun n => (there.lookup n).isNone then return some s!"nobody said where the service {n} is"
  if ← leaks then return some "the network is open, and the program did not ask for that"
  return none

end Service
end Ele
