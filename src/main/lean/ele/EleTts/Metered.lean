import Lean.Data.Json
import EleTts.Speech
import EleTts.Usage
import EleAi.SpeechProviders

/-!
# Speech through a provider, counted against its quotas

`Speech.viaMetered p cfg` interprets EleAi's `Speech` effect in terms of
`Http`: each chunk becomes one request to provider `p` (Gemini,
OpenAI-compatible or ElevenLabs, from `EleAi.SpeechProviders`). It differs
from EleAi's plain `Speech.via` in what a long podcast needs: every request
is first counted by the `Usage` effect against the model's per-minute,
hourly and daily limits, and a quota that asks for a long wait stops the run
(with its finished chunks saved) instead of hanging it. Retries, by Ele's
`Retry` as everywhere else, and the
translation of `HttpError` into `TtsError` happen here, once, so the program
never sees HTTP. The handler adds `Http` to the front of the row; the runtime
performs it with `Http.io`, or a test answers it with `Http.runWith`.

`Speech.viaGemini` is this handler with Gemini, as `ele-tts` has always used.
-/

namespace EleTts
open Ele Lean EleAi

structure TtsConfig where
  /-- Which speech API, and how to reach it. -/
  provider : SpeechProvider := .gemini
  speech   : SpeechConfig := SpeechProvider.gemini.config
  /-- How many times to retry a transient failure. -/
  retries : Nat := 8
  /-- The first wait after a transport or server error; it doubles each
  time, up to `maxBackoffMs`. -/
  backoffMs : Nat := 2000
  maxBackoffMs : Nat := 60000
  /-- The least wait after a rate limit (429). The provider's own wait
  (Gemini's `retryDelay`, a `Retry-After` header) is used when it is longer.
  A minute keeps a retry inside the quota that the program's lanes keep to
  (`Options.requestsPerMinute`). -/
  rateLimitWaitMs : Nat := 60000
  /-- The longest wait to sit through. When a rate limit asks for more (an
  hourly or daily quota is used up, and Gemini says to come back in an
  hour), the chunk fails with `TtsError.quota` instead, so the run stops
  with its finished chunks saved rather than hanging. -/
  maxWaitMs : Nat := 300000

/-- Gemini, with an API key and model. -/
def TtsConfig.gemini (apiKey : String) (model : String := SpeechProvider.gemini.model) : TtsConfig :=
  { speech := SpeechProvider.gemini.config (some apiKey) (some model) }

/-- The schedule of retries: exponential from `backoffMs`, capped, with the
speech configuration's jitter, so that lanes which failed together do not
come back together. -/
def TtsConfig.schedule (cfg : TtsConfig) : Schedule :=
  ((Schedule.exponential cfg.backoffMs cfg.retries).capped (min cfg.maxBackoffMs cfg.maxWaitMs)).jittered
    cfg.speech.jitterPct

/-- So `Retry.retry_attempts` bounds a chunk's requests: at most `retries + 1`. -/
theorem TtsConfig.schedule_limit (cfg : TtsConfig) : cfg.schedule.limit = cfg.retries := rfl

/-- What to do about an HTTP failure: EleAi's classifier for the provider
(`SpeechProvider.classify`: its `Retry-After`, or Gemini's `retryDelay`),
except that a rate limit waits at least `rateLimitWaitMs`. -/
def TtsConfig.decide (cfg : TtsConfig) (e : HttpError) : Retry.Decision :=
  match cfg.provider.classify e, e with
  | .retryAfter ms, .status 429 _ _ => .retryAfter (max cfg.rateLimitWaitMs ms)
  | .retry, .status 429 _ _ => .retryAfter cfg.rateLimitWaitMs
  | d, _ => d

/-- The `TtsError` of a failed request. One that asks for a wait longer than
`maxWaitMs` is a quota that is used up. -/
def TtsConfig.failure (cfg : TtsConfig) (e : HttpError) : TtsError :=
  match cfg.decide e with
  | .retryAfter ms => if ms > cfg.maxWaitMs then .quota ms e else .http e
  | _ => .http e

/-- The classifier for `Retry`: only HTTP failures are ever retried, not a
used-up quota or limit, nor an answer that could not be read. -/
def TtsConfig.classify (cfg : TtsConfig) : TtsError → Retry.Decision
  | .http e => cfg.decide e
  | _ => .stop

/-- One line about a failure, for the log (error bodies are long): the
status in words. -/
def brief (e : HttpError) : String := e.summary

/-! ## The handler -/

namespace Speech
variable {es : List Sig} {α : Type}

/-- Wait until `Usage` lets a request go, for at most `maxWaitMs` at a time:
`none` once it may go (it is counted), or the wait and limit that stop it. -/
def admit [Member Usage es] [Member Async es] (cfg : TtsConfig) :
    Nat → Pending es (Option (Nat × Limit))
  | 0 => Usage.take
  | n + 1 => do
    match ← Usage.take with
    | none => pure none
    | some (ms, l) =>
      if ms > cfg.maxWaitMs then pure (some (ms, l))
      else do Async.sleep ms; admit cfg n

/-- Tell `Usage` the size of any quota a 429 names (Google's
`QuotaFailure`), so later runs know it. -/
def learnFrom [Member Usage es] : HttpError → Pending es Unit
  | .status 429 body _ =>
    (Http.Explain.quotas body).forM fun q =>
      match q.kind, q.limit with
      | "request", some n => Usage.learn q.period n
      | _, _ => pure ()
  | _ => pure ()

/-- One attempt at a chunk: ask `Usage` for a slot, send the request, and
read the audio. -/
def attempt [Member Http es] [Member Usage es] [Member Async es]
    (cfg : TtsConfig) (r : EleAi.Speech.Request) : Pending es (Except TtsError EleAi.Speech.Audio) := do
  if let some (ms, l) ← admit cfg 1000 then
    return .error (.limit ms l.name l.max)
  match ← EleAi.Speech.fetchBytes { cfg.provider.request cfg.speech r with timeoutMs := cfg.speech.timeoutMs } with
  | .ok body => return (cfg.provider.parse body).mapError .badResponse
  | .error e => learnFrom e; return .error (cfg.failure e)

/-- One request for a chunk, with retries. A request the provider cannot take
(too many speakers) fails at once, with nothing sent. Each attempt first asks
`Usage`, which counts requests against the per-minute, hourly and daily
limits, waiting for a slot of at most `maxWaitMs` (else `TtsError.limit`,
with nothing sent). Transient failures are retried by Ele's `Retry`:
transport and server errors with exponential backoff (about 2 s, 4 s, … up
to a minute), rate limits after the wait the provider asks for or a minute,
whichever is longer. A failure that asks for more than `maxWaitMs` is not
waited out: it becomes `TtsError.quota` at once. The outcome is a value:
audio, or a `TtsError`. -/
def viaMeteredChunk [Member Http es] [Member Usage es] [Member Async es] [Member Clock es] [Member Random es]
    [Member Console es] (cfg : TtsConfig) (r : EleAi.Speech.Request) :
    Pending es (Except TtsError EleAi.Speech.Audio) :=
  match cfg.provider.check r with
  | .error e => pure (.error e)
  | .ok () =>
    Retry.retry cfg.schedule cfg.classify (fun _ => attempt cfg r) fun _ e ms =>
      Console.println s!"  retrying in {(ms + 999) / 1000} s ({match e with | .http h => brief h | e => e.explain})"

/-- Make speech with a provider, wherever `Speech` is in the row: each
request is counted by the `Usage` effect and sent through the `Http` effect,
both of which this handler adds to the front of the row. Apply it before the
scheduler, so a fiber's retries and waits stay in that fiber. -/
def viaMetered {es' a t d c : List Sig} [Remove EleAi.Speech es es'] [Remove Async es' a]
    [Remove Clock es' t] [Remove Random es' d] [Remove Console es' c] (cfg : TtsConfig) (x : Pending es α) : Pending (Http :: Usage :: es') α :=
  (Pending.lift (e := Http) (Pending.lift (e := Usage) x)).handle (e := EleAi.Speech) .pure
    (fun o k => match o with | .speak r => (viaMeteredChunk cfg r).bind k)

/-- `viaMetered` with Gemini. -/
def viaGemini {es' a t d c : List Sig} [Remove EleAi.Speech es es'] [Remove Async es' a]
    [Remove Clock es' t] [Remove Random es' d] [Remove Console es' c] (cfg : TtsConfig) (x : Pending es α) : Pending (Http :: Usage :: es') α :=
  viaMetered { cfg with provider := .gemini } x

end Speech
end EleTts
