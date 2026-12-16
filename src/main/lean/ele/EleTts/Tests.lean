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
def finish {es : List Sig} [Remove Async es [Slots (Except TtsError LaneResult), Abort TtsError, Console]]
    (x : Pending es ByteArray) : List String × Except String Nat :=
  let r := x |> Async.run 10000 |> Var.run ([] : List (Nat × Except TtsError LaneResult))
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

/-! ## Headers and headings -/

def radio : String := "
Speakers: Mira (voice Sulafat), Arjun (voice Sadaltager)
Style instructions (paste into the style box): Mira is warm. Arjun is dry. Both speak slowly.
===== Cold open =====
Mira: DUM DUM da. <short pause> Which row?
===== Segment 1: The book =====
Arjun: Style: that is a word I would use.
===== Close =====
"

-- Neither the header nor a heading is spoken, even one with a colon.
#guard parse radio == [
  { speaker := "Mira", text := "DUM DUM da. <short pause> Which row?" },
  { speaker := "Arjun", text := "Style: that is a word I would use." }]
#guard headerVoices radio == [("Mira", "Sulafat"), ("Arjun", "Sadaltager")]
-- A speaker gets their own sentences and the shared ones.
#guard headerStyles radio ==
  [("Mira", "Mira is warm. Both speak slowly."), ("Arjun", "Arjun is dry. Both speak slowly.")]
-- A script without a header has neither.
#guard headerVoices script == [] && headerStyles script == []
-- After the first turn, `Speakers:` is a speaker like any other.
#guard speakers (parse "A: one\nSpeakers: two") == ["A", "Speakers"]
#guard headerVoices "A: one\nSpeakers: A (voice Puck)" == []

#guard chooseVoices ["Mira", "Arjun"] [] == [("Mira", "Kore"), ("Arjun", "Puck")]
-- An earlier entry (the command line) wins over a later one (the header).
#guard chooseVoices ["Mira", "Arjun"] ([("Mira", "Leda")] ++ headerVoices radio) ==
  [("Mira", "Leda"), ("Arjun", "Sadaltager")]

/-! ## The program, with `Speech` faked

Four bytes of audio per chunk. 300 ms at 24 kHz, 16-bit mono is 14400 bytes,
and four chunks have three gaps: 44 + 4 × 4 + 3 × 14400 = 43260. -/

def fourBytes : List Turn → Except TtsError ByteArray := fun _ => .ok ⟨#[0, 1, 2, 255]⟩

#guard finish (synthesize opts script |> Speech.runWith fourBytes |> Cache.none) matches
  (["4 turns in 4 chunks: 0 already done, 4 to make, 4 at a time", _, _, _, _], .ok 43260)

-- A failing chunk: the others still finish, then the error is raised.
#guard failsWith "EleTts.TtsError.badResponse"
  (finish (synthesize opts script |> Speech.runWith (fun turns =>
    if turns.any (·.speaker == "Guest") then .error (.badResponse "no audio") else fourBytes turns)
    |> Cache.none)).2

/-! ## Resuming and the quota

Chunks found in the cache are not synthesized again. -/

-- The first two chunks are cached: only the other two are made.
def firstTwo : String → Option ByteArray := fun key =>
  if (chunk opts.maxChunk (parse script)).take 2 |>.any (chunkKey · == key) then some ⟨#[7, 7, 7, 7]⟩
  else none

#guard finish (synthesize opts script |> Speech.runWith fourBytes |> Cache.runWith firstTwo) matches
  (["4 turns in 4 chunks: 2 already done, 2 to make, 2 at a time", _, _], .ok 43260)

-- Everything cached: nothing is requested, and the audio is still in order.
#guard finish (synthesize opts script |> Speech.runWith (fun _ => .error (.badResponse "called"))
    |> Cache.runWith (fun _ => some ⟨#[7, 7, 7, 7]⟩)) matches
  (["4 turns in 4 chunks: 4 already done, 0 to make, 0 at a time"], .ok 43260)

-- Lanes share chunks round robin.
#guard lanes 3 [0, 1, 2, 3, 4, 5, 6] == [[0, 3, 6], [1, 4], [2, 5]]

-- With a quota of 1 a minute, chunks are made one at a time, in order.
#guard finish (synthesize { opts with requestsPerMinute := 1 } script
    |> Speech.runWith fourBytes |> Cache.none) matches
  (["4 turns in 4 chunks: 0 already done, 4 to make, 1 at a time",
    "  chunk 1/4: 4 bytes", "  chunk 2/4: 4 bytes", "  chunk 3/4: 4 bytes", "  chunk 4/4: 4 bytes"],
   .ok 43260)

