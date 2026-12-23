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
  `maxBackoffMs`. A `Retry-After` from the server that asks for longer wins. -/
  backoffMs    : Nat := 1000
  maxBackoffMs : Nat := 30000
  /-- Spread each wait by up to this many percent either way. -/
  jitterPct    : Nat := 20
  /-- Give up on one HTTP attempt after this long (it is then retried). -/
  timeoutMs    : Option Nat := some 600000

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

/-- The retry schedule a configuration asks for: exponential from
`backoffMs`, capped at `maxBackoffMs`, `retries` times, with jitter. -/
def ProviderConfig.schedule (cfg : ProviderConfig) : Schedule :=
  ((Schedule.exponential cfg.backoffMs cfg.retries).capped cfg.maxBackoffMs).jittered cfg.jitterPct

/-- A failure worth retrying: rate limits, overload, server errors and
transport errors. -/
def transient (e : HttpError) : Bool := Http.classify e != .stop

/-- One line about an HTTP failure, for the log: the status in words, and
what the provider said. -/
def briefHttp (e : HttpError) : String :=
  match e with
  | .status _ body _ => match Http.Explain.providerMessage body with
    | some m => s!"{e.summary}: {Http.Explain.clip 200 m}"
    | none => s!"{e.summary}: {Http.Explain.clip 200 body}"
  | .transport m => s!"{e.summary}: {Http.Explain.transportHint m}"

/-- Why an attempt failed, and whether some of its text had already gone to
`onDelta`. -/
structure AttemptError where
  error : HttpError
  shown : Bool := false

/-- An attempt that showed text is never retried: a second one would show the
answer from the start again, after the part the reader has already seen.
Otherwise `Http.classify` decides, for a stream cut before its first text as
for a refused request. -/
def AttemptError.classify (e : AttemptError) : Retry.Decision :=
  if e.shown then .stop else Http.classify e.error

/-- One HTTP attempt, retried as the configuration's schedule says, for
failures that `AttemptError.classify` calls transient. Each retry is logged
with its wait. -/
def retrying {es : List Sig} {β : Type} [Member Clock es] [Member Random es] [Member Log es]
    (p : String) (cfg : ProviderConfig) (attempt : Pending es (Except AttemptError β)) :
    Pending es (Except HttpError β) := do
  let r ← Retry.retry cfg.schedule AttemptError.classify (fun _ => attempt) fun n e w =>
    Log.warn "llm.retry" [("provider", .str p), ("model", .str cfg.model),
      ("retry", Lean.toJson (n + 1)), ("wait_ms", Lean.toJson w), ("error", .str (briefHttp e.error))]
  pure (r.mapError (·.error))

namespace LLM

variable {es es' c r l : List Sig} {α : Type}

/-- One completion through a provider, with retries: a whole response, or a
stream whose text goes to `onDelta` as it arrives. A stream that is cut is
retried only if none of its text went to `onDelta`, so no text is shown
twice. -/
def completeRaw [Member Http es] [Member Clock es] [Member Random es] [Member Log es]
    (p : Provider) (cfg : ProviderConfig) (onDelta : String → Pending es Unit)
    (req : LLM.Request) : Pending es (Except AiError LLM.Completion) := do
  let withTimeout (r : Http.Request) : Http.Request := { r with timeoutMs := cfg.timeoutMs }
  if cfg.stream then
    let r ← retrying p.name cfg do
      let ((acc, shown), e) ← Http.foldSseTo (withTimeout (p.request cfg req true)) (({} : StreamAcc), false)
        fun (acc, shown) ev => do
          let (acc', delta) := p.feed acc ev
          if !delta.isEmpty then onDelta delta
          let st := (acc', shown || !delta.isEmpty)
          pure (if acc'.done || acc'.error.isSome then .done st else .yield st)
      pure (match e with | none => .ok acc | some error => .error { error, shown })
    pure <| match r with
      | .error e => .error (.http e)
      | .ok acc => acc.finish.mapError AiError.badResponse
  else
    let attempt := do
      pure ((← Http.attempt (withTimeout (p.request cfg req false))).mapError fun error => ({ error } : AttemptError))
    match ← retrying p.name cfg attempt with
    | .error e => pure (.error (.http e))
    | .ok resp => pure ((p.parse resp.body).mapError AiError.badResponse)


/-- One completion through a provider (`completeRaw`), logged with its
provider, model, latency and tokens. -/
def completeVia [Member Http es] [Member Clock es] [Member Random es] [Member Log es]
    (p : Provider) (cfg : ProviderConfig)
    (onDelta : String → Pending es Unit) (req : LLM.Request) : Pending es (Except AiError LLM.Completion) := do
  let (ms, r) ← Clock.timed (completeRaw p cfg onDelta req)
  match r with
  | .ok c =>
    Log.info "llm.complete" [("provider", .str p.name), ("model", .str cfg.model),
      ("latency_ms", Lean.toJson ms), ("input_tokens", Lean.toJson c.usage.inputTokens),
      ("output_tokens", Lean.toJson c.usage.outputTokens), ("tool_calls", Lean.toJson c.calls.length),
      ("stop", .str c.stopReason)]
  | .error e =>
    Log.error "llm.failed" [("provider", .str p.name), ("model", .str cfg.model),
      ("latency_ms", Lean.toJson ms),
      ("error", .str (match e with | .http h => briefHttp h | e => e.explain))]
  pure r

/-- Handle `LLM` with a provider, wherever it is in the row: each completion
becomes a request (or a stream) through the `Http` effect this handler adds
to the front of the row. `onDelta` receives streamed text. Retries wait on
`Clock` (with jitter from `Random`), and every completion, retry and failure
is written to `Log` with its provider, model, tokens and latency. Apply it
before the scheduler, so a fiber's retries stay in that fiber. -/
def via [Remove LLM es es'] [Remove Clock es' c] [Remove Random es' r] [Remove Log es' l]
    (p : Provider) (cfg : ProviderConfig)
    (onDelta : String → Pending (Http :: es') Unit := fun _ => pure ()) (x : Pending es α) :
    Pending (Http :: es') α :=
  (Pending.lift (e := Http) x).handle (e := LLM) .pure
    (fun o k => match o with | .complete req => (completeVia p cfg onDelta req).bind k)

end LLM

end EleAi
