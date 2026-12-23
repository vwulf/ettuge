import Lean.Data.Json
import EleAi.Speech
import EleAi.Audio

/-!
# Speech providers: three wire formats

- **Gemini** (`models/{model}:generateContent` with `responseModalities:
  AUDIO`): up to two speakers per request, each with a prebuilt voice and a
  style sent as speech metadata. The audio comes back as Base64 PCM.
- **OpenAI-compatible** (`/audio/speech`): one voice per request, the
  style as `instructions` (gpt-4o-mini-tts reads them). Raw PCM comes back.
  Local servers that speak this API (Kokoro-FastAPI, LocalAI, …) work with
  another base URL.
- **ElevenLabs** (`/v1/text-to-speech/{voice}`): one voice per request, raw
  PCM at 24 kHz.

All three give 16-bit mono PCM at 24 kHz, so their chunks can be joined.
-/

namespace EleAi

open Lean Ele

/-! ## Gemini -/

namespace SpeechGemini

/-- Gemini's prebuilt voices, in the order EleTts has always given them. -/
def voices : List String := ["Kore", "Puck", "Charon", "Gacrux", "Leda", "Orus", "Aoede", "Fenrir"]

/-- The request body for some turns. Only the turns' own speakers (at most
two) are configured: one speaker gets a single voice, two get a
multi-speaker config. A speaker with no voice gets `Kore`. A language code,
if given, goes in `speechConfig.languageCode`: Google's guide says accent
belongs to the voice and locale, not to the style text. -/
def requestJson (allVoices styles : List (String × String)) (turns : List Speech.Turn)
    (language : Option String := none) : Json :=
  let voices := (Speech.speakers turns).map fun s => (s, (allVoices.lookup s).getD "Kore")
  let multi := voices.length > 1
  let part (t : Speech.Turn) : Json :=
    let metadata : List (String × Json) :=
      (if multi then [("speaker", (t.speaker : Json))] else [])
        ++ ((styles.lookup t.speaker).map fun s => ("style", (s : Json))).toList
    Json.mkObj <| ("text", (t.text : Json)) ::
      (if metadata.isEmpty then [] else [("speech_metadata", Json.mkObj metadata)])
  let voice (name : String) : Json :=
    Json.mkObj [("prebuiltVoiceConfig", Json.mkObj [("voiceName", name)])]
  let lang : List (String × Json) := (language.map fun l => ("languageCode", (l : Json))).toList
  let speech : Json :=
    if multi then
      Json.mkObj <| [("multiSpeakerVoiceConfig", Json.mkObj [("speakerVoiceConfigs", Json.arr
        (voices.map fun (s, v) => Json.mkObj [("speaker", s), ("voiceConfig", voice v)]).toArray)])] ++ lang
    else Json.mkObj <| [("voiceConfig", voice (voices.head?.map (·.2) |>.getD "Kore"))] ++ lang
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

/-- The wait Gemini asks for in a 429 answer, in milliseconds:
`error.details[].retryDelay`, such as `"32s"` or `"32.4s"`, rounded up. -/
def retryDelayMs (body : String) : Option Nat := do
  let json ← (Json.parse body).toOption
  let details ← ((json.getObjValD "error").getObjValD "details").getArr?.toOption
  let delay ← details.toList.findSome? fun d => (d.getObjValAs? String "retryDelay").toOption
  let secs ← (String.ofList (delay.toList.takeWhile Char.isDigit)).toNat?
  let frac := (delay.toList.dropWhile Char.isDigit).any Char.isDigit
  pure ((secs + if frac then 1 else 0) * 1000)

def request (cfg : SpeechConfig) (req : Speech.Request) : Http.Request :=
  { method := "POST",
    url := s!"{cfg.baseUrl}/models/{cfg.model}:generateContent",
    headers := (cfg.apiKey.map (("x-goog-api-key", ·))).toList ++
      [("Content-Type", "application/json")] ++ cfg.headers,
    body := (requestJson req.voices req.styles req.turns req.language).compress }

def parse (body : ByteArray) : Except String Speech.Audio := do
  let some text := String.fromUTF8? body | throw "the answer is not text"
  pure { pcm := ← audioOf text }

end SpeechGemini

