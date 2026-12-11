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
  deriving Repr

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

/-! ## The program -/

structure Options where
  /-- Largest chunk, in characters, unless a single turn is longer. -/
  maxChunk : Nat := 1500
  /-- Silence between chunks, in milliseconds. -/
  gapMs : Nat := 300

/-- The effects `synthesize` needs. `Slots` holds the parallel results; it is
`collectAll`'s, and is handled outside the scheduler. -/
abbrev Row := [Async, Speech, Slots (Except TtsError ByteArray), Abort TtsError, Console]

/-- Synthesize a whole script: check it, chunk it, synthesize the chunks in
parallel, and join their audio in order into one WAV file. -/
def synthesize (opts : Options) (script : String) : Pending Row ByteArray := do
  let turns := parse script
  if turns.isEmpty then Abort.fail (TtsError.script "no turns found (expected `Speaker: text` lines)")
  let names := speakers turns
  if names.length > 2 then
    Abort.fail (TtsError.script s!"Gemini TTS takes at most 2 speakers, found {names}")
  let chunks := chunk opts.maxChunk turns
  Console.println s!"{turns.length} turns in {chunks.length} chunks"
  let pcms ← Async.collectAll TtsError <| chunks.zipIdx.map fun (c, i) => do
    let pcm ← Speech.synth c
    Console.println s!"  chunk {i + 1}/{chunks.length}: {pcm.size} bytes"
    pure pcm
  let gap := opts.gapMs * Wav.sampleRate / 1000 * Wav.bytesPerFrame
  pure (Wav.wav (Wav.join gap pcms))

end EleTts
