import Lean.Data.Json
import EleTts.Speech
import EleTts.Usage

/-!
# Speech via Gemini

`Speech.viaGemini cfg` interprets the `Speech` effect in terms of `Http`: each
chunk becomes one Gemini TTS request. Retries and the translation of
`HttpError` into `TtsError` happen here, once, so the program never sees
HTTP. The handler adds `Http` to the front of the row; the runtime performs it
with `Http.io`, or a test answers it with `Http.runWith`.
-/

namespace EleTts
open Ele Lean

structure GeminiConfig where
  apiKey  : String
  model   : String := "gemini-3.8-flash-tts"
  /-- A voice for each speaker in the script; each request uses those of
  its own chunk's speakers. -/
  voices  : List (String × String)
  /-- How each speaker should sound; sent with every turn, never spoken. -/
  styles  : List (String × String) := []
  /-- How many times to retry a transient failure. -/
  retries : Nat := 8
  /-- The first wait after a transport or server error; it doubles each
  time, up to `maxBackoffMs`. -/
  backoffMs : Nat := 2000
  maxBackoffMs : Nat := 60000
  /-- The least wait after a rate limit (429). Gemini's own `retryDelay` is
  used when it is longer. A minute keeps a retry inside the quota that the
  program's lanes keep to (`Options.requestsPerMinute`). -/
  rateLimitWaitMs : Nat := 60000
  /-- The longest wait to sit through. When a rate limit asks for more (an
  hourly or daily quota is used up, and Gemini says to come back in an
  hour), the chunk fails with `TtsError.quota` instead, so the run stops
  with its finished chunks saved rather than hanging. -/
  maxWaitMs : Nat := 300000

/-! ## Request and response -/