/-! ## More than two speakers

Gemini takes at most two speakers per request, so a chunk ends where a third
speaker would join it, even when there is room for more text. -/

def panel : String := "
Speakers: Ravi (voice Puck), Lakshmi (voice Gacrux), Nikhil (voice Charon), Sharada (voice Kore)
Ravi: Who checks the checker?
Lakshmi: Is the logic consistent?
Ravi: And the code?
Nikhil: The code was the part that failed.
Sharada: Which is rather worse.
Nikhil: Much worse.
"

#guard ((chunk 1500 (parse panel)).map (·.map (·.speaker))) ==
  [["Ravi", "Lakshmi", "Ravi"], ["Nikhil", "Sharada", "Nikhil"]]
#guard (chunk 1500 (parse panel)).all fun c => decide (AtMostTwo c)
#guard chooseVoices (speakers (parse panel)) (headerVoices panel) ==
  [("Ravi", "Puck"), ("Lakshmi", "Gacrux"), ("Nikhil", "Charon"), ("Sharada", "Kore")]
-- Without a header, speakers get the default voices in order.
#guard chooseVoices ["A", "B", "C", "D"] [] ==
  [("A", "Kore"), ("B", "Puck"), ("C", "Charon"), ("D", "Gacrux")]

-- A script with four speakers is synthesized, two chunks here.
#guard finish (synthesize {} panel |> Speech.runWith fourBytes |> Cache.none) matches
  (["6 turns in 2 chunks: 0 already done, 2 to make, 2 at a time", _, _], .ok _)

/-! ## The Gemini handler, with `Http` faked -/

def gemini : GeminiConfig :=
  { apiKey := "test-key", voices := [("Host", "Kore"), ("Guest", "Puck")] }

/-- A Gemini answer carrying four bytes of audio. -/
def okResponse : Http.Response :=
  { status := 200,
    body := "{\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"AAEC/w==\"}}]}}]}" }

/-- The whole tool, with every request answered by `fake`. -/
def viaFake (fake : Http.Request → Except HttpError Http.Response) : List String × Except String Nat :=
  finish (synthesize opts script |> Speech.viaGemini gemini |> Cache.none |> Http.runWith fake |> Usage.unlimited)

#guard viaFake (fun _ => .ok okResponse) matches
  (["4 turns in 4 chunks: 0 already done, 4 to make, 4 at a time", _, _, _, _], .ok 43260)

-- Every request goes to the configured model, with the key and JSON.
#guard viaFake (fun req =>
    if req.url.endsWith "/models/gemini-3.8-flash-tts:generateContent"
      && req.headers.contains ("x-goog-api-key", "test-key")
      && req.headers.contains ("Content-Type", "application/json")
    then .ok okResponse else .error (.transport "unexpected request")) matches (_, .ok 43260)

-- The request asks for raw PCM.
#guard ((requestJson gemini.voices [] (parse script)).getObjValD "generationConfig"
  |>.getObjValD "responseFormat" |>.getObjValD "audio"
  |>.getObjValAs? String "mimeType").toOption == some "AUDIO_L16"

-- Each turn carries its speaker, and its style if there is one.
def partsOf (voices styles : List (String × String)) (turns : List Turn) : String :=
  (((requestJson voices styles turns).getObjValD "contents").getArrVal? 0
    |>.toOption.getD .null |>.getObjValD "parts").compress

#guard partsOf gemini.voices [("Host", "Warm.")] [⟨"Host", "Hi"⟩, ⟨"Guest", "Yo"⟩] ==
  "[{\"speech_metadata\":{\"speaker\":\"Host\",\"style\":\"Warm.\"},\"text\":\"Hi\"}," ++
  "{\"speech_metadata\":{\"speaker\":\"Guest\"},\"text\":\"Yo\"}]"
-- One speaker: no `speaker` field, and no metadata without a style.
#guard partsOf [("Host", "Kore")] [("Host", "Warm.")] [⟨"Host", "Hi"⟩] ==
  "[{\"speech_metadata\":{\"style\":\"Warm.\"},\"text\":\"Hi\"}]"
