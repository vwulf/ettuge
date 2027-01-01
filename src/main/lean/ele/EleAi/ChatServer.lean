import EleAi.LLM
import Ele.Serve
import Ele.Perms

/-!
# ChatServer: answering chat completions

`EleAi.Providers` asks a model over the OpenAI-compatible chat API. This is the other end of the wire: `serve` is a
server of that API, as an ordinary program. What writes the text is the effect `Talker`, whose handler is some model
(`lmproof-cluster` has SmolLM2 on MLX). So the same server runs in a test with a pretend one.

| Request | Answer |
|---|---|
| `POST /v1/chat/completions` | the completion, or with `stream` its pieces as they are written |
| `GET /v1/models` | the model's name |
| `GET /health` | `ok` |

Several callers share the model. Each one that is being answered has a seat, and the model goes one step further with all of them at
once, so a short answer does not wait for a long one to end. Further calls wait for a seat. A caller that hangs up during a stream loses its seat.

What the server does not do it refuses, rather than answer something else: tools, pictures, more than one
answer, and a temperature other than 0, since a `Talker` writes the likeliest token.
-/

namespace EleAi

open Lean Ele

/-! ## The model -/

structure Talker.Started where
  /-- The model's name for the text that it has begun. -/
  id : Nat
  promptTokens : Nat
  deriving Repr, BEq

/-- A token more. -/
structure Talker.Step where
  /-- What it adds. It may be nothing, when a character is made of several tokens, or the prompt is still being read. -/
  text : String
  /-- Why the text ends here, if it does: `stop` or `length`. -/
  ended : Option String := none
  /-- Whether there was a token, or only the end. -/
  token : Bool := true
  deriving Repr, BEq, Inhabited

inductive TalkerOp (weights : String) where
  | start (messages : List (String × String)) (most : Nat)
  /-- One step more for each of these. A model may do them in one pass. -/
  | steps (ids : List Nat)
  | drop (id : Nat)

/-- A model that continues conversations, with its weights in the dataset `weights`. -/
abbrev Talker (weights : String) : Sig := { Op := TalkerOp weights, Ret := fun
  | .start .. => Except String Talker.Started
  | .steps _ => List (Except String Talker.Step)
  | .drop _ => Unit }

/-- It reads its weights, and that is all it needs. -/
instance {weights : String} : Needs (Talker weights) :=
  ⟨{ data := [weights] }, fun _ => { data := [weights] }, fun _ => Perms.le_refl _⟩

