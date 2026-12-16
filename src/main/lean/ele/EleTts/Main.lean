import EleTts.Gemini

/-!
# `ele-tts`: the command-line tool

    GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=Kore,Guest=Puck]

Runs `synthesize` with speech made by Gemini (`Speech.viaGemini`), on the real
runtime: requests go through Ele's native `Http` (libcurl), progress is printed, and the result slots
live in a shared `IO.Ref`. Typed errors come back as values and are reported.

Voices come from the argument, then from the script's `Speakers:` line, then
default to `Kore`, `Puck`, `Charon`, `Gacrux`, … in order of first
appearance. A script may have any number of speakers; each request carries at
most two. Styles come from the script's `Style instructions:` line.

**Quota.** Requests keep to `ELE_TTS_RPM` per minute (default 10, Gemini's
Tier 1 limit for `gemini-3.8-flash-tts`; `0` for no limit).

**Resuming.** Each finished chunk is saved at once in `out.wav.chunks/`, in a
subdirectory for the model, voices and styles. A run that stops part way can
be started again with the same command: chunks already saved are not
requested again. Delete the directory to start afresh.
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

/-- `Cache` as files: chunk `key` is `dir/key.pcm`. A chunk is written to a
temporary file and then renamed, so a run cut off mid-write leaves no
half-written chunk. -/
def cacheIO (dir : System.FilePath) : (o : Cache.Op) → IO (Cache.Ret o)
  | .get key => do
    let path := dir / s!"{key}.pcm"
    if ← path.pathExists then return some (← IO.FS.readBinFile path) else return none
  | .put key data => do
    let tmp := dir / s!"{key}.pcm.tmp"
    IO.FS.writeBinFile tmp data
    IO.FS.rename tmp (dir / s!"{key}.pcm")

def run (scriptPath outPath : String) (voiceArg : Option String) : IO UInt32 := do
  let some apiKey ← IO.getEnv "GEMINI_API_KEY"
    | IO.eprintln "GEMINI_API_KEY is not set"; return 2
  let script ← IO.FS.readFile scriptPath
  let chosen := (voiceArg.map parseVoices).getD [] ++ headerVoices script
  let voices := chooseVoices (speakers (parse script)) chosen
  let styles := headerStyles script
  let rpm := ((← IO.getEnv "ELE_TTS_RPM").bind String.toNat?).getD 10
  let cfg : GeminiConfig := { apiKey, voices, styles }
  -- One cache directory per configuration, so changing a voice or a style
  -- does not reuse audio made with the old one.
  let config := toString (hash s!"{cfg.model}|{voices}|{styles}")
  let cacheDir : System.FilePath := s!"{outPath}.chunks" / config
  IO.FS.createDirAll cacheDir
  IO.println s!"saving chunks in {cacheDir}; at most {rpm} requests a minute"
  let slots ← IO.mkRef ([] : List (Nat × Except TtsError LaneResult))
  let program := synthesize { requestsPerMinute := rpm } script
    |> Speech.viaGemini cfg
    |> Abort.run TtsError
  let streams ← Http.Streams.new
  match ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons (cacheIO cacheDir)
      (Exec.cons (Var.io slots) (Exec.cons Console.io Exec.nil)))) program with
  | some (.ok wav) =>
    IO.FS.writeBinFile outPath wav
    IO.println s!"wrote {outPath} ({wav.size} bytes)"
    return 0
  | some (.error e) =>
    IO.eprintln s!"failed: {repr e}"
    IO.eprintln "finished chunks are saved; run the same command again to resume"
    return 1
  | none            => IO.eprintln "failed: the program ended without a result"; return 1

end EleTts.Main

def main (args : List String) : IO UInt32 :=
  match args with
  | [script, out]         => EleTts.Main.run script out none
  | [script, out, voices] => EleTts.Main.run script out (some voices)
  | _ => do IO.eprintln EleTts.Main.usage; return 2
