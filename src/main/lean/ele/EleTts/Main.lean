import EleTts.Gemini

/-!
# `ele-tts`: the command-line tool

    GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=Kore,Guest=Puck]

Runs `synthesize` on the real runtime: requests go to Gemini through `curl`,
progress is printed, and the result slots live in a shared `IO.Ref`. Typed
errors are handled first, so they come back as values and are reported;
anything else is an `IO` error.

Voices default to `Kore` for the first speaker and `Puck` for the second.
-/

namespace EleTts.Main
open Ele EleTts

def usage : String :=
  "usage: GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Speaker=Voice,Speaker=Voice]"

/-- `Host=Kore,Guest=Puck` → `[("Host", "Kore"), ("Guest", "Puck")]`. -/
def parseVoices (s : String) : List (String × String) :=
  (s.splitOn ",").filterMap fun kv =>
    match kv.splitOn "=" with
    | [k, v] => some (k.trimAscii.toString, v.trimAscii.toString)
    | _ => none

def run (scriptPath outPath : String) (voiceArg : Option String) : IO UInt32 := do
  let some apiKey ← IO.getEnv "GEMINI_API_KEY"
    | IO.eprintln "GEMINI_API_KEY is not set"; return 2
  let script ← IO.FS.readFile scriptPath
  let names := speakers (parse script)
  let voices := match voiceArg with
    | some v => parseVoices v
    | none   => names.zip ["Kore", "Puck"]
  let cfg : Config := { apiKey, voices }
  let slots ← IO.mkRef ([] : List (Nat × Except TtsError ByteArray))
  let exec := Exec.cons (Var.io slots) (Exec.cons Http.io (Exec.cons Console.io Exec.nil))
  let result ← Runtime.run exec (synthesize cfg script |> Abort.run TtsError |> Abort.run HttpError)
  match result with
  | some (.ok (.ok wav)) =>
    IO.FS.writeBinFile outPath wav
    IO.println s!"wrote {outPath} ({wav.size} bytes)"
    return 0
  | some (.ok (.error e)) => IO.eprintln s!"failed: {repr e}"; return 1
  | some (.error e)       => IO.eprintln s!"failed: {repr e}"; return 1
  | none                  => IO.eprintln "failed: the program ended without a result"; return 1

end EleTts.Main

def main (args : List String) : IO UInt32 :=
  match args with
  | [script, out]        => EleTts.Main.run script out none
  | [script, out, voices] => EleTts.Main.run script out (some voices)
  | _ => do IO.eprintln EleTts.Main.usage; return 2
