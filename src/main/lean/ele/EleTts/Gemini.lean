import Lean.Data.Json
import Ele
import EleTts.Script
import EleTts.Audio

/-!
# Synthesizing a script with Gemini TTS

The whole tool as an Ele program: chunk the script, synthesize the chunks in
parallel fibers, retry transient failures with backoff, and join the audio in
order. Every way it can fail is a typed `TtsError`.

The program says which effects it needs and nothing about how they are
performed, so the same program runs against the real API (`Main.lean`) and
against a fake one in tests (`Tests.lean`).
-/

namespace EleTts
open Ele Lean

/-- What can go wrong, as a typed error. -/
inductive TtsError where
  | script (message : String)
  | http (error : HttpError)
  | badResponse (message : String)
  deriving Repr

structure Config where
  apiKey   : String
  model    : String := "gemini-3.8-flash-tts"
  /-- A voice for each speaker. -/
  voices   : List (String × String)
  /-- Largest chunk, in characters, unless a single turn is longer. -/
  maxChunk : Nat := 1500
  /-- Silence between chunks, in milliseconds. -/
  gapMs    : Nat := 300
  /-- How many times to retry a transient failure. -/
  retries  : Nat := 4

/-! ## Request and response -/

def requestJson (voices : List (String × String)) (turns : List Turn) : Json :=
  let multi := voices.length > 1
  let part (t : Turn) : Json :=
    if multi then Json.mkObj [("text", t.text), ("speech_metadata", Json.mkObj [("speaker", t.speaker)])]
    else Json.mkObj [("text", t.text)]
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

/-! ## The program -/

/-- The effects the tool needs. Typed errors (`Abort`) and the shared result
slots are handled in the pure model; `Http` and `Console` are performed by
the runtime, or faked in tests. -/
abbrev Row := [Async, Slots (Except TtsError ByteArray), Abort TtsError, Abort HttpError, Http, Console]

/-- A failure worth retrying: rate limits, server errors, transport errors. -/
def transient : HttpError → Bool
  | .transport _ => true
  | .status code _ => code == 429 || code ≥ 500

/-- Send a request, retrying transient failures with exponential backoff
(1 s, 2 s, 4 s, …); other failures are raised as `TtsError.http`. -/
def requestWithRetry (req : Http.Request) : Nat → Nat → Pending Row Http.Response
  | 0, _ => Abort.tryCatch (Http.request req) (fun (e : HttpError) => Abort.fail (TtsError.http e))
  | n + 1, delay =>
    Abort.tryCatch (Http.request req) fun (e : HttpError) =>
      if transient e then do
        Console.println s!"  retrying in {delay} ms ({repr e |>.pretty 60})"
        Async.sleep delay
        requestWithRetry req n (delay * 2)
      else Abort.fail (TtsError.http e)

/-- Synthesize one chunk. -/
def synthChunk (cfg : Config) (i total : Nat) (turns : List Turn) : Pending Row ByteArray := do
  let req : Http.Request := {
    method := "POST",
    url := s!"https://generativelanguage.googleapis.com/v1beta/models/{cfg.model}:generateContent",
    headers := [("x-goog-api-key", cfg.apiKey), ("Content-Type", "application/json")],
    body := (requestJson cfg.voices turns).compress }
  let resp ← requestWithRetry req cfg.retries 1000
  match audioOf resp.body with
  | .ok pcm => do
    Console.println s!"  chunk {i + 1}/{total}: {pcm.size} bytes"
    pure pcm
  | .error e => Abort.fail (TtsError.badResponse e)

/-- Synthesize a whole script: check it, chunk it, synthesize the chunks in
parallel, and join their audio in order into one WAV file. -/
def synthesize (cfg : Config) (script : String) : Pending Row ByteArray := do
  let turns := parse script
  if turns.isEmpty then Abort.fail (TtsError.script "no turns found (expected `Speaker: text` lines)")
  let names := speakers turns
  if names.length > 2 then
    Abort.fail (TtsError.script s!"Gemini TTS takes at most 2 speakers, found {names}")
  for name in names do
    unless cfg.voices.any (·.1 == name) do
      Abort.fail (TtsError.script s!"no voice configured for speaker {name}")
  let chunks := chunk cfg.maxChunk turns
  Console.println s!"{turns.length} turns in {chunks.length} chunks"
  let pcms ← Async.collectAll TtsError
    (chunks.zipIdx.map fun (c, i) => synthChunk cfg i chunks.length c)
  let gap := cfg.gapMs * Wav.sampleRate / 1000 * Wav.bytesPerFrame
  pure (Wav.wav (Wav.join gap pcms))

end EleTts
