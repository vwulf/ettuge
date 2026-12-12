import Lean.Data.Json
import EleTts.Speech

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
  retries : Nat := 4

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
  | .status code _ => code == 429 || code ≥ 500

/-! ## The handler -/

namespace Speech
variable {es : List Sig} {α : Type}

/-- One Gemini request for a chunk, retrying transient failures with
exponential backoff (1 s, 2 s, 4 s, …). The outcome is a value: audio, or
a `TtsError`. -/
def viaGeminiChunk [Member Http es] [Member Async es] [Member Console es]
    (cfg : GeminiConfig) (turns : List Turn) : Pending es (Except TtsError ByteArray) :=
  let req : Http.Request := {
    method := "POST",
    url := s!"https://generativelanguage.googleapis.com/v1beta/models/{cfg.model}:generateContent",
    headers := [("x-goog-api-key", cfg.apiKey), ("Content-Type", "application/json")],
    body := (requestJson cfg.voices cfg.styles turns).compress }
  let rec go : Nat → Nat → Pending es (Except TtsError ByteArray)
    | retries, delay => do
      match ← Http.attempt req with
      | .ok resp =>
        pure (match audioOf resp.body with
          | .ok pcm  => .ok pcm
          | .error e => .error (TtsError.badResponse e))
      | .error e =>
        match retries with
        | n + 1 =>
          if transient e then do
            Console.println s!"  retrying in {delay} ms ({repr e |>.pretty 60})"
            Async.sleep delay
            go n (delay * 2)
          else pure (.error (TtsError.http e))
        | 0 => pure (.error (TtsError.http e))
  go cfg.retries 1000

/-- Make speech with Gemini, wherever `Speech` is in the row: each `synth`
becomes a request, sent through the `Http` effect this handler adds to the
front of the row. Apply it before the scheduler, so a fiber's retries and
waits stay in that fiber. -/
def viaGemini {es' a c : List Sig} [Remove Speech es es'] [Remove Async es' a] [Remove Console es' c]
    (cfg : GeminiConfig) (x : Pending es α) : Pending (Http :: es') α :=
  (Pending.lift (e := Http) x).handle (e := Speech) .pure
    (fun o k => match o with | .synth turns => (viaGeminiChunk cfg turns).bind k)

end Speech
end EleTts