def SpeechProvider.gemini : SpeechProvider :=
  { name := "gemini", maxSpeakers := 2, defaultVoices := SpeechGemini.voices,
    baseUrl := "https://generativelanguage.googleapis.com/v1beta",
    model := "gemini-3.8-flash-tts", keyVar := "GEMINI_API_KEY",
    request := SpeechGemini.request, parse := SpeechGemini.parse,
    retryDelayMs := SpeechGemini.retryDelayMs }

/-! ## OpenAI-compatible -/

namespace SpeechOpenAI

/-- OpenAI's built-in voices. -/
def voices : List String :=
  ["coral", "ash", "sage", "verse", "nova", "onyx", "shimmer", "ballad", "alloy", "echo", "fable"]

/-- The request body: one voice, the text, raw PCM, and the speaker's style
as `instructions` if there is one. -/
def requestJson (cfg : SpeechConfig) (req : Speech.Request) : Json :=
  let speaker := (req.turns.head?.map (·.speaker)).getD ""
  let style := req.styles.lookup speaker
  Json.mkObj <| [("model", (cfg.model : Json)), ("input", (req.text : Json)),
    ("voice", (((req.voices.lookup speaker).getD (voices.headD "")) : Json)),
    ("response_format", "pcm")] ++ (style.map fun s => ("instructions", (s : Json))).toList

def request (cfg : SpeechConfig) (req : Speech.Request) : Http.Request :=
  { method := "POST", url := s!"{cfg.baseUrl}/audio/speech",
    headers := (cfg.apiKey.map (("Authorization", "Bearer " ++ ·))).toList ++
      [("Content-Type", "application/json")] ++ cfg.headers,
    body := (requestJson cfg req).compress }

/-- The answer is the audio itself; a WAV (some local servers ignore
`response_format`) is unwrapped. -/
def parse (body : ByteArray) : Except String Speech.Audio :=
  if body.size == 0 then .error "the answer is empty" else .ok { pcm := Wav.pcmOf body }

end SpeechOpenAI

def SpeechProvider.openai : SpeechProvider :=
  { name := "openai", maxSpeakers := 1, defaultVoices := SpeechOpenAI.voices,
    baseUrl := "https://api.openai.com/v1", model := "gpt-4o-mini-tts", keyVar := "OPENAI_API_KEY",
    request := SpeechOpenAI.request, parse := SpeechOpenAI.parse }

/-! ## ElevenLabs -/

namespace SpeechElevenLabs

/-- A few of ElevenLabs' premade voices, by id (Rachel, Adam, Bella,
Antoni, Elli, Josh). Any voice id from the account's library works. -/
def voices : List String :=
  ["21m00Tcm4TlvDq8ikWAM", "pNInz6obpgDQGcFmaJgB", "EXAVITQu4vr4xnSDxMaL",
   "ErXwobaYiN019PkySvjV", "MF3mGyEYCl7XYWbV9V6O", "TxGEqnHWrfWFTfGW9XjX"]

def request (cfg : SpeechConfig) (req : Speech.Request) : Http.Request :=
  let speaker := (req.turns.head?.map (·.speaker)).getD ""
  let voice := (req.voices.lookup speaker).getD (voices.headD "")
  { method := "POST", url := s!"{cfg.baseUrl}/text-to-speech/{voice}?output_format=pcm_24000",
    headers := (cfg.apiKey.map (("xi-api-key", ·))).toList ++
      [("Content-Type", "application/json")] ++ cfg.headers,
    body := (Json.mkObj [("text", (req.text : Json)), ("model_id", (cfg.model : Json))]).compress }

end SpeechElevenLabs

def SpeechProvider.elevenlabs : SpeechProvider :=
  { name := "elevenlabs", maxSpeakers := 1, defaultVoices := SpeechElevenLabs.voices,
    baseUrl := "https://api.elevenlabs.io/v1", model := "eleven_multilingual_v2",
    keyVar := "ELEVENLABS_API_KEY",
    request := SpeechElevenLabs.request, parse := SpeechOpenAI.parse }

/-- The providers by name. -/
def SpeechProvider.all : List SpeechProvider :=
  [SpeechProvider.gemini, SpeechProvider.openai, SpeechProvider.elevenlabs]

def SpeechProvider.byName? (name : String) : Option SpeechProvider :=
  SpeechProvider.all.find? (·.name == name.toLower)

end EleAi
