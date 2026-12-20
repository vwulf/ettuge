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
(with its finished chunks saved) instead of hanging it. Retries and the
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

/-- A failure worth retrying: rate limits, server errors, transport errors. -/
def transient : HttpError → Bool
  | .transport _ => true
  | .status code _ _ => code == 429 || code ≥ 500

/-- The wait a rate-limit answer asks for, in milliseconds: the provider's
body (Gemini's `retryDelay`), else a `Retry-After` header. -/
def askedWait (p : SpeechProvider) (body : String) (headers : List (String × String)) : Option Nat :=
  match p.retryDelayMs body with
  | some ms => some ms
  | none => match Http.classify (.status 429 body headers) with
    | .retryAfter ms => some ms
    | _ => none

/-- How long to wait before retrying, or `none` if the failure is permanent. -/
def waitFor (cfg : TtsConfig) (backoff : Nat) : HttpError → Option Nat
  | .status 429 body headers => some (max cfg.rateLimitWaitMs ((askedWait cfg.provider body headers).getD 0))
  | e => if transient e then some backoff else none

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

/-- One request for a chunk. A request the provider cannot take (too many
speakers) fails at once, with nothing sent. Each attempt first asks `Usage`,
which counts requests against the per-minute, hourly and daily limits,
waiting for a slot of at most `maxWaitMs` (else `TtsError.limit`, with
nothing sent). Transient failures are retried: transport and server errors
with exponential backoff (2 s, 4 s, … up to a minute), rate limits after the
wait the provider asks for or a minute, whichever is longer. A rate limit
that asks for more than `maxWaitMs` is not waited out: it becomes
`TtsError.quota` at once. The outcome is a value: audio, or a `TtsError`. -/
def viaMeteredChunk [Member Http es] [Member Usage es] [Member Async es] [Member Console es]
    (cfg : TtsConfig) (r : EleAi.Speech.Request) : Pending es (Except TtsError EleAi.Speech.Audio) :=
  let p := cfg.provider
  let req : Http.Request := { p.request cfg.speech r with timeoutMs := cfg.speech.timeoutMs }
  let rec go : Nat → Nat → Pending es (Except TtsError EleAi.Speech.Audio)
    | retries, backoff => do
      match ← admit cfg 1000 with
      | some (ms, l) => pure (.error (SpeechError.limit ms l.name l.max))
      | none =>
      match ← EleAi.Speech.fetchBytes req with
      | .ok body =>
        pure (match p.parse body with
          | .ok audio => .ok audio
          | .error e => .error (SpeechError.badResponse e))
      | .error e =>
        learnFrom e
        let wait := waitFor cfg backoff e
        match retries, wait.filter (· ≤ cfg.maxWaitMs), wait with
        | n + 1, some ms, _ => do
          Console.println s!"  retrying in {(ms + 999) / 1000} s ({brief e})"
          Async.sleep ms
          go n (min (backoff * 2) cfg.maxBackoffMs)
        -- Asked to wait longer than we will: a quota is used up.
        | _, none, some ms => pure (.error (SpeechError.quota ms e))
        | _, _, _ => pure (.error (SpeechError.http e))
  match p.check r with
  | .error e => pure (.error e)
  | .ok () => go cfg.retries cfg.backoffMs

/-- Make speech with a provider, wherever `Speech` is in the row: each
request is counted by the `Usage` effect and sent through the `Http` effect,
both of which this handler adds to the front of the row. Apply it before the
scheduler, so a fiber's retries and waits stay in that fiber. -/
def viaMetered {es' a c : List Sig} [Remove EleAi.Speech es es'] [Remove Async es' a] [Remove Console es' c]
    (cfg : TtsConfig) (x : Pending es α) : Pending (Http :: Usage :: es') α :=
  (Pending.lift (e := Http) (Pending.lift (e := Usage) x)).handle (e := EleAi.Speech) .pure
    (fun o k => match o with | .speak r => (viaMeteredChunk cfg r).bind k)

/-- `viaMetered` with Gemini. -/
def viaGemini {es' a c : List Sig} [Remove EleAi.Speech es es'] [Remove Async es' a] [Remove Console es' c]
    (cfg : TtsConfig) (x : Pending es α) : Pending (Http :: Usage :: es') α :=
  viaMetered { cfg with provider := .gemini } x

end Speech
end EleTts
