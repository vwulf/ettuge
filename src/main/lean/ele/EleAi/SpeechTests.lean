import EleAi.SpeechProviders

/-!
# Tests of the `Speech` layer

Pure, as everywhere in Ele: `Http` is answered by a function, the clock is a
test clock, and nothing leaves the process.

- The three providers' request formats, and how their answers are read.
- `Speech.via`: a request with more speakers than the provider takes is
  refused before anything is sent; transient failures are retried, with the
  provider's own wait (Gemini's `retryDelay`) when it names one; a
  permanent failure is not.

EleTts's tests cover the podcast program over this effect.
-/

namespace EleAi.SpeechTests

open Lean Ele EleAi

abbrev Row := [Speech, Abort SpeechError, Clock, Random, Log]

def two : Speech.Request :=
  { turns := [⟨"Host", "Hello."⟩, ⟨"Guest", "Hi."⟩, ⟨"Host", "Shall we?"⟩],
    voices := [("Host", "Kore"), ("Guest", "Puck")], styles := [("Host", "Warm.")] }

def one : Speech.Request :=
  { turns := [⟨"Host", "Hello."⟩, ⟨"Host", "Shall we?"⟩],
    voices := [("Host", "coral")], styles := [("Host", "Warm and slow.")] }

/-! ## Request formats -/

def geminiCfg : SpeechConfig := SpeechProvider.gemini.config (some "g-key")
def openaiCfg : SpeechConfig := SpeechProvider.openai.config (some "o-key")
def elevenCfg : SpeechConfig := SpeechProvider.elevenlabs.config (some "e-key")

#guard (SpeechProvider.gemini.request geminiCfg two).url ==
  "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash-tts:generateContent"
#guard (SpeechProvider.gemini.request geminiCfg two).headers.contains ("x-goog-api-key", "g-key")

#guard (SpeechProvider.openai.request openaiCfg one).url == "https://api.openai.com/v1/audio/speech"
#guard (SpeechProvider.openai.request openaiCfg one).headers.contains ("Authorization", "Bearer o-key")
-- One voice, the turns as one passage, raw PCM, and the style as instructions.
#guard (SpeechProvider.openai.request openaiCfg one).body ==
  "{\"input\":\"Hello.\\n\\nShall we?\",\"instructions\":\"Warm and slow.\"," ++
  "\"model\":\"gpt-4o-mini-tts\",\"response_format\":\"pcm\",\"voice\":\"coral\"}"
-- A local server: another base URL, and no key, so no Authorization header.
def localCfg : SpeechConfig :=
  SpeechProvider.openai.config none (some "kokoro") (some "http://localhost:8880/v1")
#guard let r := SpeechProvider.openai.request localCfg one
  r.url == "http://localhost:8880/v1/audio/speech" && r.headers.all (·.1 != "Authorization")

#guard (SpeechProvider.elevenlabs.request elevenCfg { one with voices := [("Host", "abc123")] }).url ==
  "https://api.elevenlabs.io/v1/text-to-speech/abc123?output_format=pcm_24000"
#guard (SpeechProvider.elevenlabs.request elevenCfg one).headers.contains ("xi-api-key", "e-key")
-- A speaker without a voice gets the provider's first one.
#guard (SpeechProvider.elevenlabs.request elevenCfg { one with voices := [] }).url.startsWith
  "https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM"

/-! ## Reading answers -/

#guard match SpeechProvider.gemini.parse
    "{\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"AAEC/w==\"}}]}}]}".toUTF8 with
  | .ok a => a.pcm.toList == [0, 1, 2, 255] && a.sampleRate == 24000
  | .error _ => false
#guard SpeechProvider.gemini.parse "{}".toUTF8 matches .error _
-- OpenAI and ElevenLabs answer with the audio itself; a WAV is unwrapped.
#guard match SpeechProvider.openai.parse ⟨#[9, 8, 7, 6]⟩ with
  | .ok a => a.pcm.toList == [9, 8, 7, 6] | .error _ => false
#guard match SpeechProvider.openai.parse (Wav.wav ⟨#[9, 8]⟩) with
  | .ok a => a.pcm.toList == [9, 8] | .error _ => false
