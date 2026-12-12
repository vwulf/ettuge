import EleTts.Gemini

/-!
# `ele-tts`: the command-line tool

    GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=Kore,Guest=Puck]

Runs `synthesize` with speech made by Gemini (`Speech.viaGemini`), on the real
runtime: requests go through `curl`, progress is printed, and the result slots
live in a shared `IO.Ref`. Typed errors come back as values and are reported.

Voices come from the argument, then from the script's `Speakers:` line, then
default to `Kore`, `Puck`, `Charon`, `Gacrux`, … in order of first
appearance. A script may have any number of speakers; each request carries at
most two. Styles come
from the script's `Style instructions:` line.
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
  let chosen := (voiceArg.map parseVoices).getD [] ++ headerVoices script
  let voices := chooseVoices (speakers (parse script)) chosen
  let styles := headerStyles script
  let slots ← IO.mkRef ([] : List (Nat × Except TtsError ByteArray))
  let program := synthesize {} script
    |> Speech.viaGemini { apiKey, voices, styles }
    |> Abort.run TtsError
  match ← Runtime.run (Exec.cons Http.io (Exec.cons (Var.io slots) (Exec.cons Console.io Exec.nil))) program with
  | some (.ok wav) =>
    IO.FS.writeBinFile outPath wav
    IO.println s!"wrote {outPath} ({wav.size} bytes)"
    return 0
  | some (.error e) => IO.eprintln s!"failed: {repr e}"; return 1
  | none            => IO.eprintln "failed: the program ended without a result"; return 1

end EleTts.Main

def main (args : List String) : IO UInt32 :=
  match args with
  | [script, out]         => EleTts.Main.run script out none
  | [script, out, voices] => EleTts.Main.run script out (some voices)
  | _ => do IO.eprintln EleTts.Main.usage; return 2
