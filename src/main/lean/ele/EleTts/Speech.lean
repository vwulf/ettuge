import Ele
import EleTts.Script
import EleAi.Speech
import EleAi.Audio

/-!
# The podcast program, in its own terms

`synthesize` needs one thing from the outside world: turning a chunk of turns
into audio. That is EleAi's `Speech` effect. The program does not mention
HTTP, providers, retries or API keys; a handler decides how speech is made:

- `Speech.viaMetered p cfg` (in `Metered.lean`) turns each chunk into a
  request to provider `p` (Gemini, OpenAI-compatible, ElevenLabs) over
  `Http`, counted against the model's quotas, with retries;
- EleAi's `Speech.via p cfg` does the same without the quota count;
- `Speech.runWith f` makes audio with a pure function, for tests.

This is the service pattern of Kyo and ZIO: a domain effect, interpreted by
a handler in terms of a lower-level one.
-/

namespace EleTts
open Ele EleAi

/-- What can go wrong: EleAi's `SpeechError`. A script that cannot be read is
`SpeechError.input`. -/
abbrev TtsError := SpeechError

/-- Speak one chunk with the script's voices and styles, as 24 kHz mono PCM
(every provider here gives that); a failure is raised as `TtsError`. -/
def say {es : List Sig} [Member Speech es] [Member (Abort TtsError) es]
    (voices styles : List (String × String)) (turns : List Turn) (language : Option String := none) :
    Pending es ByteArray := do
  let audio ← Speech.speak { turns, voices, styles, language }
  if audio.sampleRate != Wav.sampleRate || audio.channels != Wav.channels then
    Abort.fail (SpeechError.badResponse
      s!"audio at {audio.sampleRate} Hz, {audio.channels} channel(s); expected {Wav.sampleRate} Hz mono")
  pure audio.pcm

/-! ## A cache of finished chunks

So that a run that stops part way (a dead battery, a quota) can be resumed,
each chunk's audio is stored under a key computed from its turns, and a
later run skips the chunks it finds. The runtime keeps them as files
(`Cache.io` in `Main.lean`); tests use a pure function or no cache at all. -/

inductive CacheOp where
  | get : String → CacheOp
  | put : String → ByteArray → CacheOp

abbrev Cache : Sig :=
  { Op := CacheOp, Ret := fun | .get _ => Option ByteArray | .put _ _ => Unit }

namespace Cache
variable {es es' : List Sig} {α : Type}

def get [Member Cache es] (key : String) : Pending es (Option ByteArray) := send Cache (.get key)
def put [Member Cache es] (key : String) (data : ByteArray) : Pending es Unit := send Cache (.put key data)

/-- A read-only cache given by a function: a handler for tests. -/
def runWith [Remove Cache es es'] (f : String → Option ByteArray) (x : Pending es α) : Pending es' α :=
  x.handle (e := Cache) .pure fun o k => match o with
    | .get key => k (f key)
    | .put _ _ => k ()

/-- No cache: every chunk is synthesized. -/
def none [Remove Cache es es'] (x : Pending es α) : Pending es' α := runWith (fun _ => Option.none) x

end Cache

/-- A chunk's cache key: a hash of its speakers and text. Voices, styles and
the model are not part of it; the runtime keeps one cache directory per
configuration. -/
def chunkKey (turns : List Turn) : String :=
  toString (hash ("\x01".intercalate (turns.map fun t => t.speaker ++ "\x00" ++ t.text)))

/-! ## The program -/

structure Options where
  /-- Largest chunk, in characters, unless a single turn is longer. -/
  maxChunk : Nat := 1500
  /-- Silence between chunks, in milliseconds. -/
  gapMs : Nat := 300
  /-- How many requests may be in flight at once: the chunks are shared
  among this many lanes. Usually the per-minute quota (Gemini's Tier 1 for
  `gemini-3.8-flash-tts` is 10). The quota itself is kept by the speech
  handler's `Usage` count, which every request (retries too) goes through.
  `0` means every chunk at once. -/
  requestsPerMinute : Nat := 10
  /-- The most speakers one request may hold: the provider's
  (`SpeechProvider.maxSpeakers`; Gemini 2, the others 1). -/
  maxSpeakers : Nat := 2
  /-- A voice for each speaker, and how each should sound. -/
  voices : List (String × String) := []
  styles : List (String × String) := []
  /-- The script's `Language:` header, a BCP-47 code such as `en-IN`. -/
  language : Option String := none

/-- One lane's results: each chunk's index and its audio. -/
abbrev LaneResult := List (Nat × ByteArray)

/-- The effects `synthesize` needs. `Slots` holds the lanes' results; it is
`collectAll`'s, and is handled outside the scheduler. -/
abbrev Row := [Async, Speech, Cache, Slots (Except TtsError LaneResult), Abort TtsError, Console]

/-- A chunk still to make: its turns, its index in the script, its cache key. -/
abbrev Job := List Turn × Nat × String

/-- A lane: synthesize its chunks one after another, and store each finished
chunk in the cache at once. -/
def lane (opts : Options) (total : Nat) : List Job → Pending Row LaneResult
  | [] => pure []
  | (c, i, key) :: rest => do
    let pcm ← say opts.voices opts.styles c opts.language
    Cache.put key pcm
    Console.println s!"  chunk {i + 1}/{total}: {pcm.size} bytes"
    let more ← lane opts total rest
    pure ((i, pcm) :: more)

/-- Share items among `n` lanes, round robin: lane `w` gets items `w`,
`w + n`, `w + 2n`, … -/
def lanes {α : Type} (n : Nat) (xs : List α) : List (List α) :=
  (List.range n).map fun w => (xs.zipIdx.filter (·.2 % n == w)).map (·.1)

/-- Synthesize a whole script: check it, chunk it, take the chunks already in
the cache, synthesize the rest in parallel lanes that keep to the request
quota, and join all the audio in order into one WAV file. -/
def synthesize (opts : Options) (script : String) : Pending Row ByteArray := do
  let turns := parse script
  if turns.isEmpty then Abort.fail (SpeechError.input "no turns found (expected `Speaker: text` lines)")
  -- Each chunk has at most two speakers (`plan_atMostTwo`), as Gemini's
  -- multi-speaker TTS requires, or one (`plan_one`) for providers that take
  -- one voice per request; a script may have any number.
  let chunks := plan opts.maxSpeakers opts.maxChunk turns
  let mut done : LaneResult := []
  let mut todo : List Job := []
  for (c, i) in chunks.zipIdx do
    let key := chunkKey c
    match ← Cache.get key with
    | some pcm => done := done ++ [(i, pcm)]
    | none => todo := todo ++ [(c, i, key)]
  let n := if opts.requestsPerMinute == 0 then todo.length else opts.requestsPerMinute
  Console.println s!"{turns.length} turns in {chunks.length} chunks: {done.length} already done, {todo.length} to make, {min n todo.length} at a time"
  -- The handler's `Usage` count spaces the requests to the quota.
  let results ← Async.collectAll TtsError <|
    ((lanes n todo).filter (!·.isEmpty)).map (lane opts chunks.length)
  let pcms := ((done ++ results.flatten).mergeSort (fun a b => a.1 ≤ b.1)).map (·.2)
  let gap := opts.gapMs * Wav.sampleRate / 1000 * Wav.bytesPerFrame
  pure (Wav.wav (Wav.join gap pcms))

end EleTts