#guard SpeechProvider.elevenlabs.parse ByteArray.empty matches .error _

/-! ## Voices -/

#guard SpeechProvider.gemini.chooseVoices ["A", "B", "C"] [("B", "Leda")] ==
  [("A", "Kore"), ("B", "Leda"), ("C", "Charon")]
#guard SpeechProvider.openai.chooseVoices ["A", "B"] [] == [("A", "coral"), ("B", "ash")]
#guard (SpeechProvider.byName? "OpenAI").map (·.name) == some "openai"
#guard (SpeechProvider.byName? "festival").isNone

/-! ## The handler -/

/-- Speak `req` through `p`, answering every request with `fake`, and count
the requests sent. -/
def run (p : SpeechProvider) (cfg : SpeechConfig) (req : Speech.Request)
    (fake : Nat → Http.Request → Except HttpError Http.Response) :
    Nat × Nat × Except SpeechError Speech.Audio :=
  -- `Http` answered with a counter: the n-th request gets `fake n`.
  let x : Pending Row Speech.Audio := Speech.speak req
  let r := x |> Speech.via p cfg
    |> Pending.handleS (e := Http) (fun (st : Nat × List Nat) a => .pure (st.1, a))
      (fun st o k => match o with
        | .send r => k (st.1 + 1, st.2) (Http.check (fake st.1 r))
        | .openStream r => match Http.check (fake st.1 r) with
          | .ok resp => k (st.1 + 1, st.2) (.ok { stream := ⟨st.1⟩, status := resp.status })
          | .error e => k (st.1 + 1, st.2) (.error e)
        | .next _ => k st (.ok none)
        -- Each stream's body is `abcd`, in one chunk.
        | .read s => if st.2.contains s.id then k st (.ok none)
          else k (st.1, s.id :: st.2) (.ok (some "abcd".toUTF8))
        | .close _ => k st ())
      (0, [])
    |> Abort.run SpeechError |> Clock.runTest 0 |> Random.runSeeded 1 |> Log.run |> Pending.run
  let (_, t, r) := r
  match r with
  | .ok (n, a) => (n, t, .ok a)
  | .error e => (0, t, .error e)

def rawOk : Nat → Http.Request → Except HttpError Http.Response :=
  fun _ _ => .ok { status := 200, body := "" }

-- OpenAI: the body is read as raw bytes (`fetchBytes`), one request.
#guard match run .openai openaiCfg one rawOk with
  | (1, 0, .ok a) => a.pcm.toList == "abcd".toUTF8.toList
  | _ => false

-- Two speakers to a one-voice provider: refused, nothing sent.
#guard match run .openai openaiCfg two rawOk with
  | (_, _, .error (.unsupported m)) => (m.splitOn "at most 1 speaker").length > 1
  | _ => false
-- Gemini takes two.
#guard SpeechProvider.gemini.check two matches .ok ()
#guard SpeechProvider.gemini.check { two with turns := two.turns ++ [⟨"Third", "Me too."⟩] }
  matches .error (.unsupported _)
#guard SpeechProvider.gemini.check { two with turns := [] } matches .error (.input _)

-- A server error is retried, with backoff, then succeeds.
#guard match run .openai openaiCfg one (fun n _ =>
    if n < 2 then .ok { status := 503, body := "busy" } else .ok { status := 200, body := "" }) with
  | (3, t, .ok _) => t > 0
  | _ => false

-- Gemini's `retryDelay` in a 429 sets the wait.
def tooMany : String :=
  "{\"error\":{\"code\":429,\"details\":[{\"@type\":\"type.googleapis.com/google.rpc.RetryInfo\"," ++
  "\"retryDelay\":\"7s\"}]}}"
#guard SpeechProvider.gemini.classify (.status 429 tooMany) == .retryAfter 7000
#guard SpeechProvider.openai.classify (.status 429 tooMany) == .retry

-- A permanent failure (400) is not retried.
#guard match run .openai openaiCfg one (fun _ _ => .ok { status := 400, body := "bad voice" }) with
  | (_, 0, .error (.http (.status 400 _ _))) => true
  | _ => false

end EleAi.SpeechTests