#guard partsOf [("Host", "Kore")] [] [⟨"Host", "Hi"⟩] == "[{\"text\":\"Hi\"}]"

-- A request configures only its own chunk's speakers.
def speakerConfigs (voices : List (String × String)) (turns : List Turn) : String :=
  ((requestJson voices [] turns).getObjValD "generationConfig"
    |>.getObjValD "speechConfig").compress

def panelVoices : List (String × String) := chooseVoices (speakers (parse panel)) (headerVoices panel)

#guard speakerConfigs panelVoices [⟨"Nikhil", "Hi"⟩, ⟨"Sharada", "Yo"⟩] ==
  "{\"multiSpeakerVoiceConfig\":{\"speakerVoiceConfigs\":[" ++
  "{\"speaker\":\"Nikhil\",\"voiceConfig\":{\"prebuiltVoiceConfig\":{\"voiceName\":\"Charon\"}}}," ++
  "{\"speaker\":\"Sharada\",\"voiceConfig\":{\"prebuiltVoiceConfig\":{\"voiceName\":\"Kore\"}}}]}}"
-- A chunk with one speaker gets that speaker's voice, alone.
#guard speakerConfigs panelVoices [⟨"Lakshmi", "Hi"⟩] ==
  "{\"voiceConfig\":{\"prebuiltVoiceConfig\":{\"voiceName\":\"Gacrux\"}}}"
#guard partsOf panelVoices [] [⟨"Lakshmi", "Hi"⟩] == "[{\"text\":\"Hi\"}]"

-- A permanent error (400) is not retried: it becomes `TtsError.http`.
#guard failsWith "EleTts.TtsError.http (Ele.HttpError.status 400"
  (viaFake fun _ => .ok { status := 400, body := "bad request" }).2

-- A rate limit (429) is retried `retries` times per chunk, then raised.
#guard ((viaFake fun _ => .ok { status := 429, body := "slow down" }).1.filter
  (·.startsWith "  retrying")).length == 4 * gemini.retries

-- A rate limit waits for Gemini's `retryDelay`, or a minute if that is shorter.
def tooMany (delay : String) : String :=
  "{\"error\":{\"code\":429,\"details\":[{\"@type\":\"Help\"}," ++
  "{\"@type\":\"type.googleapis.com/google.rpc.RetryInfo\",\"retryDelay\":\"" ++ delay ++ "\"}]}}"

#guard retryDelayMs (tooMany "32s") == some 32000
#guard retryDelayMs (tooMany "32.45s") == some 33000
#guard retryDelayMs "not json" == none
#guard waitFor gemini 2000 (.status 429 (tooMany "32s")) == some 60000
#guard waitFor gemini 2000 (.status 429 (tooMany "90s")) == some 90000
-- Transport errors (such as DNS) and server errors back off; a 400 is final.
#guard waitFor gemini 2000 (.transport "Could not resolve host") == some 2000
#guard waitFor gemini 4000 (.status 503 "") == some 4000
#guard waitFor gemini 2000 (.status 400 "") == none

-- A rate limit that asks for longer than `maxWaitMs` (an hourly or daily
-- quota) is not waited out: the chunk fails at once with `TtsError.quota`,
-- with no retries, so the run stops with its finished chunks saved.
def dailyQuota : List String × Except String Nat :=
  viaFake fun _ => .ok { status := 429, body := tooMany "3641s" }
#guard failsWith "EleTts.TtsError.quota\n  3641000" dailyQuota.2
#guard (dailyQuota.1.filter (·.startsWith "  retrying")).isEmpty

-- When our own count says the daily limit is used up for the next hour,
-- nothing is sent: the chunk fails with `TtsError.limit` (a request would
-- have failed with HTTP 400 here).
#guard failsWith "EleTts.TtsError.limit 3600000 \"daily\" 100"
  (finish (synthesize opts script |> Speech.viaGemini gemini |> Cache.none
    |> Http.runWith (fun _ => .ok { status := 400, body := "sent" })
    |> Usage.runWith (some (3600000, { name := "daily", max := 100, window := .day })))).2

-- A response without audio becomes `TtsError.badResponse`.
#guard failsWith "EleTts.TtsError.badResponse"
  (viaFake fun _ => .ok { status := 200, body := "{}" }).2

end EleTts.Tests
