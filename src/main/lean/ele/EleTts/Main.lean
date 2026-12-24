import EleTts.Metered
import EleTts.Check
import EleTts.UsageIO
import EleTts.Vtt
import Std.Time

/-!
# `ele-tts`: the command-line tool

    GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=Kore,Guest=Puck]
    ELE_TTS_PROVIDER=openai OPENAI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=coral,Guest=ash]

Runs `synthesize` with speech made by a provider through EleAi's `Speech`
effect (`Speech.viaMetered`), on the real runtime: requests go through Ele's
native `Http` (libcurl), progress is printed, and the result slots live in a
shared `IO.Ref`. Typed errors come back as values and are reported.

**Provider.** `ELE_TTS_PROVIDER` is `gemini` (the default), `openai` or
`elevenlabs`; the key is `GEMINI_API_KEY`, `OPENAI_API_KEY` or
`ELEVENLABS_API_KEY`, from the environment or its key file
(`~/.config/<provider>/key`). `ELE_TTS_BASE_URL` points the provider at
another server: a local OpenAI-compatible one such as Kokoro-FastAPI
(`http://localhost:8880/v1`) needs no key.

Voices come from the argument, then from the script's `Speakers:` line, then
default to the provider's voices in order of first appearance (Gemini:
`Kore`, `Puck`, `Charon`, `Gacrux`, …). A script may have any number of
speakers; each Gemini request carries at most two, and each request to the
others one. Styles come from the script's `Style instructions:` line (Gemini
sends them as speech metadata, OpenAI as `instructions`; ElevenLabs has no
such field and ignores them).

**Quota.** `ELE_TTS_RPM` requests may be in flight, and at most that many
start in any minute (default 10, Gemini's Tier 1 limit for
`gemini-3.8-flash-tts`; `0` for no limit).

**Checking the real quota.** `lake exe ele-tts --check` asks Google Cloud,
through your `gcloud` login, for the model's quotas (Cloud Quotas API) and
today's usage since midnight Pacific (Cloud Monitoring). It needs the API
key's Cloud project in `ELE_GCP_PROJECT` (or `gcloud config set project`).

**Model.** `ELE_TTS_MODEL` picks the model (Gemini's default
`gemini-3.8-flash-tts`, and `gemini-3.8-flash-lite-tts` is the faster,
cheaper one; OpenAI `gpt-4o-mini-tts`; ElevenLabs `eleven_multilingual_v2`). Gemini's quotas are per model, so another model has its own. Chunks are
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
open Ele EleAi EleTts

def usage : String :=
  "usage: GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Speaker=Voice,Speaker=Voice]\n" ++
  "       ELE_TTS_PROVIDER=gemini|openai|elevenlabs   (ELE_TTS_BASE_URL for a local server)\n" ++
  "       lake exe ele-tts --check   (Gemini quotas and usage, through gcloud)\n" ++
  "       lake exe ele-tts --vtt script.txt out.wav [voices]   (out.vtt + out.chapters.txt from saved chunks; no requests)"

/-- The provider `ELE_TTS_PROVIDER` names, Gemini by default. -/
def provider : IO (Except String SpeechProvider) := do
  match (← IO.getEnv "ELE_TTS_PROVIDER").filter (!·.isEmpty) with
  | none => return .ok .gemini
  | some name => match SpeechProvider.byName? name with
    | some p => return .ok p
    | none => return .error s!"ELE_TTS_PROVIDER={name}: not one of {(SpeechProvider.all.map (·.name))}"

/-- The model `ELE_TTS_MODEL` names, else the provider's default. -/
def modelFor (p : SpeechProvider) : IO String := do
  return ((← IO.getEnv "ELE_TTS_MODEL").filter (!·.isEmpty)).getD p.model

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
  | .input _ | .unsupported _ => pure ()
  | _ => IO.eprintln "once that is fixed, run the same command again; saved chunks are not made again"

/-- One cache directory per configuration, so changing a voice or a style
does not reuse audio made with the old one. (Gemini's key is as it always
was, so chunks saved before other providers came are reused.) -/
def cacheDirFor (p : SpeechProvider) (baseUrl model : String) (voices styles : List (String × String))
    (outPath : String) : System.FilePath :=
  let config := toString (hash (if p.name == "gemini" then s!"{model}|{voices}|{styles}"
    else s!"{p.name}|{baseUrl}|{model}|{voices}|{styles}"))
  s!"{outPath}.chunks" / config

/-- `out.wav` → `out.vtt`. -/
def vttPath (outPath : String) : String :=
  ((outPath : System.FilePath).withExtension "vtt").toString

/-- `out.wav` → `out.chapters.txt`. -/
def chaptersPath (outPath : String) : String :=
  ((outPath : System.FilePath).withExtension "chapters.txt").toString

/-- Write the timed transcript of a script whose chunks are all saved, from
their audio lengths alone. Returns the chunks that are missing, if any. -/
def writeVtt (scriptPath outPath : String) (cacheDir : System.FilePath) (opts : Options) :
    IO (List Nat) := do
  let script ← IO.FS.readFile scriptPath
  let chunks := plan opts.maxSpeakers opts.maxChunk (parse script)
  let mut sized : List (List Turn × Nat) := []
  let mut missing : List Nat := []
  for (c, i) in chunks.zipIdx do
    let path := cacheDir / s!"{chunkKey c}.pcm"
    if ← path.pathExists then
      sized := sized ++ [(c, (← IO.FS.readBinFile path).size)]
    else missing := missing ++ [i + 1]
  if missing.isEmpty then
    IO.FS.writeFile (vttPath outPath) (Vtt.render (Vtt.cues opts.gapMs sized))
    IO.FS.writeFile (chaptersPath outPath) (Vtt.chapters opts.gapMs script sized)
  return missing

