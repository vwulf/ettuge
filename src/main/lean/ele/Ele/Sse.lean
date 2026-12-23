import Ele.Http

/-!
# Server-Sent Events

LLM APIs stream their answers, and MCP's HTTP transport answers, as
Server-Sent Events: lines of `field: value`, with a blank line ending each
event. `Sse.feed` reads one line at a time, so events can be acted on while
the response is still arriving; it follows the WHATWG rules:

- `data:` lines add a line to the event's data; `event:` names it; `id:` sets
  its id. One space after the colon is dropped.
- A line starting with `:` is a comment (servers send them to keep a
  connection open).
- A blank line dispatches the event, if it has any data; an unfinished event
  at the end of the stream is dropped.

`Http.foldSse` opens a request and folds its events.
-/

namespace Ele

namespace Sse

structure Event where
  /-- The event's type: `message` unless an `event:` line names one. -/
  event : String := "message"
  data  : String
  id    : Option String := none
  deriving BEq, Repr

/-- An event being read. -/
structure State where
  event : String := ""
  data  : List String := []
  id    : Option String := none
  deriving BEq, Repr

/-- Read one line. Gives the next state, and the event the line completes. -/
def feed (st : State) (line : String) : State × Option Event :=
  if line.isEmpty then
    if st.data.isEmpty then ({}, none)
    else ({}, some { event := if st.event.isEmpty then "message" else st.event,
                     data := "\n".intercalate st.data, id := st.id })
  else if line.startsWith ":" then (st, none)
  else
    let (field, value) := match line.splitOn ":" with
      | [f] => (f, "")
      | f :: rest =>
        let v := ":".intercalate rest
        (f, if v.startsWith " " then (v.drop 1).toString else v)
      | [] => ("", "")
    match field with
    | "data"  => ({ st with data := st.data ++ [value] }, none)
    | "event" => ({ st with event := value }, none)
    | "id"    => ({ st with id := some value }, none)
    | _       => (st, none)

/-- All the complete events in a text. -/
def parse (text : String) : List Event :=
  let rec go : State → List String → List Event
    | _, [] => []
    | st, l :: ls =>
      let (st', ev) := feed st l
      ev.toList ++ go st' ls
  go {} (Http.bodyLines text)

/-- Write events as a stream: the inverse of `parse` for events whose fields
have no line breaks. -/
def render (evs : List Event) : String :=
  String.join <| evs.map fun e =>
    (if e.event == "message" then "" else s!"event: {e.event}\n") ++
    (match e.id with | some i => s!"id: {i}\n" | none => "") ++
    String.join ((e.data.splitOn "\n").map (s!"data: {·}\n")) ++ "\n"

/-- A comment line leaves the event being read as it was. -/
theorem feed_comment (st : State) (rest : String) :
    feed st (":" ++ rest) = (st, none) := by
  have h1 : (":" ++ rest).isEmpty = false := by
    simp [String.append_eq_empty_iff]
  have h2 : (":" ++ rest).startsWith ":" = true := by simp
  simp [feed, h1, h2]

end Sse

namespace Http

variable {es : List Sig} {σ : Type}

/-- Open a request and fold its Server-Sent Events, as they arrive. `step`
can stop early with `.done`. Gives the state it got to, and the failure that
ended it, if one did: a refused request (then the state is `init`), or a
stream cut part way. -/
def foldSseTo [Member Http es] (req : Request) (init : σ)
    (step : σ → Sse.Event → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (σ × Option HttpError) := do
  match ← openStream req with
  | .error e => pure (init, some e)
  | .ok o =>
    let ((acc, _), e) ← foldOpenTo o.stream ((init, ({} : Sse.State))) (fun (acc, st) line =>
      match Sse.feed st line with
      | (st', none)    => pure (.yield (acc, st'))
      | (st', some ev) => do
        match ← step acc ev with
        | .yield acc' => pure (.yield (acc', st'))
        | .done acc'  => pure (.done (acc', st'))) fuel
    pure (acc, e)

/-- `foldSseTo` for a caller with no use for part of a stream: the final
state, or the failure. -/
def foldSse [Member Http es] (req : Request) (init : σ)
    (step : σ → Sse.Event → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except HttpError σ) := do
  match ← foldSseTo req init step fuel with
  | (acc, none) => pure (.ok acc)
  | (_, some e) => pure (.error e)

end Http

/-! ## Checks -/

#guard Sse.parse "data: hello\n\n" == [{ data := "hello" }]
#guard Sse.parse ": keep-alive\nevent: delta\ndata: a\ndata: b\nid: 7\n\ndata: x\n" ==
  [{ event := "delta", data := "a\nb", id := some "7" }]
#guard Sse.parse "data:{\"k\": 1}\r\n\r\n" == [{ data := "{\"k\": 1}" }]
#guard let evs : List Sse.Event := [{ data := "one" }, { event := "e", data := "two\nthree", id := some "9" }]
  Sse.parse (Sse.render evs) == evs

end Ele