namespace Talker
variable {es es' : List Sig} {α : Type}

def start (weights : String) [Member (Talker weights) es] (messages : List (String × String)) (most : Nat) : Pending es (Except String Started) :=
  send (Talker weights) (.start messages most)
/-- The answers are in the order of the texts. -/
def steps (weights : String) [Member (Talker weights) es] (ids : List Nat) : Pending es (List (Except String Step)) := send (Talker weights) (.steps ids)
def drop (weights : String) [Member (Talker weights) es] (id : Nat) : Pending es Unit := send (Talker weights) (.drop id)

/-- A pretend model. It repeats the last message a word at a time, each word a token, and knows only its texts' rest. -/
structure Parrot where
  next : Nat := 0
  texts : List (Nat × List String × Nat) := []

def Parrot.step (p : Parrot) (id : Nat) : Parrot × Except String Step := match p.texts.lookup id with
  | none => (p, .error "no such text")
  | some ([], _) => (p, .ok { text := "", ended := some "stop", token := false })
  | some (w :: ws, left) =>
    let text := if ws.isEmpty then w else w ++ " "
    ({ p with texts := p.texts.map fun (i, t) => (i, if i == id then (ws, left - 1) else t) },
      .ok { text, ended := if left ≤ 1 then some "length" else none })

def Parrot.steps (p : Parrot) : List Nat → Parrot × List (Except String Step)
  | [] => (p, [])
  | id :: ids =>
    let (p, r) := p.step id
    let (p, rs) := p.steps ids
    (p, r :: rs)

def Parrot.answer {weights : String} (p : Parrot) : (o : (Talker weights).Op) → Parrot × (Talker weights).Ret o
  | .start messages most =>
    let words := ((messages.getLast?.map (·.2)).getD "").splitOn " "
    if most = 0 then (p, .error "no room for an answer") else
    ({ next := p.next + 1, texts := p.texts ++ [(p.next, words, most)] }, .ok { id := p.next, promptTokens := words.length })
  | .steps ids => p.steps ids
  | .drop id => ({ p with texts := p.texts.filter (·.1 != id) }, ())

def runParrot {weights : String} [Remove (Talker weights) es es'] (x : Pending es α) : Pending es' (Parrot × α) :=
  Pending.handleS (e := Talker weights) (fun (p : Parrot) a => .pure (p, a)) (fun p o k => let (p', r) := p.answer o; k p' r) {} x

/-- The same as a handler for a real run. -/
def parrot {weights : String} (state : IO.Ref Parrot) (o : (Talker weights).Op) : IO ((Talker weights).Ret o) :=
  state.modifyGet fun p => let (p', r) := p.answer o; (r, p')

end Talker

/-! ## The wire -/

namespace ChatServer

/-- What a request asks for. -/
structure Ask where
  /-- Each with its role. -/
  messages : List (String × String)
  most     : Option Nat := none
  stream   : Bool := false
  /-- At the end of a stream, say how many tokens there were. -/
  usage    : Bool := false
  deriving Repr, BEq

private def has (j : Json) (k : String) : Option Json := match j.getObjVal? k with
  | .ok .null | .error _ => none
  | .ok v => some v

private def textOf (j : Json) : Except String String := match j with
  | .str s => .ok s
  | .arr parts => do
    let texts ← parts.toList.mapM fun p => do
      unless ((p.getObjVal? "type").bind (·.getStr?)).toOption == some "text" do throw "a message may only have text"
      (← p.getObjVal? "text").getStr?
    return String.join texts
  | _ => .error "a message needs content"

def Ask.parse (body : String) : Except String Ask := do
  let j ← (Json.parse body).mapError (s!"not JSON: {·}")
  let some messages := has j "messages" | throw "there are no messages"
  let messages ← (← messages.getArr?).toList.mapM fun m => do
    let role ← (← m.getObjVal? "role").getStr?
    unless ["system", "user", "assistant"].contains role do throw s!"no message can be from {repr role} here"
    return (role, ← textOf ((has m "content").getD .null))
  if messages.isEmpty then throw "there are no messages"
  if let some (.arr ts) := has j "tools" then unless ts.isEmpty do throw "this model has no tools"
  if let some n := has j "n" then unless n == (1 : Nat) do throw "one answer to each request"
  if let some t := has j "temperature" then
    unless (t.getNum?.toOption.any (·.mantissa == 0)) do throw "this model writes the likeliest token each time: the temperature can only be 0"
  let most ← (((has j "max_completion_tokens").orElse fun _ => has j "max_tokens").mapM fun (n : Json) => n.getNat?).mapError fun _ => "max_tokens should be a number"
  if most == some 0 then throw "max_tokens should be 1 or more"
  let flag (j : Json) (k : String) : Except String Bool := match has j k with
    | none => .ok false
    | some v => v.getBool?.mapError fun _ => s!"{k} should be true or false"
  return { messages, most, stream := ← flag j "stream", usage := ← flag ((has j "stream_options").getD (Json.mkObj [])) "include_usage" }

/-- An answer that is being written. -/
structure Seat where
  /-- The caller. -/
  call   : Nat
  /-- The model's name for the text. -/
  id     : Nat
  ask    : Ask
  prompt : Nat
  /-- How many tokens so far. -/
  tokens : Nat := 0
  /-- The text so far, unless it has been sent already. -/
  text   : String := ""
  deriving Repr, BEq

def Seat.usage (s : Seat) : Json := Json.mkObj
  [("prompt_tokens", toJson s.prompt), ("completion_tokens", toJson s.tokens), ("total_tokens", toJson (s.prompt + s.tokens))]

private def frame (s : Seat) (model kind : String) (choices : List Json) (more : List (String × Json) := []) : Json := Json.mkObj <|
  [("id", .str s!"chatcmpl-{s.call}"), ("object", .str kind), ("created", toJson (0 : Nat)), ("model", .str model), ("choices", .arr choices.toArray)] ++ more

/-- The whole answer. -/
def Seat.whole (s : Seat) (model why : String) : Http.Response :=
  { status := 200, headers := [("content-type", "application/json")]
    body := (frame s model "chat.completion" [Json.mkObj [("index", toJson (0 : Nat)), ("finish_reason", .str why),
      ("message", Json.mkObj [("role", .str "assistant"), ("content", .str s.text)])]] [("usage", s.usage)]).compress }

def event (j : Json) : String := s!"data: {j.compress}\n\n"

/-- One piece of a stream. -/
def Seat.piece (s : Seat) (model : String) (delta : List (String × Json)) (why : Option String := none) : String :=
  event (frame s model "chat.completion.chunk" [Json.mkObj [("index", toJson (0 : Nat)), ("delta", Json.mkObj delta), ("finish_reason", toJson why)]])

/-- What ends one. -/
def Seat.last (s : Seat) (model why : String) : String :=
  s.piece model [] (some why) ++ (if s.ask.usage then event (frame s model "chat.completion.chunk" [] [("usage", s.usage)]) else "") ++ "data: [DONE]\n\n"

def refusal (status : Nat) (why : String) : Http.Response :=
  { status, headers := [("content-type", "application/json")]
    body := (Json.mkObj [("error", Json.mkObj [("message", .str why), ("type", .str (if status < 500 then "invalid_request_error" else "server_error"))])]).compress }

/-! ## The server -/

structure Settings where
  /-- What the model is called. -/
  model : String
  /-- How many are answered at once. -/
  seats : Nat := 4
  /-- The most tokens in an answer, also if the request names no number. -/
  most  : Nat := 256

section
variable {es : List Sig} (name weights : String) [Member (Serve name) es] [Member (Talker weights) es] (c : Settings)

/-- Look at a call. It is answered at once, or gets a seat. -/
def admit (call : Serve.Call) : Pending es (Option Seat) := do
  let refuse (status : Nat) (why : String) : Pending es (Option Seat) := do
    discard <| Serve.reply name call.id (refusal status why)
    return none
  match call.method, (call.path.splitOn "?").headD "" with
  | "GET", "/health" =>
    discard <| Serve.reply name call.id { status := 200, body := "ok\n", headers := [("content-type", "text/plain")] }
    return none
  | "GET", "/v1/models" =>
    let models := Json.mkObj [("object", .str "list"), ("data", .arr #[Json.mkObj [("id", .str c.model), ("object", .str "model")]])]
    discard <| Serve.reply name call.id { status := 200, headers := [("content-type", "application/json")], body := models.compress }
    return none
  | "POST", "/v1/chat/completions" =>
    match Ask.parse call.body with
    | .error e => refuse 400 e
    | .ok ask =>
      match ← Talker.start weights ask.messages (min c.most (ask.most.getD c.most)) with
      | .error e => refuse 400 e
      | .ok t =>
        let seat : Seat := { call := call.id, id := t.id, ask, prompt := t.promptTokens }
        if ask.stream then
          discard <| Serve.begin name call.id 200 [("content-type", "text/event-stream"), ("cache-control", "no-cache")]
          discard <| Serve.part name call.id (seat.piece c.model [("role", .str "assistant"), ("content", .str "")])
        return some seat
  | _, _ => refuse 404 s!"there is no {call.method} {call.path}"

/-- Pass on what a step gave. `none` once the answer has ended, or nobody listens any more. -/
def write (s : Seat) (step : Except String Talker.Step) : Pending es (Option Seat) := do
  let gone : Pending es (Option Seat) := do Talker.drop weights s.id; return none
  match step with
  | .error e =>
    if s.ask.stream then
      -- What was sent cannot be taken back. Without its last line a stream counts as cut short.
      discard <| Serve.part name s.call (event (Json.mkObj [("error", Json.mkObj [("message", .str e)])]))
      discard <| Serve.finish name s.call
    else discard <| Serve.reply name s.call (refusal 500 e)
    gone
  | .ok t =>
    let s := { s with tokens := s.tokens + t.token.toNat, text := if s.ask.stream then "" else s.text ++ t.text }
    let listening ← if s.ask.stream && !t.text.isEmpty then Serve.part name s.call (s.piece c.model [("content", .str t.text)]) else .pure true
    match t.ended with
    | none => if listening then return some s else
        discard <| Serve.finish name s.call
        gone
    | some why =>
      if s.ask.stream then
        discard <| Serve.part name s.call (s.last c.model why)
        discard <| Serve.finish name s.call
      else discard <| Serve.reply name s.call (s.whole c.model why)
      gone

def writeEach : List Seat → List (Except String Talker.Step) → Pending es (List Seat)
  | [], _ => .pure []
  | s :: rest, steps => do
    let s ← write name weights c s (steps.head?.getD (.error "the model gave no answer"))
    let rest ← writeEach rest steps.tail
    return s.toList ++ rest

/-- One step for all seats. -/
def round (seats : List Seat) : Pending es (List Seat) := do
  let steps ← Talker.steps weights (seats.map (·.id))
  writeEach name weights c seats steps

/-- Answer calls until there are no more, or for `n` turns. With a seat free it looks for a call first, and waits for one only if nobody
is being answered. -/
def serve : (n : Nat) → (seats : List Seat := []) → Pending es Unit
  | 0, _ => .pure ()
  | n + 1, seats => do
    let call ← if seats.length < max 1 c.seats then (if seats.isEmpty then Serve.next name else Serve.poll name) else .pure none
    match call with
    | some call =>
      let seat ← admit name weights c call
      serve n (seats ++ seat.toList)
    | none => if seats.isEmpty then return () else
      let seats ← round name weights c seats
      serve n seats

end

/-! ## Examples -/

section Examples
private def post (id : Nat) (body : String) : Serve.Call := { id, method := "POST", path := "/v1/chat/completions", body }
private def asks (text more : String) : String := "{\"messages\":[{\"role\":\"user\",\"content\":\"" ++ text ++ "\"}]" ++ more ++ "}"

private def run (calls : List (Nat × Serve.Call)) (seats : Nat := 4) : List (Nat × Serve.Answer) × Nat :=
  let x : Pending [Serve "m", Talker "w"] Unit := serve "m" "w" { model := "parrot", seats, most := 5 } 1000
  let (parrot, answers, _) := (x |> Serve.runWith (name := "m") (es' := [Talker "w"]) calls |> Talker.runParrot (weights := "w") (es' := [])).run
  (answers, parrot.texts.length)

private def text (a : Serve.Answer) : Option String :=
  match Json.parse (String.join a.parts) with
  | .ok j => ((j.getObjVal? "choices").bind (·.getArrVal? 0) |>.bind (·.getObjVal? "message") |>.bind (·.getObjVal? "content") |>.bind (·.getStr?)).toOption
  | .error _ => none

-- Two callers and two seats: each gets its own text, and the model keeps neither.
#guard let (a, left) := run [(0, post 1 (asks "a b c" "")), (0, post 2 (asks "d e" ""))]
  a.map (fun (i, a) => (i, a.status, a.ended, text a)) == [(2, 200, true, some "d e"), (1, 200, true, some "a b c")] && left == 0
-- With one seat the second waits for the first.
#guard (run [(0, post 1 (asks "a b c" "")), (0, post 2 (asks "d e" ""))] (seats := 1)).1.map (·.1) == [1, 2]
-- An answer ends where the server, or the request, says.
#guard (run [(0, post 1 (asks "a b c d e f g" "")), (0, post 2 (asks "a b c" ",\"max_tokens\":2"))]).1.map (fun (_, a) => text a) == [some "a b ", some "a b c d e "]
-- A stream is read by the client of this package to the same text.
#guard match (run [(0, post 1 (asks "a b c" ",\"stream\":true,\"stream_options\":{\"include_usage\":true}"))]).1 with
  | [(1, a)] => a.ended && a.parts.length == 5 && ((String.join a.parts).splitOn "data: [DONE]").length == 2
  | _ => false
-- What it cannot do is refused.
#guard [asks "a" ",\"temperature\":0.7", asks "a" ",\"n\":2", asks "a" ",\"tools\":[{}]", "{", "{\"messages\":[]}", asks "a" ",\"max_tokens\":0",
    "{\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\"}]}]}"].all fun b =>
  (run [(0, post 1 b)]).1.map (fun (_, a) => (a.status, a.ended)) == [(400, true)]
#guard (Ask.parse (asks "a" ",\"temperature\":0.0")).toOption == some { messages := [("user", "a")] }
#guard (run [(0, { id := 1, method := "GET", path := "/health" }), (0, { id := 2, method := "GET", path := "/else" })]).1.map (fun (i, a) => (i, a.status)) == [(1, 200), (2, 404)]
end Examples

end ChatServer
end EleAi
