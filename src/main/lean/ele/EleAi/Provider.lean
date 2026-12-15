import EleAi.AI

/-!
# Providers: `LLM` over `Http`

A provider is three pure functions: how to write a request, how to read a
response, and how to read one event of a streamed response. `LLM.via`
turns any provider into a handler of `LLM` that sends requests through the
`Http` effect, with retries, and with streaming if the configuration asks
for it. As with EleTts's Gemini handler, the program never sees HTTP, keys
or wire formats, and tests answer `Http` with a pure function.

The three wire formats are in `EleAi.Providers`: OpenAI-compatible chat
completions (OpenAI, llama-server with local Liquid models, Ollama, vLLM,
OpenRouter, …), Anthropic messages, and Gemini `generateContent`.

## Streaming

With `stream := true`, a request is read as Server-Sent Events, and each
piece of text is passed to `onDelta` as it arrives (to print it, say). Tool
calls are put together from their pieces. The completion the program gets is
the same as without streaming.
-/

namespace EleAi

open Lean Ele

/-- How to reach a model. -/
structure ProviderConfig where
  /-- The API's base URL, without a trailing slash. -/
  baseUrl      : String
  apiKey       : Option String := none
  model        : String
  /-- Extra headers for every request. -/
  headers      : List (String × String) := []
  /-- The answer's length limit when a request gives none (Anthropic needs
  one on every request). -/
  maxTokens    : Nat := 4096
  /-- Read answers as a stream. -/
  stream       : Bool := false
  /-- How many times to retry a transient failure (rate limits, server
  errors, transport errors). -/
  retries      : Nat := 4
  /-- The first wait before a retry; it doubles each time, up to
  `maxBackoffMs`. -/
  backoffMs    : Nat := 1000
  maxBackoffMs : Nat := 30000

/-- A tool call being put together from a stream. -/
structure PartialCall where
  id    : String := ""
  name  : String := ""
  /-- The arguments' JSON text, as far as it has arrived. -/
  args  : String := ""
  extra : Json := Json.null

/-- A streamed answer, as far as it has arrived. -/
structure StreamAcc where
  text  : String := ""
  /-- Tool calls by their position in the answer. -/
  calls : List (Nat × PartialCall) := []
  stop  : String := ""
  usage : Usage := {}
  /-- The stream said it is finished. -/
  done  : Bool := false
  /-- The stream reported an error. -/
  error : Option String := none

namespace StreamAcc

/-- Change the call at position `i`, starting it if it is new. -/
def updateCall (acc : StreamAcc) (i : Nat) (f : PartialCall → PartialCall) : StreamAcc :=
  match acc.calls.lookup i with
  | some c => { acc with calls := acc.calls.map fun p => if p.1 == i then (i, f c) else p }
  | none => { acc with calls := acc.calls ++ [(i, f {})] }

/-- Arguments' JSON text as JSON. Arguments that do not parse are kept as a
string, so the tool reports the problem to the model. -/
def parseArgs (s : String) : Json :=
  if s.trimAscii.isEmpty then Json.mkObj [] else (Json.parse s).toOption.getD (.str s)

/-- The completion a finished stream gives. -/
def finish (acc : StreamAcc) : Except String LLM.Completion :=
  match acc.error with
  | some e => .error e
  | none => .ok {
      text := acc.text,
      calls := acc.calls.map fun (_, c) =>
        { id := c.id, name := c.name, arguments := parseArgs c.args, extra := c.extra },
      stopReason := acc.stop, usage := acc.usage }

end StreamAcc

/-- A wire format. -/
structure Provider where
  name    : String
  /-- The HTTP request for a completion; `stream` asks for events. -/
  request : ProviderConfig → LLM.Request → (stream : Bool) → Http.Request
  /-- Read a whole response body. -/
  parse   : String → Except String LLM.Completion
  /-- Read one streamed event: the answer so far, and any new text. -/
  feed    : StreamAcc → Sse.Event → StreamAcc × String

/-! ## JSON helpers -/

namespace J

/-- A field, or `null`. -/
def get (j : Json) (k : String) : Json := j.getObjValD k

def str (j : Json) (k : String) : String := (j.getObjValAs? String k).toOption.getD ""

def nat (j : Json) (k : String) : Nat := (j.getObjValAs? Nat k).toOption.getD 0

def arr (j : Json) (k : String) : List Json := ((j.getObjValD k).getArr?.toOption.getD #[]).toList

/-- An object without the fields whose value is `null`. -/
def obj (kvs : List (String × Json)) : Json := Json.mkObj (kvs.filter fun (_, v) => v != Json.null)

def opt {α : Type} [ToJson α] : Option α → Json
  | some a => toJson a
  | none => Json.null

end J

/-! ## Retries -/

/-- A failure worth retrying: rate limits, overload, server errors and
transport errors. -/
def transient : HttpError → Bool
  | .transport _ => true
  | .status code _ => code == 408 || code == 429 || code ≥ 500

/-- One HTTP attempt, retried while it fails transiently. -/
def retrying {es : List Sig} {β : Type} [Member Async es] (cfg : ProviderConfig)
    (attempt : Pending es (Except HttpError β)) : Pending es (Except HttpError β) :=
  let rec go : Nat → Nat → Pending es (Except HttpError β)
    | retries, backoff => do
      match ← attempt with
      | .ok b => pure (.ok b)
      | .error e =>
        match retries with
        | n + 1 =>
          if transient e then do
            Async.sleep backoff
            go n (min (backoff * 2) cfg.maxBackoffMs)
          else pure (.error e)
        | 0 => pure (.error e)
  go cfg.retries cfg.backoffMs

namespace LLM

variable {es es' a : List Sig} {α : Type}

/-- One completion through a provider: a whole response, or a stream whose
text goes to `onDelta` as it arrives. -/
def completeVia [Member Http es] [Member Async es] (p : Provider) (cfg : ProviderConfig)
    (onDelta : String → Pending es Unit) (req : LLM.Request) : Pending es (Except AiError LLM.Completion) := do
  if cfg.stream then
    let r ← retrying cfg (Http.foldSse (p.request cfg req true) ({} : StreamAcc) fun acc ev => do
      let (acc', delta) := p.feed acc ev
      if !delta.isEmpty then onDelta delta
      pure (if acc'.done || acc'.error.isSome then .done acc' else .yield acc'))
    pure <| match r with
      | .error e => .error (.http e)
      | .ok acc => acc.finish.mapError AiError.badResponse
  else
    match ← retrying cfg (Http.attempt (p.request cfg req false)) with
    | .error e => pure (.error (.http e))
    | .ok resp => pure ((p.parse resp.body).mapError AiError.badResponse)

/-- Handle `LLM` with a provider, wherever it is in the row: each completion
becomes a request (or a stream) through the `Http` effect this handler adds
to the front of the row. `onDelta` receives streamed text. Apply it before
the scheduler, so a fiber's retries stay in that fiber. -/
def via [Remove LLM es es'] [Remove Async es' a] (p : Provider) (cfg : ProviderConfig)
    (onDelta : String → Pending (Http :: es') Unit := fun _ => pure ()) (x : Pending es α) :
    Pending (Http :: es') α :=
  (Pending.lift (e := Http) x).handle (e := LLM) .pure
    (fun o k => match o with | .complete req => (completeVia p cfg onDelta req).bind k)

end LLM

end EleAi
