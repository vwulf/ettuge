import Ele
import EleTts.Script
import EleTts.Audio

/-!
# Speech: the program, in its own terms

`synthesize` needs one thing from the outside world: turning a chunk of turns
into audio. That is the `Speech` effect. The program does not mention HTTP,
Gemini, retries or API keys; a handler decides how speech is made:

- `Speech.viaGemini` (in `Gemini.lean`) turns each chunk into a Gemini request
  over `Http`, with retries;
- `Speech.runWith f` makes audio with a pure function, for tests.

This is the service pattern of Kyo and ZIO: a domain effect, interpreted by
a handler in terms of a lower-level one.
-/

namespace EleTts
open Ele

/-- What can go wrong, as a typed error. -/
inductive TtsError where
  | script (message : String)
  | http (error : HttpError)
  | badResponse (message : String)
  /-- The provider asked to wait `waitMs` before the next request, longer
  than the run is willing to wait: a quota (hourly, daily) is used up. -/
  | quota (waitMs : Nat) (error : HttpError)
  deriving Repr

/-- What went wrong, for a person: plain words first, the details after.
With `debug`, the raw HTTP response follows. -/
def TtsError.explain (debug : Bool := false) : TtsError → String
  | .script m => s!"the script could not be read: {m}"
  | .http e => e.explain debug
  | .badResponse m => s!"the provider answered, but with no audio we could read: {m}"
  | .quota ms e =>
    s!"stopped: the provider's quota is used up and it asks to wait {Http.Explain.waitText ms}\n" ++
    e.explain debug

inductive SpeechOp where
  | synth : List Turn → SpeechOp

/-- Turning a chunk of turns into raw PCM audio, or a typed failure. -/
abbrev Speech : Sig := { Op := SpeechOp, Ret := fun _ => Except TtsError ByteArray }

namespace Speech
variable {es es' : List Sig} {α : Type}

/-- Synthesize a chunk; a failure is raised as `TtsError`. -/
def synth [Member Speech es] [Member (Abort TtsError) es] (turns : List Turn) : Pending es ByteArray :=
  (send Speech (.synth turns)).bind Abort.get

/-- Make speech with a pure function: a handler for tests. -/
def runWith [Remove Speech es es'] (f : List Turn → Except TtsError ByteArray) (x : Pending es α) :
    Pending es' α :=
  x.handle (e := Speech) .pure (fun o k => match o with | .synth turns => k (f turns))

end Speech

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
  /-- The provider's request quota per minute (Gemini's Tier 1 for
  `gemini-3.8-flash-tts` is 10). The chunks are shared among this many
  lanes, and each lane waits a minute between its requests, so no more than
  this many requests start in any minute. `0` means no limit: every chunk at
  once. -/
  requestsPerMinute : Nat := 10

/-- One lane's results: each chunk's index and its audio. -/
abbrev LaneResult := List (Nat × ByteArray)

/-- The effects `synthesize` needs. `Slots` holds the lanes' results; it is
`collectAll`'s, and is handled outside the scheduler. -/
abbrev Row := [Async, Speech, Cache, Slots (Except TtsError LaneResult), Abort TtsError, Console]

/-- A chunk still to make: its turns, its index in the script, its cache key. -/
abbrev Job := List Turn × Nat × String

/-- A lane: synthesize its chunks one after another, waiting `paceMs`
between requests, and store each finished chunk in the cache at once. -/
def lane (total paceMs : Nat) (first : Bool) : List Job → Pending Row LaneResult
  | [] => pure []
  | (c, i, key) :: rest => do
    if !first then Async.sleep paceMs
    let pcm ← Speech.synth c
    Cache.put key pcm
    Console.println s!"  chunk {i + 1}/{total}: {pcm.size} bytes"
    let more ← lane total paceMs false rest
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
  if turns.isEmpty then Abort.fail (TtsError.script "no turns found (expected `Speaker: text` lines)")
  -- Each chunk has at most two speakers (`chunk_atMostTwo`), as Gemini's
  -- multi-speaker TTS requires; a script may have more.
  let chunks := chunk opts.maxChunk turns
  let mut done : LaneResult := []
  let mut todo : List Job := []
  for (c, i) in chunks.zipIdx do
    let key := chunkKey c
    match ← Cache.get key with
    | some pcm => done := done ++ [(i, pcm)]
    | none => todo := todo ++ [(c, i, key)]
  let n := if opts.requestsPerMinute == 0 then todo.length else opts.requestsPerMinute
  let paceMs := if opts.requestsPerMinute == 0 then 0 else 60000
  Console.println s!"{turns.length} turns in {chunks.length} chunks: {done.length} already done, {todo.length} to make, {min n todo.length} at a time"
  -- Lane `w` starts `w / n` of a minute in, so the first requests are spread
  -- over the first minute instead of arriving together.
  let results ← Async.collectAll TtsError <|
    ((lanes n todo).filter (!·.isEmpty)).zipIdx.map fun (l, w) => do
      if w > 0 then Async.sleep (w * paceMs / n)
      lane chunks.length paceMs true l
  let pcms := ((done ++ results.flatten).mergeSort (fun a b => a.1 ≤ b.1)).map (·.2)
  let gap := opts.gapMs * Wav.sampleRate / 1000 * Wav.bytesPerFrame
  pure (Wav.wav (Wav.join gap pcms))

end EleTts