/-- `--vtt`: the transcript alone. Reads the saved chunks the voicing run
left in `out.wav.chunks/` and never calls the provider, so it needs no key
and spends no quota. -/
def runVtt (scriptPath outPath : String) (voiceArg : Option String) : IO UInt32 := do
  let p ← match ← provider with
    | .ok p => pure p
    | .error m => IO.eprintln m; return 2
  let baseUrl := (← IO.getEnv "ELE_TTS_BASE_URL").filter (!·.isEmpty)
  let script ← IO.FS.readFile scriptPath
  let chosen := (voiceArg.map parseVoices).getD [] ++ headerVoices script
  let voices := p.chooseVoices (speakers (parse script)) chosen
  let styles := headerStyles script
  let model ← modelFor p
  let cacheDir := cacheDirFor p (p.config none (some model) baseUrl).baseUrl model voices styles outPath
  let missing ← writeVtt scriptPath outPath cacheDir
    { maxSpeakers := p.maxSpeakers, voices, styles }
  if missing.isEmpty then
    IO.println s!"wrote {vttPath outPath} and {chaptersPath outPath}"; return 0
  IO.eprintln s!"{missing.length} chunk(s) are not saved in {cacheDir} (chunks {missing}); voice the script first, with the same script, voices and model"
  return 1

def run (scriptPath outPath : String) (voiceArg : Option String) : IO UInt32 := do
  let p ← match ← provider with
    | .ok p => pure p
    | .error m => IO.eprintln m; return 2
  let baseUrl := (← IO.getEnv "ELE_TTS_BASE_URL").filter (!·.isEmpty)
  let apiKey ← Config.getEnvOrKeyFile p.keyVar
  -- A local server (another base URL) may need no key.
  if apiKey.isNone && baseUrl.isNone then
    IO.eprintln s!"{p.keyVar} is not set (nor in its key file)"; return 2
  let script ← IO.FS.readFile scriptPath
  let chosen := (voiceArg.map parseVoices).getD [] ++ headerVoices script
  let voices := p.chooseVoices (speakers (parse script)) chosen
  let styles := headerStyles script
  let rpm := ((← IO.getEnv "ELE_TTS_RPM").bind String.toNat?).getD 10
  let maxWaitMs := ((← IO.getEnv "ELE_TTS_MAX_WAIT").bind String.toNat?).map (· * 1000)
    |>.getD 300000
  let debug := (← IO.getEnv "ELE_DEBUG").any (· != "0")
  let model ← modelFor p
  let cfg : TtsConfig := { provider := p, speech := p.config apiKey (some model) baseUrl, maxWaitMs }
  let cacheDir := cacheDirFor p cfg.speech.baseUrl model voices styles outPath
  IO.FS.createDirAll cacheDir
  IO.println s!"{p.name} model {model}; saving chunks in {cacheDir}"
  -- Request counts per model, shared by every run on this machine.
  let rph := (← IO.getEnv "ELE_TTS_RPH").bind String.toNat?
  let rpd := (← IO.getEnv "ELE_TTS_RPD").bind String.toNat?
  let env := (if rpm == 0 then [] else [("per-minute", rpm)]) ++
    (rph.map (("hourly", ·))).toList ++ (rpd.map (("daily", ·))).toList
  let home := (← IO.getEnv "HOME").getD "."
  let stateDir : System.FilePath := (← IO.getEnv "ELE_TTS_STATE").getD (home ++ "/.cache/ele-tts")
  let usage ← UsageIO.load stateDir model env
  IO.println (← UsageIO.status usage)
  let slots ← IO.mkRef ([] : List (Nat × Except TtsError LaneResult))
  let opts : Options := { requestsPerMinute := rpm, maxSpeakers := p.maxSpeakers, voices, styles }
  let program := synthesize opts script
    |> Speech.viaMetered cfg
    |> Abort.run TtsError
  let streams ← Http.Streams.new
  match ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons (UsageIO.handler usage) (Exec.cons (cacheIO cacheDir)
      (Exec.cons (Var.io slots) (Exec.cons Clock.io (Exec.cons Random.io (Exec.cons Console.io Exec.nil))))))) program with
  | some (.ok wav) =>
    IO.FS.writeBinFile outPath wav
    IO.println s!"wrote {outPath} ({wav.size} bytes)"
    if (← writeVtt scriptPath outPath cacheDir opts).isEmpty then
      IO.println s!"wrote {vttPath outPath} (timed transcript) and {chaptersPath outPath}"
    return 0
  | some (.error e) =>
    let chunks := plan opts.maxSpeakers opts.maxChunk (parse script)
    let saved ← chunks.filterM fun c => (cacheDir / s!"{chunkKey c}.pcm").pathExists
    report e debug maxWaitMs saved.length chunks.length cacheDir
    IO.eprintln (← UsageIO.status usage)
    return 1
  | none            => IO.eprintln "failed: the program ended without a result"; return 1

end EleTts.Main

def main (args : List String) : IO UInt32 :=
  match args with
  | ["--check"] => do
    let model ← EleTts.Main.modelFor .gemini
    EleTts.Check.run model ((← IO.getEnv "ELE_DEBUG").any (· != "0"))
  | ["--vtt", script, out]         => EleTts.Main.runVtt script out none
  | ["--vtt", script, out, voices] => EleTts.Main.runVtt script out (some voices)
  | [script, out]         => EleTts.Main.run script out none
  | [script, out, voices] => EleTts.Main.run script out (some voices)
  | _ => do IO.eprintln EleTts.Main.usage; return 2
