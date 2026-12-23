import Ele

/-!
# The `Speech` effect

EleAi's second neural operation, beside `LLM`: turning text into audio. A
request is a few turns of dialogue, `Speaker: text`, with a voice for each
speaker and, if the program wants, a style (how that speaker should sound;
never spoken). The answer is raw audio.

As with `LLM`, the request is plain data, and a provider is pure functions
over `Http` (`EleAi.SpeechProviders`: Gemini, OpenAI-compatible, ElevenLabs).
A program that speaks does not know which provider answers it, or whether a
test does (`Speech.runWith`, `Speech.record`).

Providers differ in one way that programs must respect: how many speakers
one request may hold (`SpeechProvider.maxSpeakers`). Gemini takes two, the
others one. `Speech.via` refuses a request with more, rather than sending it
and getting an error back; EleTts's chunker (`EleTts.plan`) splits a script
so every request fits, with that proved.

This is what EleTts was built on: its podcast program (chunks, lanes, a
cache, WAV) now speaks through this effect, so it can be voiced by any
provider here.
-/

namespace EleAi

open Lean Ele

namespace Speech

/-- One turn of dialogue: who says what. -/
structure Turn where
  speaker : String
  text    : String
  deriving Repr, BEq, Inhabited

/-- What to say, and how. -/
structure Request where
  /-- The turns, in order. A provider may limit how many speakers one
  request holds (`SpeechProvider.maxSpeakers`). -/
  turns  : List Turn
  /-- A provider voice for each speaker. A speaker with none gets the
  provider's first default voice. -/
  voices : List (String × String) := []
  /-- How each speaker should sound, in words; never spoken. -/
  styles : List (String × String) := []
  /-- The language and region to speak in, as a BCP-47 code (`en-IN`,
  `kn-IN`), for providers that take one (Gemini's `languageCode`). `none`
  lets the provider detect it. -/
  language : Option String := none
  deriving Repr, Inhabited

/-- Raw audio: 16-bit little-endian PCM. -/
structure Audio where
  pcm        : ByteArray
  sampleRate : Nat := 24000
  channels   : Nat := 1

instance : Repr Audio := ⟨fun a _ => s!"Audio({a.pcm.size} bytes, {a.sampleRate} Hz, {a.channels} ch)"⟩

/-- The speakers of some turns, in order of first appearance. -/
def speakers (turns : List Turn) : List String :=
  turns.foldl (fun acc t => if acc.contains t.speaker then acc else acc ++ [t.speaker]) []

/-- The turns' text as one passage, for providers that take a single voice
and plain text: turns are joined by blank lines. -/
def Request.text (r : Request) : String := "\n\n".intercalate (r.turns.map (·.text))

end Speech

/-- What can go wrong when speaking. -/
inductive SpeechError where
  /-- The text could not be read (a script without turns, say). -/
  | input (message : String)
  /-- The request asks for something the provider cannot do (more speakers
  than it takes in one request). Nothing was sent. -/
  | unsupported (message : String)
  | http (error : HttpError)
  /-- The provider answered, but with no audio we could read. -/
  | badResponse (message : String)
  /-- The provider asked to wait `waitMs` before the next request, longer
  than the run is willing to wait: a quota (hourly, daily) is used up. -/
  | quota (waitMs : Nat) (error : HttpError)
  /-- Our own count says a limit (`per-minute`, `hourly`, `daily`) of `max`
  requests is used up for the next `waitMs`; nothing was sent. -/
  | limit (waitMs : Nat) (name : String) (max : Nat)
  deriving Repr

/-- What went wrong, for a person: plain words first, the details after.
With `debug`, the raw HTTP response follows. -/
def SpeechError.explain (debug : Bool := false) : SpeechError → String
  | .input m => s!"the text could not be read: {m}"
  | .unsupported m => s!"the provider cannot do this: {m}"
  | .http e => e.explain debug
  | .badResponse m => s!"the provider answered, but with no audio we could read: {m}"
  | .quota ms e =>
    s!"stopped: the provider's quota is used up and it asks to wait {Http.Explain.waitText ms}\n" ++
    e.explain debug
  | .limit ms name max =>
    s!"stopped before sending: this machine has sent the {max} {name} requests the model allows, " ++
    s!"so the next one may go in {Http.Explain.waitText ms}"

inductive SpeechOp where
  | speak : Speech.Request → SpeechOp

/-- Speaking some turns: audio, or a typed failure. -/
abbrev Speech : Sig := { Op := SpeechOp, Ret := fun _ => Except SpeechError Speech.Audio }

namespace Speech

variable {es es' : List Sig} {α : Type}

/-- Speak; a failure comes back as a value. -/
def attempt [Member Speech es] (req : Request) : Pending es (Except SpeechError Audio) :=
  send Speech (.speak req)

/-- Speak; a failure is raised as `SpeechError`. -/
def speak [Member Speech es] [Member (Abort SpeechError) es] (req : Request) : Pending es Audio :=
  (attempt req).bind Abort.get

/-- Answer every request with `f`: a pure handler for tests. -/
def runWith [Remove Speech es es'] (f : Request → Except SpeechError Audio) (x : Pending es α) :
    Pending es' α :=
  x.handle (e := Speech) .pure (fun o k => match o with | .speak req => k (f req))

/-- Answer every request with `f`, and record every request, in order. -/
def record [Remove Speech es es'] (f : Request → Except SpeechError Audio) (x : Pending es α) :
    Pending es' (List Request × α) :=
  Pending.handleS (e := Speech) (fun (st : List Request) a => .pure (st.reverse, a))
    (fun st o k => match o with | .speak req => k (req :: st) (f req))
    [] x

end Speech

/-! ## Providers -/

/-- How to reach a speech model. -/
structure SpeechConfig where
  /-- The API's base URL, without a trailing slash. -/
  baseUrl      : String
  apiKey       : Option String := none
  model        : String
  /-- Extra headers for every request. -/
  headers      : List (String × String) := []
  /-- How many times `Speech.via` retries a transient failure. -/
  retries      : Nat := 4
  /-- The first wait before a retry; it doubles each time, up to
  `maxBackoffMs`. A wait the server asks for that is longer wins. -/
  backoffMs    : Nat := 2000
  maxBackoffMs : Nat := 60000
  jitterPct    : Nat := 20
  /-- Give up on one HTTP attempt after this long (it is then retried). -/
  timeoutMs    : Option Nat := some 600000

/-- A speech API's wire format. -/
structure SpeechProvider where
  name          : String
  /-- The most speakers one request may hold. -/
  maxSpeakers   : Nat
  /-- Voices to give speakers who have none, in order of appearance. -/
  defaultVoices : List String
  /-- The default base URL and model, for `SpeechConfig`. -/
  baseUrl       : String
  model         : String
  /-- The environment variable that holds the API key. -/
  keyVar        : String
  /-- The HTTP request that speaks `req`. -/
  request       : SpeechConfig → Speech.Request → Http.Request
  /-- Read a whole response body, as bytes (some providers answer with raw
  audio, others with JSON). -/
  parse         : ByteArray → Except String Speech.Audio
  /-- The wait a rate-limit answer's body asks for, in milliseconds, when
  the provider says so in the body rather than in a `Retry-After` header. -/
  retryDelayMs  : String → Option Nat := fun _ => none

/-- A configuration with the provider's defaults: its base URL and model. -/
def SpeechProvider.config (p : SpeechProvider) (apiKey : Option String := none)
    (model : Option String := none) (baseUrl : Option String := none) : SpeechConfig :=
  { baseUrl := baseUrl.getD p.baseUrl, apiKey, model := model.getD p.model }

/-- A voice for each speaker: the one given, or else the next of the
provider's defaults, in order of first appearance (the first default again
past the end of the list). The first entry for a speaker wins. -/
def SpeechProvider.chooseVoices (p : SpeechProvider) (names : List String)
    (chosen : List (String × String)) : List (String × String) :=
  let first := p.defaultVoices.headD ""
  names.zipIdx.map fun (name, i) => (name, (chosen.lookup name).getD (p.defaultVoices.getD i first))

/-- The voice for one speaker of a request. -/
def SpeechProvider.voiceOf (p : SpeechProvider) (req : Speech.Request) (speaker : String) : String :=
  (req.voices.lookup speaker).getD (p.defaultVoices.headD "")

/-- Refuse a request with more speakers than the provider takes, before
anything is sent. -/
def SpeechProvider.check (p : SpeechProvider) (req : Speech.Request) : Except SpeechError Unit :=
  let n := (Speech.speakers req.turns).length
  if req.turns.isEmpty then .error (.input "nothing to say")
  else if n > p.maxSpeakers then
    .error (.unsupported s!"{p.name} takes at most {p.maxSpeakers} speaker(s) per request, and this one has {n}")
  else .ok ()

/-- How `Http.classify` and a provider's own body hint decide a retry. -/
def SpeechProvider.classify (p : SpeechProvider) (e : HttpError) : Retry.Decision :=
  match Http.classify e, e with
  | .stop, _ => .stop
  | d, .status _ body _ => match p.retryDelayMs body with
    | some ms => .retryAfter ms
    | none => d
  | d, _ => d

namespace Speech

/-- A response body, as bytes. Read as a stream, since some providers answer
with raw audio, which is not text. A status outside 200–299 is an error with
its body, as `Http.attempt` gives it. -/
def fetchBytes [Member Http es] (req : Http.Request) : Pending es (Except HttpError ByteArray) :=
  Http.foldChunks req ByteArray.empty fun acc chunk => pure (.yield (acc ++ chunk))

/-- One request through a provider, with retries: transient failures
(`Http.classify`, or a wait the provider names in its body) wait on `Clock`
as the configuration's schedule says, and each retry, success and failure is
logged. -/
def speakVia [Member Http es] [Member Clock es] [Member Random es] [Member Log es]
    (p : SpeechProvider) (cfg : SpeechConfig) (req : Request) : Pending es (Except SpeechError Audio) := do
  match p.check req with
  | .error e => pure (.error e)
  | .ok () =>
    let http := { p.request cfg req with timeoutMs := cfg.timeoutMs }
    let schedule := ((Schedule.exponential cfg.backoffMs cfg.retries).capped cfg.maxBackoffMs).jittered cfg.jitterPct
    let (ms, r) ← Clock.timed <| Retry.retry schedule p.classify (fun _ => fetchBytes http) fun n e w =>
      Log.warn "speech.retry" [("provider", .str p.name), ("model", .str cfg.model),
        ("retry", toJson (n + 1)), ("wait_ms", toJson w), ("error", .str e.summary)]
    match r with
    | .error e =>
      Log.error "speech.failed" [("provider", .str p.name), ("model", .str cfg.model),
        ("latency_ms", toJson ms), ("error", .str e.summary)]
      pure (.error (.http e))
    | .ok body =>
      match p.parse body with
      | .error m => pure (.error (.badResponse m))
      | .ok audio =>
        Log.info "speech.done" [("provider", .str p.name), ("model", .str cfg.model),
          ("latency_ms", toJson ms), ("speakers", toJson (speakers req.turns).length),
          ("chars", toJson (req.turns.foldl (· + ·.text.length) 0)), ("bytes", toJson audio.pcm.size)]
        pure (.ok audio)

variable {c r l : List Sig}

/-- Handle `Speech` with a provider, wherever it is in the row: each request
goes through the `Http` effect this handler adds to the front of the row,
with retries on `Clock` (jitter from `Random`) and a `Log` line for each.
Apply it before the scheduler, so a fiber's retries stay in that fiber. -/
def via [Remove Speech es es'] [Remove Clock es' c] [Remove Random es' r] [Remove Log es' l]
    (p : SpeechProvider) (cfg : SpeechConfig) (x : Pending es α) : Pending (Http :: es') α :=
  (Pending.lift (e := Http) x).handle (e := Speech) .pure
    (fun o k => match o with | .speak req => (speakVia p cfg req).bind k)

end Speech

end EleAi
