import EleTts.Gemini
import EleTts.Check
import EleTts.UsageIO
import Std.Time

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

**Quota.** `ELE_TTS_RPM` requests may be in flight, and at most that many
start in any minute (default 10, Gemini's Tier 1 limit for
`gemini-3.8-flash-tts`; `0` for no limit).

**Checking the real quota.** `lake exe ele-tts --check` asks Google Cloud,
through your `gcloud` login, for the model's quotas (Cloud Quotas API) and
today's usage since midnight Pacific (Cloud Monitoring). It needs the API
key's Cloud project in `ELE_GCP_PROJECT` (or `gcloud config set project`).

**Model.** `ELE_TTS_MODEL` picks the Gemini TTS model (default
`gemini-3.8-flash-tts`; `gemini-3.8-flash-lite-tts` is the faster, cheaper
one). Gemini's quotas are per model, so another model has its own. Chunks are
saved per model, so switching models part way remakes the whole script in
one voice quality rather than mixing two.

**Counting requests.** Every request, retries included, is first counted
against the model's limits: per minute (`ELE_TTS_RPM`, default 10), per hour
(`ELE_TTS_RPH`, none by default) and per Pacific day (`ELE_TTS_RPD`, or the
size Google states in its first daily 429, remembered). The minute and hour
are sliding windows, so no window ever holds more than the limit. Counts are
kept per model in `~/.cache/ele-tts/` (`ELE_TTS_STATE`), so they carry over
between runs and scripts; they count only this machine's requests. A run
waits for a slot of up to `ELE_TTS_MAX_WAIT`; a longer wait (the daily
count is used up) stops it before sending, as below.

**Quotas that run out.** When Gemini asks to wait longer than
`ELE_TTS_MAX_WAIT` seconds (default 300) before the next request, as it does
once an hourly or daily quota is used up, the run stops instead of waiting,
says which quota ran out and the clock time to try again, and keeps every
finished chunk.

**Errors** are explained in plain words with a hint; `ELE_DEBUG=1` adds the
raw HTTP response.

**Resuming.** Each finished chunk is saved at once in `out.wav.chunks/`, in a
subdirectory for the model, voices and styles. A run that stops part way can
be started again with the same command: chunks already saved are not
requested again. Delete the directory to start afresh.
-/

namespace EleTts.Main
open Ele EleTts

def usage : String :=
  "usage: GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Speaker=Voice,Speaker=Voice]\n       lake exe ele-tts --check   (quotas and usage, through gcloud)"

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

/-- The local clock time `ms` from now, as `HH:mm`, or `none` if the time
zone cannot be read. -/
def clockIn (ms : Nat) : IO (Option String) := do
  try
    let now ← Std.Time.PlainDateTime.now
    let later := now.addSeconds (Std.Time.Second.Offset.ofNat ((ms + 999) / 1000))
    let day := if later.date == now.date then "" else " tomorrow"
    return some (later.format "HH:mm" ++ day)
  catch _ => return none

/-- Tell the person what went wrong, how much is saved, and when to run
again. -/
def report (e : TtsError) (debug : Bool) (maxWaitMs saved total : Nat)
    (cacheDir : System.FilePath) : IO Unit := do
  IO.eprintln (e.explain debug)
  IO.eprintln s!"{saved} of {total} chunks are saved in {cacheDir}"
  match e with
  | .quota ms _ | .limit ms _ _ =>
    let at_ := match ← clockIn ms with
      | some t => s!"after {t} (in {Http.Explain.waitText ms})"
      | none => s!"in {Http.Explain.waitText ms}"
    IO.eprintln s!"run the same command again {at_}; it will make only the missing chunks"
    IO.eprintln s!"(rate limits asking for up to {Http.Explain.waitText maxWaitMs} are waited out; ELE_TTS_MAX_WAIT, in seconds, changes that)"
  | .script _ => pure ()
  | _ => IO.eprintln "once that is fixed, run the same command again; saved chunks are not made again"

