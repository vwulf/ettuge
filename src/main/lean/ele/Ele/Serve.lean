import Ele.Service
import Std.Http.Server
import Std.Async.TCP

/-!
# Serve: answering HTTP calls, under a name

`Service "model"` in a row is speaking to the server called `model`. This is the other side:
a program with `Serve "model"` in its row is that server.

```lean
def hello : Nat → Pending [Serve "greeter"] Unit
  | 0 => .pure ()
  | n + 1 => do
    let some call ← Serve.next "greeter" | return
    discard <| Serve.reply "greeter" call.id { status := 200, body := "hello" }
    hello n
```

It takes the calls one at a time, in the order in which they came, and answers each when it likes: at once with `reply`,
or piece by piece with `begin`, `part` and `finish`. Several may be open at once. Answering is no right
to call anybody: on a cluster such a program's pod can be called on its port, and can start no
connection of its own (`Ele.Gate.starts`).

| Operation | Answers |
|---|---|
| `next` | the next call; waits for one. `none` when there will be no more |
| `poll` | the next call if one is waiting |
| `reply id response` | whether the call was still open |
| `begin id status headers`, `part id text`, `finish id` | the same. After `part` it says whether the caller is still there |

The HTTP is Lean's own (`Std.Http.Server`). `io` puts a limit on a call's length and on how many wait, and
tells those beyond it to come back later. It speaks plain HTTP, and does not ask who is calling.
-/

namespace Ele

inductive ServeOp (name : String) where
  | next (wait : Bool)
  | reply (id : Nat) (response : Http.Response)
  | begin (id : Nat) (status : Nat) (headers : List (String × String))
  | part (id : Nat) (text : String)
  | finish (id : Nat)

namespace Serve

/-- Somebody's request. -/
structure Call where
  id      : Nat
  method  : String
  /-- With its query, if it has one. -/
  path    : String
  /-- Names in lower case. -/
  headers : List (String × String) := []
  body    : String := ""
  deriving Repr, BEq, Inhabited

end Serve

/-- Being the server called `name`. -/
abbrev Serve (name : String) : Sig := { Op := ServeOp name, Ret := fun
  | .next _ => Option Serve.Call
  | .reply .. | .begin .. | .part .. | .finish _ => Bool }