/-- The request for one chunk. Only the chunk's own speakers (at most two,
by `chunk_atMostTwo`) are configured: one speaker gets a single voice, two get
a multi-speaker config. A speaker with no voice in `voices` gets `Kore`. -/
def requestJson (allVoices styles : List (String × String)) (turns : List Turn) : Json :=
  let voices := (speakers turns).map fun s => (s, (allVoices.lookup s).getD "Kore")
  let multi := voices.length > 1
  let part (t : Turn) : Json :=
    let metadata : List (String × Json) :=
      (if multi then [("speaker", (t.speaker : Json))] else [])
        ++ ((styles.lookup t.speaker).map fun s => ("style", (s : Json))).toList
    Json.mkObj <| ("text", (t.text : Json)) ::
      (if metadata.isEmpty then [] else [("speech_metadata", Json.mkObj metadata)])
  let voice (name : String) : Json :=
    Json.mkObj [("prebuiltVoiceConfig", Json.mkObj [("voiceName", name)])]
  let speech : Json :=
    if multi then
      Json.mkObj [("multiSpeakerVoiceConfig", Json.mkObj [("speakerVoiceConfigs", Json.arr
        (voices.map fun (s, v) => Json.mkObj [("speaker", s), ("voiceConfig", voice v)]).toArray)])]
    else Json.mkObj [("voiceConfig", voice (voices.head?.map (·.2) |>.getD "Kore"))]
  Json.mkObj [
    ("contents", Json.arr #[Json.mkObj [("role", "user"), ("parts", Json.arr (turns.map part).toArray)]]),
    ("generationConfig", Json.mkObj [
      ("responseModalities", Json.arr #["AUDIO"]),
      ("responseFormat", Json.mkObj [("audio", Json.mkObj [("mimeType", "AUDIO_L16")])]),
      ("speechConfig", speech)])]

/-- The audio in a response: `candidates[0].content.parts[0].inlineData.data`. -/
def audioOf (body : String) : Except String ByteArray := do
  let json ← Json.parse body
  let data ← (json.getObjValD "candidates").getArrVal? 0
    >>= (·.getObjVal? "content") >>= (·.getObjVal? "parts") >>= (·.getArrVal? 0)
    >>= (·.getObjVal? "inlineData") >>= (·.getObjValAs? String "data")
  pure (Wav.pcmOf (Base64.decode data))

/-- A failure worth retrying: rate limits, server errors, transport errors. -/
def transient : HttpError → Bool
  | .transport _ => true
  | .status code _ _ => code == 429 || code ≥ 500

/-- The wait Gemini asks for in a 429 answer, in milliseconds:
`error.details[].retryDelay`, such as `"32s"` or `"32.4s"`, rounded up. -/
def retryDelayMs (body : String) : Option Nat := do
  let json ← (Json.parse body).toOption
  let details ← ((json.getObjValD "error").getObjValD "details").getArr?.toOption
  let delay ← details.toList.findSome? fun d => (d.getObjValAs? String "retryDelay").toOption
  let secs ← (String.ofList (delay.toList.takeWhile Char.isDigit)).toNat?
  let frac := (delay.toList.dropWhile Char.isDigit).any Char.isDigit
  pure ((secs + if frac then 1 else 0) * 1000)

/-- How long to wait before retrying, or `none` if the failure is permanent. -/
def waitFor (cfg : GeminiConfig) (backoff : Nat) : HttpError → Option Nat
  | .status 429 body _ => some (max cfg.rateLimitWaitMs ((retryDelayMs body).getD 0))
  | e => if transient e then some backoff else none

/-- One line about a failure, for the log (Gemini's error bodies are long):
the status in words and, for a 429, which quota ran out. -/
def brief (e : HttpError) : String := e.summary

/-! ## The handler -/

namespace Speech
variable {es : List Sig} {α : Type}

/-- Wait until `Usage` lets a request go, for at most `maxWaitMs` at a time:
`none` once it may go (it is counted), or the wait and limit that stop it. -/
def admit [Member Usage es] [Member Async es] (cfg : GeminiConfig) :
    Nat → Pending es (Option (Nat × Limit))
  | 0 => Usage.take
  | n + 1 => do
    match ← Usage.take with
    | none => pure none
    | some (ms, l) =>
      if ms > cfg.maxWaitMs then pure (some (ms, l))
      else do Async.sleep ms; admit cfg n

/-- Tell `Usage` the size of any quota a 429 names, so later runs know it. -/
def learnFrom [Member Usage es] : HttpError → Pending es Unit
  | .status 429 body _ =>
    (Http.Explain.quotas body).forM fun q =>
      match q.kind, q.limit with
      | "request", some n => Usage.learn q.period n
      | _, _ => pure ()
  | _ => pure ()

/-- One Gemini request for a chunk. Each attempt first asks `Usage`, which
counts requests against the per-minute, hourly and daily limits, waiting for
a slot of at most `maxWaitMs` (else `TtsError.limit`, with nothing sent).
Transient failures are retried: transport and server errors with exponential
backoff (2 s, 4 s, … up to a minute), rate limits after Gemini's `retryDelay`
or a minute, whichever is longer. A rate limit that asks for more than
`maxWaitMs` is not waited out: it becomes `TtsError.quota` at once. The
outcome is a value: audio, or a `TtsError`. -/
def viaGeminiChunk [Member Http es] [Member Usage es] [Member Async es] [Member Console es]
    (cfg : GeminiConfig) (turns : List Turn) : Pending es (Except TtsError ByteArray) :=
  let req : Http.Request := {
    method := "POST",
    url := s!"https://generativelanguage.googleapis.com/v1beta/models/{cfg.model}:generateContent",
    headers := [("x-goog-api-key", cfg.apiKey), ("Content-Type", "application/json")],
    body := (requestJson cfg.voices cfg.styles turns).compress }
  let rec go : Nat → Nat → Pending es (Except TtsError ByteArray)
    | retries, backoff => do
      match ← admit cfg 1000 with
      | some (ms, l) => pure (.error (TtsError.limit ms l.name l.max))
      | none =>
      match ← Http.attempt req with
      | .ok resp =>
        pure (match audioOf resp.body with
          | .ok pcm  => .ok pcm
          | .error e => .error (TtsError.badResponse e))
      | .error e =>
        learnFrom e
        let wait := waitFor cfg backoff e
        match retries, wait.filter (· ≤ cfg.maxWaitMs), wait with
        | n + 1, some ms, _ => do
          Console.println s!"  retrying in {(ms + 999) / 1000} s ({brief e})"
          Async.sleep ms
          go n (min (backoff * 2) cfg.maxBackoffMs)
        -- Asked to wait longer than we will: a quota is used up.
        | _, none, some ms => pure (.error (TtsError.quota ms e))
        | _, _, _ => pure (.error (TtsError.http e))
  go cfg.retries cfg.backoffMs

/-- Make speech with Gemini, wherever `Speech` is in the row: each `synth`
becomes a request, counted by the `Usage` effect and sent through the `Http`
effect, both of which this handler adds to the front of the row. Apply it
before the scheduler, so a fiber's retries and waits stay in that fiber. -/
def viaGemini {es' a c : List Sig} [Remove Speech es es'] [Remove Async es' a] [Remove Console es' c]
    (cfg : GeminiConfig) (x : Pending es α) : Pending (Http :: Usage :: es') α :=
  (Pending.lift (e := Http) (Pending.lift (e := Usage) x)).handle (e := Speech) .pure
    (fun o k => match o with | .synth turns => (viaGeminiChunk cfg turns).bind k)

end Speech
end EleTts
