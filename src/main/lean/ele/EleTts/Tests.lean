import EleTts.Gemini

/-!
# The TTS tool against a fake Gemini

The whole program runs on the pure scheduler with every effect handled
purely: `Http` is answered by a function standing in for Gemini, and
`Console` lines are collected. No network, no API key, deterministic: these
run in CI.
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

def cfg : Config :=
  { apiKey := "test-key", voices := [("Host", "Kore"), ("Guest", "Puck")], maxChunk := 80 }

/-- Four bytes of audio per chunk, in the shape Gemini answers with. -/
def okResponse : Http.Response :=
  { status := 200,
    body := "{\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"AAEC/w==\"}}]}}]}" }

/-- Run `synthesize` with every request answered by `fake`. Returns the log
and the result: the WAV size, or the typed error. -/
def runWith (fake : Http.Request → Except HttpError Http.Response) (c : Config := cfg)
    (s : String := script) : List String × Except String Nat :=
  let r := synthesize c s
    |> Async.run 10000
    |> Var.run ([] : List (Nat × Except TtsError ByteArray))
    |> Abort.run TtsError |> Abort.run HttpError
    |> Http.runWith fake |> Console.run |> Pending.run
  (r.1, match r.2 with
    | .ok (.ok (_, some wav)) => .ok wav.size
    | .ok (.ok (_, none))     => .error "out of fuel"
    | .ok (.error e)          => .error (toString (repr e))
    | .error e                => .error (toString (repr e)))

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
#guard (chunk cfg.maxChunk (parse script)).length == 4

/-! ## Success: four chunks of 4 bytes, joined with 300 ms gaps

300 ms at 24 kHz, 16-bit mono is 14400 bytes, and four chunks have three
gaps: 44 + 4 × 4 + 3 × 14400 = 43260. -/

#guard runWith (fun _ => .ok okResponse) matches
  (["4 turns in 4 chunks", _, _, _, _], .ok 43260)

/-! ## The request sent for each chunk -/

#guard (requestJson cfg.voices (parse script)).compress.length > 0
#guard ((requestJson cfg.voices (parse script)).getObjValD "generationConfig"
  |>.getObjValD "responseFormat" |>.getObjValD "audio"
  |>.getObjValAs? String "mimeType").toOption == some "AUDIO_L16"

/-! ## Typed failures -/

-- A permanent error (400) is not retried: it is raised as `TtsError.http`.
#guard failsWith "EleTts.TtsError.http (Ele.HttpError.status 400"
  (runWith fun _ => .ok { status := 400, body := "bad request" }).2

-- A rate limit (429) is retried `retries` times per chunk, then raised.
#guard ((runWith fun _ => .ok { status := 429, body := "slow down" }).1.filter
  (·.startsWith "  retrying")).length == 4 * cfg.retries

-- A response without audio is a `TtsError.badResponse`.
#guard failsWith "EleTts.TtsError.badResponse" (runWith fun _ => .ok { status := 200, body := "{}" }).2

-- A script with three speakers is rejected before any request.
#guard (runWith (fun _ => .ok okResponse) cfg "A: one\nB: two\nC: three") matches
  ([], .error _)
#guard failsWith "EleTts.TtsError.script"
  (runWith (fun _ => .ok okResponse) cfg "A: one\nB: two\nC: three").2

end EleTts.Tests