namespace Serve
variable {es es' : List Sig} {α : Type}

def next (name : String) [Member (Serve name) es] : Pending es (Option Call) := send (Serve name) (.next true)
def poll (name : String) [Member (Serve name) es] : Pending es (Option Call) := send (Serve name) (.next false)
def reply (name : String) [Member (Serve name) es] (id : Nat) (r : Http.Response) : Pending es Bool := send (Serve name) (.reply id r)
def begin (name : String) [Member (Serve name) es] (id : Nat) (status : Nat := 200) (headers : List (String × String) := []) :
    Pending es Bool := send (Serve name) (.begin id status headers)
def part (name : String) [Member (Serve name) es] (id : Nat) (text : String) : Pending es Bool := send (Serve name) (.part id text)
def finish (name : String) [Member (Serve name) es] (id : Nat) : Pending es Bool := send (Serve name) (.finish id)

/-! ## For tests -/

/-- An answer, as the caller sees it. -/
structure Answer where
  status : Nat
  parts  : List String
  /-- Whether it is whole. -/
  ended  : Bool := false
  deriving Repr, BEq

structure Served where
  /-- The calls to come: before which operation each is there. -/
  calls   : List (Nat × Call)
  answers : List (Nat × Answer) := []
  /-- How many operations there have been. -/
  clock   : Nat := 0

private def Served.change (s : Served) (id : Nat) (f : Answer → Answer) : Served × Bool :=
  match s.answers.lookup id with
  | some a => if a.ended then (s, false) else ({ s with answers := s.answers.map fun (i, b) => (i, if i == id then f a else b) }, true)
  | none => (s, false)

private def Served.start (s : Served) (id : Nat) (a : Answer) : Served × Bool :=
  if (s.answers.lookup id).isSome then (s, false) else ({ s with answers := s.answers ++ [(id, a)] }, true)

/-- Each operation takes a tick. Waiting passes over the time until the next call. -/
def Served.step (s : Served) : (o : (Serve name).Op) → Served × (Serve name).Ret o
  | .next wait => match s.calls with
    | [] => ({ s with clock := s.clock + 1 }, none)
    | (t, c) :: rest =>
      if t ≤ s.clock || wait then ({ s with calls := rest, clock := max t s.clock + 1 }, some c) else ({ s with clock := s.clock + 1 }, none)
  | .reply id r => ({ s with clock := s.clock + 1 } : Served).start id { status := r.status, parts := [r.body], ended := true }
  | .begin id status _ => ({ s with clock := s.clock + 1 } : Served).start id { status, parts := [] }
  | .part id t => ({ s with clock := s.clock + 1 } : Served).change id fun a => { a with parts := a.parts ++ [t] }
  | .finish id => ({ s with clock := s.clock + 1 } : Served).change id fun a => { a with ended := true }

/-- Be called by `calls`, and say what each was answered. -/
def runWith {name : String} [Remove (Serve name) es es'] (calls : List (Nat × Call)) (x : Pending es α) : Pending es' (List (Nat × Answer) × α) :=
  Pending.handleS (e := Serve name) (fun (s : Served) a => .pure (s.answers, a)) (fun s o k => let (s', r) := s.step o; k s' r) { calls } x

/-! ## For real -/

/-- The longest request body, in bytes. -/
def longest : Nat := 2 ^ 20

/-- How many calls may be open or waiting. -/
def crowd : Nat := 128

instance : Nonempty (Std.Http.Response Std.Http.Body.Any) := ⟨Std.Http.Response.ok.body (.ofBody Std.Http.Body.Empty.mk)⟩

open Std.Http in
/-- What is known of a call that has no whole answer yet. -/
structure Open where
  answer : IO.Promise (Response Body.Any)
  /-- The pieces on their way, once it has begun. They are not held up by a slow caller. -/
  out : Option (Std.CloseableChannel String) := none
  gone : IO.Ref Bool

/-- A port that is being listened on. -/
structure Listener where
  port  : UInt16
  waiting : Std.CloseableChannel Call
  calls : IO.Ref (Std.HashMap Nat Open)

open Std.Http in
private def toBody (r : Http.Response) : Std.Async.Async (Response Body.Any) := do
  let b := Response.withStatus ((Status.ofCode none r.status.toUInt16).getD .internalServerError)
  let b := r.headers.foldl (fun b (k, v) => (b.header? k v).getD b) b
  let full ← Body.Full.ofString r.body
  return b.body (Body.Any.ofBody full)

open Std.Http Std.Async in
/-- What becomes of a request: it waits with the others until the program has answered it. -/
private def Listener.onRequest (l : Listener) (ids : IO.Ref Nat) (r : Request Body.Stream) : ContextAsync (Response Body.Any) := do
  let refuse (status : Nat) (why : String) : ContextAsync (Response Body.Any) :=
    toBody { status, body := why ++ "\n", headers := [("content-type", "text/plain")] ++ if status == 503 then [("retry-after", "1")] else [] }
  let some bytes ← (try some <$> (r.body.readAll (α := ByteArray) (maximumSize := some longest.toUInt64)) catch _ => pure none)
    | refuse 413 s!"a request may have {longest} bytes"
  let some body := String.fromUTF8? bytes | refuse 400 "not text"
  let id ← ids.modifyGet fun n => (n, n + 1)
  let mine : Open := { answer := ← IO.Promise.new, gone := ← IO.mkRef false }
  unless ← l.calls.modifyGet fun m => if m.size < crowd then (true, m.insert id mine) else (false, m) do
    return ← refuse 503 "too many calls are waiting"
  let headers := r.line.headers.toList.map fun (k, v) => ((toString k).toLower, toString v)
  let sent ← EIO.toBaseIO <| l.waiting.sync.send { id, method := toString r.line.method, path := toString r.line.uri, headers, body }
  if let .error _ := sent then
    l.calls.modify (·.erase id)
    return ← refuse 503 "closing"
  match ← await mine.answer.result? with
  | some a => return a
  | none => refuse 500 "no answer"

open Std.Http Std.Net in
/-- Listen on `port`, on every address of this machine, or with `only` on its inner one. -/
def listen (port : UInt16) (only : Bool := false) : IO Listener := do
  let l : Listener := { port, waiting := ← Std.CloseableChannel.new, calls := ← IO.mkRef {} }
  let ids ← IO.mkRef 0
  let addr : SocketAddress := .v4 { addr := if only then .ofParts 127 0 0 1 else .ofParts 0 0 0 0, port }
  let server ← (Server.serve addr (Server.Handler.ofFn (l.onRequest ids))
    { maxConnections := 2 * crowd, maxBodySize := longest, serverName := none }).block
  let port := match server.localAddr with | some a => a.port | none => port
  return { l with port }

/-- Take no more calls. Those that are waiting are still handed out. -/
def Listener.close (l : Listener) : IO Unit := do discard <| EIO.toBaseIO l.waiting.sync.close

open Std.Http Std.Async in
/-- Perform `Serve` with a port that is listened on. -/
def io {name : String} (l : Listener) : (o : (Serve name).Op) → IO ((Serve name).Ret o)
  | .next true => do Interrupt.wait (← l.waiting.recv)
  | .next false => l.waiting.tryRecv
  | .reply id r => do
    let some o := ← l.calls.modifyGet fun m => (m[id]?, m.erase id) | return false
    if o.out.isSome then return false
    o.answer.resolve (← (toBody r).block)
    return true
  | .begin id status headers => do
    let some o := (← l.calls.get)[id]? | return false
    if o.out.isSome then return false
    let out ← Std.CloseableChannel.new
    l.calls.modify (·.insert id { o with out := some out })
    let rec pump (s : Body.Stream) : Nat → Std.Async.Async Unit
      | 0 => pure ()
      | n + 1 => do
        let some t ← await (← out.recv) | return
        try s.send (Chunk.ofByteArray t.toUTF8) catch e => o.gone.set true; throw e
        pump s n
    let body ← (Body.stream fun s => pump s (2 ^ 62)).block
    let b := Response.withStatus ((Status.ofCode none status.toUInt16).getD .internalServerError)
    let b := headers.foldl (fun b (k, v) => (b.header? k v).getD b) b
    o.answer.resolve (b.body (Body.Any.ofBody body))
    return true
  | .part id t => do
    let some { out := some out, gone, .. } := (← l.calls.get)[id]? | return false
    if ← gone.get then return false
    unless t.isEmpty do discard <| EIO.toBaseIO (out.sync.send t)
    return true
  | .finish id => do
    let some { out := some out, gone, .. } := ← l.calls.modifyGet fun m => (m[id]?, m.erase id) | return false
    discard <| EIO.toBaseIO out.sync.close
    return !(← gone.get)

private def twoCalls : Pending [Serve "a"] (List Bool) := do
  let some one ← next "a" | return []
  let early ← poll "a"
  let some two ← next "a" | return []
  let a ← begin "a" one.id
  let b ← part "a" one.id "hel"
  let c ← reply "a" two.id { status := 404, body := two.path }
  let d ← part "a" one.id "lo"
  let e ← finish "a" one.id
  -- All is said.
  let f ← finish "a" one.id
  let g ← part "a" one.id "!"
  let h ← reply "a" two.id { status := 200, body := "" }
  return [early.isNone, a, b, c, d, e, f, g, h, (← next "a").isNone]

#guard ((twoCalls |> runWith (name := "a") (es' := []) [(0, { id := 7, method := "GET", path := "/" }), (9, { id := 8, method := "GET", path := "/x" })]).run) ==
  ([(7, { status := 200, parts := ["hel", "lo"], ended := true }), (8, { status := 404, parts := ["/x"], ended := true })],
   [true, true, true, true, true, true, false, false, false, true])

/-- Tells a container on which of its ports it answers as whom: pairs of a name and a port. -/
def envVar : String := "ELE_SERVES"

/-- Listen where the container of this program (`Ele.Sealed`) was told that the service `name` is expected. What takes long, such as
reading a model's weights, is best done before: a pod counts as ready once its port answers. -/
def inside (name : String) : IO Listener := do
  let some t := ← IO.getEnv envVar | throw <| IO.userError s!"nobody said on which port the service {name} is"
  let some port := ((Service.readPairs t).toOption.bind (·.lookup name)).bind (·.toNat?)
    | throw <| IO.userError s!"{envVar} does not say on which port the service {name} is"
  listen port.toUInt16

end Serve
end Ele