def run (scriptPath outPath : String) (voiceArg : Option String) : IO UInt32 := do
  let some apiKey ← IO.getEnv "GEMINI_API_KEY"
    | IO.eprintln "GEMINI_API_KEY is not set"; return 2
  let script ← IO.FS.readFile scriptPath
  let chosen := (voiceArg.map parseVoices).getD [] ++ headerVoices script
  let voices := chooseVoices (speakers (parse script)) chosen
  let styles := headerStyles script
  let rpm := ((← IO.getEnv "ELE_TTS_RPM").bind String.toNat?).getD 10
  let maxWaitMs := ((← IO.getEnv "ELE_TTS_MAX_WAIT").bind String.toNat?).map (· * 1000)
    |>.getD 300000
  let debug := (← IO.getEnv "ELE_DEBUG").any (· != "0")
  let model := ((← IO.getEnv "ELE_TTS_MODEL").filter (!·.isEmpty)).getD ({ apiKey, voices } : GeminiConfig).model
  let cfg : GeminiConfig := { apiKey, voices, styles, maxWaitMs, model }
  -- One cache directory per configuration, so changing a voice or a style
  -- does not reuse audio made with the old one.
  let config := toString (hash s!"{cfg.model}|{voices}|{styles}")
  let cacheDir : System.FilePath := s!"{outPath}.chunks" / config
  IO.FS.createDirAll cacheDir
  IO.println s!"model {cfg.model}; saving chunks in {cacheDir}"
  -- Request counts per model, shared by every run on this machine.
  let rph := (← IO.getEnv "ELE_TTS_RPH").bind String.toNat?
  let rpd := (← IO.getEnv "ELE_TTS_RPD").bind String.toNat?
  let env := (if rpm == 0 then [] else [("per-minute", rpm)]) ++
    (rph.map (("hourly", ·))).toList ++ (rpd.map (("daily", ·))).toList
  let home := (← IO.getEnv "HOME").getD "."
  let stateDir : System.FilePath := (← IO.getEnv "ELE_TTS_STATE").getD (home ++ "/.cache/ele-tts")
  let usage ← UsageIO.load stateDir cfg.model env
  IO.println (← UsageIO.status usage)
  let slots ← IO.mkRef ([] : List (Nat × Except TtsError LaneResult))
  let program := synthesize { requestsPerMinute := rpm } script
    |> Speech.viaGemini cfg
    |> Abort.run TtsError
  let streams ← Http.Streams.new
  match ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons (UsageIO.handler usage) (Exec.cons (cacheIO cacheDir)
      (Exec.cons (Var.io slots) (Exec.cons Console.io Exec.nil))))) program with
  | some (.ok wav) =>
    IO.FS.writeBinFile outPath wav
    IO.println s!"wrote {outPath} ({wav.size} bytes)"
    return 0
  | some (.error e) =>
    let chunks := chunk ({} : Options).maxChunk (parse script)
    let saved ← chunks.filterM fun c => (cacheDir / s!"{chunkKey c}.pcm").pathExists
    report e debug maxWaitMs saved.length chunks.length cacheDir
    IO.eprintln (← UsageIO.status usage)
    return 1
  | none            => IO.eprintln "failed: the program ended without a result"; return 1

end EleTts.Main

def main (args : List String) : IO UInt32 :=
  match args with
  | ["--check"] => do
    let model := ((← IO.getEnv "ELE_TTS_MODEL").filter (!·.isEmpty)).getD
      ({ apiKey := "", voices := [] } : EleTts.GeminiConfig).model
    EleTts.Check.run model ((← IO.getEnv "ELE_DEBUG").any (· != "0"))
  | [script, out]         => EleTts.Main.run script out none
  | [script, out, voices] => EleTts.Main.run script out (some voices)
  | _ => do IO.eprintln EleTts.Main.usage; return 2
