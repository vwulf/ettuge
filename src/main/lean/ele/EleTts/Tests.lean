import EleTts.Gemini

/-!
# Tests, at two levels

Everything runs on the pure scheduler with every effect handled purely: no
network, no API key, deterministic, so CI runs it.

- **The program**, with `Speech` faked: chunking, parallel synthesis, joining,
  and script errors.
- **The Gemini handler**, with `Http` faked: the request format, retries and
  the translation of HTTP failures into `TtsError`.
-/

namespace EleTts.Tests
open Ele EleTts

def script : String := "
Host: Welcome to Read the Verse. Today, Piṅgala.
Guest: Piṅgala wrote the Chandaḥśāstra, a treatise on metre.
Host: And in it, a way of counting patterns
of long and short syllables.
Guest: Which turns out to be binary numbers.
"

def opts : Options := { maxChunk := 80 }

/-- Run the rest of the pipeline once `Speech` has been handled: the
scheduler, the shared slots, typed errors, and the log. Returns the log and
the WAV size or the error. -/
def finish {es : List Sig} [Remove Async es [Slots (Except TtsError ByteArray), Abort TtsError, Console]]
    (x : Pending es ByteArray) : List String × Except String Nat :=
  let r := x |> Async.run 10000 |> Var.run ([] : List (Nat × Except TtsError ByteArray))
    |> Abort.run TtsError |> Console.run |> Pending.run
  (r.1, match r.2 with
    | .ok (_, some wav) => .ok wav.size
    | .ok (_, none)     => .error "out of fuel"
    | .error e          => .error (toString (repr e)))

/-- Whether a result is an error whose description starts with `kind`. -/
def failsWith (kind : String) : Except String Nat → Bool
  | .error s => s.startsWith kind
  | .ok _    => false

/-! ## The script and its chunks -/

#guard (parse script).length == 4
#guard speakers (parse script) == ["Host", "Guest"]
-- A line without a speaker continues the previous turn.
#guard (parse script)[2]?.map (·.text) ==
  some "And in it, a way of counting patterns of long and short syllables."
#guard (chunk opts.maxChunk (parse script)).length == 4

/-! ## The program, with `Speech` faked

Four bytes of audio per chunk. 300 ms at 24 kHz, 16-bit mono is 14400 bytes,
and four chunks have three gaps: 44 + 4 × 4 + 3 × 14400 = 43260. -/

def fourBytes : List Turn → Except TtsError ByteArray := fun _ => .ok ⟨#[0, 1, 2, 255]⟩

#guard finish (synthesize opts script |> Speech.runWith fourBytes) matches
  (["4 turns in 4 chunks", _, _, _, _], .ok 43260)

-- A failing chunk: the others still finish, then the error is raised.
#guard failsWith "EleTts.TtsError.badResponse"
  (finish (synthesize opts script |> Speech.runWith fun turns =>
    if turns.any (·.speaker == "Guest") then .error (.badResponse "no audio") else fourBytes turns)).2

-- A script with three speakers is rejected before any speech is made.
#guard finish (synthesize opts "A: one\nB: two\nC: three" |> Speech.runWith fourBytes) matches
  ([], .error _)

/-! ## The Gemini handler, with `Http` faked -/

def gemini : GeminiConfig :=
  { apiKey := "test-key", voices := [("Host", "Kore"), ("Guest", "Puck")] }

/-- A Gemini answer carrying four bytes of audio. -/
def okResponse : Http.Response :=
  { status := 200,
    body := "{\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"AAEC/w==\"}}]}}]}" }

/-- The whole tool, with every request answered by `fake`. -/
def viaFake (fake : Http.Request → Except HttpError Http.Response) : List String × Except String Nat :=
  finish (synthesize opts script |> Speech.viaGemini gemini |> Http.runWith fake)

#guard viaFake (fun _ => .ok okResponse) matches
  (["4 turns in 4 chunks", _, _, _, _], .ok 43260)

-- Every request goes to the configured model, with the key and JSON.
#guard viaFake (fun req =>
    if req.url.endsWith "/models/gemini-3.8-flash-tts:generateContent"
      && req.headers.contains ("x-goog-api-key", "test-key")
      && req.headers.contains ("Content-Type", "application/json")
    then .ok okResponse else .error (.transport "unexpected request")) matches (_, .ok 43260)

-- The request asks for raw PCM.
#guard ((requestJson gemini.voices (parse script)).getObjValD "generationConfig"
  |>.getObjValD "responseFormat" |>.getObjValD "audio"
  |>.getObjValAs? String "mimeType").toOption == some "AUDIO_L16"

-- A permanent error (400) is not retried: it becomes `TtsError.http`.
#guard failsWith "EleTts.TtsError.http (Ele.HttpError.status 400"
  (viaFake fun _ => .ok { status := 400, body := "bad request" }).2

-- A rate limit (429) is retried `retries` times per chunk, then raised.
#guard ((viaFake fun _ => .ok { status := 429, body := "slow down" }).1.filter
  (·.startsWith "  retrying")).length == 4 * gemini.retries

-- A response without audio becomes `TtsError.badResponse`.
#guard failsWith "EleTts.TtsError.badResponse"
  (viaFake fun _ => .ok { status := 200, body := "{}" }).2

end EleTts.Tests
