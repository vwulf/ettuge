import EleAi.Choose
import EleAi.McpClient
import EleAi.SpeechProviders
import Ele.Sandbox

/-!
# `ele-ai`: the command-line tool

    lake exe ele-ai ask [--provider P] [--model M] [--stream] [--mcp NAME -- CMD ARGS… ;] PROMPT
    lake exe ele-ai mcp-serve
    lake exe ele-ai mcp-files ROOT
    lake exe ele-ai mcp-sandbox [--net] [--share DIR] [IMAGE]
    lake exe ele-ai mcp-tools [--call TOOL JSON] -- CMD ARGS…
    lake exe ele-ai mcp-tools [--call TOOL JSON] --url URL
    lake exe ele-ai say [--provider gemini|openai|elevenlabs] [--voice V] [--model M] OUT.wav TEXT

- **`ask`** puts a question to a model, with the tools of any MCP servers
  given with `--mcp` (each started as a subprocess; end its command with
  `;`). With `--stream`, the answer is printed as it arrives.
- **`mcp-serve`** serves a few example tools over stdio, for any MCP client
  (Claude Code: `claude mcp add ele -- lake exe ele-ai mcp-serve`, run from
  this directory).
- **`mcp-files ROOT`** serves files under `ROOT` (read, write, list, make a
  directory) over stdio, jailed: `..`, absolute paths and symbolic links
  cannot reach outside `ROOT` (`Ele.Files`).
- **`mcp-sandbox`** serves one tool, `run_code`, which runs a shell script in
  a container (`Ele.Sandbox`): without the network unless `--net` is given, and
  with no files unless `--share` names a folder, which it may read and not
  change. The model chooses the script and nothing else.
- **`mcp-tools`** starts an MCP server (or reaches one over Streamable HTTP
  with `--url`), says which era it speaks, and lists its tools; `--call` also
  calls one.
- **`say`** speaks a text through the `Speech` effect and writes a WAV
  file. The provider is `--provider`, else `ELE_SPEECH_PROVIDER`, else
  Gemini; its key is `GEMINI_API_KEY`, `OPENAI_API_KEY` or
  `ELEVENLABS_API_KEY` (or its key file), and `ELE_SPEECH_BASE_URL` points
  it at another server, such as a local OpenAI-compatible one. For whole
  podcast scripts, with quotas and resuming, use `ele-tts`.

The LLM provider is `--provider`, else `ELE_AI_PROVIDER`, else the first of
`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY` that is set, else a
local OpenAI-compatible server at `ELE_AI_BASE_URL` (default
`http://localhost:8080/v1`, llama-server's). The model is `--model`, else
`ELE_AI_MODEL`, else the provider's default below.
-/

namespace EleAi.Main

open Lean Ele EleAi

/-! ## Example tools, served by `mcp-serve` -/

abbrev ToolRow := [Abort AiError]

structure Matras where
  /-- The length of the line, in mātrās (a short syllable is 1, a long one 2). -/
  n : Nat
  deriving FromJson, JsonSchema

structure Text where
  text : String
  deriving FromJson, JsonSchema

structure AddArgs where
  a : Int
  b : Int
  deriving FromJson, JsonSchema

/-- Piṅgala's count: lines of `n` mātrās made of short (1) and long (2)
syllables. They number the Fibonacci number F(n+1). -/
def pingala (n : Nat) : Nat := Id.run do
  let mut (a, b) := (1, 1)
  for _ in [0:n] do (a, b) := (b, a + b)
  return a

def exampleTools : List (Tool ToolRow) := [
  Tool.make "pingala_count"
    "How many lines of n mātrās there are, made of short (1) and long (2) syllables (Piṅgala's count)."
    fun (m : Matras) => pure (pingala m.n),
  Tool.make "word_count" "Count the words in a text." fun (t : Text) =>
    pure ((t.text.splitToList Char.isWhitespace).filter (!·.isEmpty)).length,
  Tool.make "add" "Add two integers." fun (x : AddArgs) => pure (x.a + x.b)]

def serverInfo : Mcp.Info :=
  { name := "ele", version := "0.1.0",
    instructions := some "Example tools written in Lean with Ele." }

def serve : IO UInt32 := do
  Mcp.Server.serveStdio fun line =>
    pure <| match Mcp.Server.handleLine serverInfo exampleTools line |> Abort.run AiError |> Pending.run with
      | .ok r => r
      | .error e => some (Mcp.Rpc.error Json.null (-32603) s!"internal error: {repr e}")
  return 0

/-! ## `mcp-files`: a jailed filesystem server -/

abbrev FilesRow := [Async, Files, Abort AiError]

structure PathArg where
  /-- A path under the server's root; `..` may not climb out of it. -/
  path : String
  deriving FromJson, JsonSchema

structure WriteArgs where
  /-- A path under the server's root. -/
  path : String
  /-- The file's whole new text. -/
  text : String
  deriving FromJson, JsonSchema

/-- A file error as text for the model. -/
def filesMessage : FilesError → String
  | .notFound p => s!"no such file or directory: {p}"
  | .outside p => s!"refused: {p} is outside the root"
  | .io p m => s!"{p}: {m}"

def reported {α : Type} (x : Pending FilesRow (Except FilesError α)) : Pending FilesRow (Except String α) :=
  x.bind fun r => pure (r.mapError filesMessage)

def filesTools : List (Tool FilesRow) := [
  Tool.make? "read_file" "Read a text file." fun (a : PathArg) => reported (Files.tryRead a.path),
  Tool.make? "write_file" "Write a text file, replacing it whole (atomically)." fun (a : WriteArgs) =>
    reported ((Files.tryWrite a.path a.text).bind fun r => pure (r.map fun _ => "ok")),
  Tool.make? "list_dir" "List the names in a directory (\"\" is the root)." fun (a : PathArg) =>
    reported (Files.tryList a.path),
  Tool.make? "make_dir" "Create a directory and its parents." fun (a : PathArg) =>
    reported ((Files.tryMkdirs a.path).bind fun r => pure (r.map fun _ => "ok"))]

def filesInfo (root : String) : Mcp.Info :=
  { name := "ele-files", version := "0.1.0",
    instructions := some s!"Files under one directory ({root}). Paths are relative to it; nothing outside it can be reached." }

def serveFiles (root : String) : IO UInt32 := do
  Mcp.Server.serveStdio fun line => do
    let r ← Runtime.run (Exec.cons (Files.io root) Exec.nil)
      (Mcp.Server.handleLine (filesInfo root) filesTools line |> Abort.run AiError)
    pure <| match r with
      | some (.ok r) => r
      | some (.error e) => some (Mcp.Rpc.error Json.null (-32603) s!"internal error: {repr e}")
      | none => some (Mcp.Rpc.error Json.null (-32603) "internal error: no result")
  return 0

/-! ## `mcp-sandbox`: running a model's code -/

abbrev BoxRow (p : Perms) := [Async, Sandbox p, Abort AiError]

structure CodeArgs where
  /-- A shell script. It starts in an empty container each time: nothing is kept between calls, except in /tmp within one. -/
  script : String
  /-- What the script reads from standard input. -/
  stdin : Option String
  deriving FromJson, JsonSchema

/-- What a run looks like to the model. -/
def runMessage (o : Sandbox.Outcome) : String :=
  let ended := match o.ended with
    | .exited c => s!"exit code {c}"
    | .timedOut => "stopped: it took too long"
    | .outOfMemory => "stopped: it used too much memory"
    | .tooMuchOutput => "stopped: it printed too much"
  s!"{ended}\n--- stdout\n{o.stdout}\n--- stderr\n{o.stderr}"

/-- The tool. What the code may touch is `p`, in the type; `job` is the rest,
and a call only fills in the script and its input. -/
def boxTools (p : Perms) (job : Sandbox.Job) : List (Tool (BoxRow p)) := [
  Tool.make? "run_code" "Run a shell script in a sealed container and see what it prints." fun (a : CodeArgs) => do
    let r ← Sandbox.tryRun p { job with cmd := ["sh", "-c", a.script], stdin := a.stdin.getD "" }
    pure (match r with
      | .ok o => .ok (runMessage o)
      | .error e => .error (toString e))]

def serveBox (net : Bool) (share : Option String) (image : String) : IO UInt32 := do
  let p : Perms := { net, files := if share.isSome then .read else .none }
  let job : Sandbox.Job := { image, cmd := [], net, mounts := if share.isSome then [{ folder := "" }] else [],
                             limits := { wallMs := 30000, outputBytes := 50000 } }
  let host ← ({ images := [image], root := share.map (⟨·⟩) } : Sandbox.Host).fromEnv
  let about := s!"Runs shell scripts, each in a new {image} container. " ++
    (if net then "It has the network. " else "It has no network. ") ++
    (if share.isSome then "A folder to read is at /work." else "It sees no files.")
  let info : Mcp.Info := { name := "ele-sandbox", version := "0.1.0", instructions := some about }
  Mcp.Server.serveStdio fun line => do
    let r ← Runtime.run (Exec.cons (Sandbox.io host) Exec.nil)
      (Mcp.Server.handleLine info (boxTools p job) line |> Abort.run AiError)
    pure <| match r with
      | some (.ok r) => r
      | some (.error e) => some (Mcp.Rpc.error Json.null (-32603) s!"internal error: {repr e}")
      | none => some (Mcp.Rpc.error Json.null (-32603) "internal error: no result")
  return 0

/-- The arguments of `mcp-sandbox`. -/
def boxArgs (net : Bool) (share : Option String) : List String → IO UInt32
  | "--net" :: as => boxArgs true share as
  | "--share" :: d :: as => boxArgs net (some d) as
  | [] => serveBox net share "debian:stable-slim"
  | [image] => if image.startsWith "-" then throw (IO.userError s!"unknown option {image}") else serveBox net share image
  | _ => throw (IO.userError "mcp-sandbox [--net] [--share DIR] [IMAGE]")

/-! ## `ask` -/

/-- An MCP server to start: its name and command line. -/
abbrev ServerCmd := String × String × Array String

abbrev AskRow := [LLM, Async, McpRpc, Conversation, Abort AiError, Clock, Random, Log, Console]

/-- The program: gather the MCP servers' tools, then ask. -/
def askProgram (servers : List String) (prompt : String) : Pending AskRow String := do
  let mut tools : List (Tool AskRow) := []
  for name in servers do
    match ← Mcp.connect name { name := "ele-ai" } with
    | .error e => Abort.fail (AiError.tool name (toString e))
    | .ok s =>
      match ← Mcp.tools s (if servers.length > 1 then name ++ "__" else "") with
      | .error e => Abort.fail (AiError.tool name (toString e))
      | .ok ts =>
        Console.println s!"[{name}: {reprStr s.era}, {ts.length} tools]"
        tools := tools ++ ts
  AI.ask prompt tools

def ask (provider model : Option String) (stream : Bool) (servers : List ServerCmd) (prompt : String) :
    IO UInt32 := do
  match ← chooseProvider provider model with
  | .error e => IO.eprintln e; return 2
  | .ok (p, cfg) =>
    let cfg := { cfg with stream }
    let conns ← servers.mapM fun (name, cmd, args) => do pure (name, ← McpRpc.Conn.spawn cmd args)
    let logLvl ← logLevel
    let program := askProgram (servers.map (·.1)) prompt
      |> LLM.via p cfg (fun d => Console.print d)
      |> AI.run |> Abort.run AiError
    -- Streams left open and the MCP servers are stopped however the run ends.
    let r ← try
        Http.withStreams fun streams => do
          let http ← Http.ioWithFaults streams
          Runtime.run (Exec.cons http (Exec.cons (McpRpc.io conns)
            (Exec.cons Clock.io (Exec.cons Random.io (Exec.cons (Log.io logLvl) (Exec.cons Console.io Exec.nil))))))
            program
      finally
        for (_, c) in conns do try c.kill catch _ => pure ()
    match r with
    | some (.ok answer) =>
      if stream then IO.println "" else IO.println answer
      return 0
    | some (.error e) => IO.eprintln s!"failed: {e.explain ((← IO.getEnv "ELE_DEBUG").any (· != "0"))}"; return 1
    | none => IO.eprintln "failed: no result"; return 1

/-! ## `mcp-tools` -/

abbrev ToolsRow := [Async, McpRpc, Console]

def toolsProgram (call : Option (String × Json)) : Pending ToolsRow UInt32 := do
  match ← Mcp.connect "server" { name := "ele-ai" } with
  | .error e => Console.println s!"connect failed: {e}"; pure 1
  | .ok s =>
    Console.println s!"era: {reprStr s.era}; server: {s.serverInfo.compress}"
    match ← Mcp.listTools s with
    | .error e => Console.println s!"tools/list failed: {e}"; pure 1
    | .ok ts =>
      for t in ts do Console.println s!"- {t.name}: {t.description}"
      match call with
      | none => pure 0
      | some (name, args) =>
        match ← Mcp.callTool s name args with
        | .error e => Console.println s!"call failed: {e}"; pure 1
        | .ok (.ok r) => Console.println s!"{name} → {r.compress}"; pure 0
        | .ok (.error e) => Console.println s!"{name} reported an error: {e}"; pure 1

def tools (call : Option (String × Json)) (cmd : String) (args : Array String) : IO UInt32 := do
  let conn ← McpRpc.Conn.spawn cmd args
  try
    let r ← Runtime.run (Exec.cons (McpRpc.io [("server", conn)]) (Exec.cons Console.io Exec.nil))
      (toolsProgram call)
    return r.getD 1
  finally
    try conn.kill catch _ => pure ()

/-- The same over Streamable HTTP. -/
def toolsHttp (call : Option (String × Json)) (url : String) : IO UInt32 := do
  Http.withStreams fun streams => do
    let r ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons Console.io Exec.nil))
      (toolsProgram call |> McpRpc.viaHttp [("server", { url })])
    return r.getD 1

/-! ## `leak-check`

Phase 2's gate: a stream abandoned part way, here by a timeout, leaves no
transfer (or `curl` process, with `ELE_HTTP=cli`) and no open file descriptor. Reads an endless event stream at
`URL` for `ms` milliseconds under `Clock.timeout`, twice: with the stream's
close registered with a `Scope`, and without. The scoped run must leave no
stream open; the unscoped one shows the leak that `Scope` prevents (and that
`withStreams` then cleans up).

Then three times under `Async.timeout`, which interrupts the read: at `URL`,
at `URL`silent, where nothing comes after the headers, and at `URL`mute, where
not even those come. `Clock.timeout` would wait on the last two forever.
`--interrupt` runs only these three, for `ELE_HTTP=cli`: the `curl` command
hands its output over in blocks of 64 KB, so a slow stream blocks there. -/

abbrev Fins := [Clock, Http, Async]
abbrev LeakRow := [Clock, Scope Fins, Abort HttpError, Http, Async]

/-- Read lines until the timeout, counting them. -/
def readFor (useScope : Bool) (url : String) (ms : Nat) : Pending LeakRow (Option Nat) :=
  Clock.timeout ms do
    let step := fun (n : Nat) (_ : String) => pure (ForInStep.yield (n + 1))
    let r ← if useScope then Http.foldLinesScoped (fs := Fins) { url } 0 step else Http.foldLines { url } 0 step
    match r with
    | .ok n => pure n
    | .error e => Abort.fail e

/-- Open file descriptors of this process (Linux). -/
def fdCount : IO Nat := do
  try return (← System.FilePath.readDir "/proc/self/fd").size catch _ => return 0

/-- Read lines on a fiber of its own and interrupt it after `ms`
milliseconds, also when no line comes. -/
def readUntil (url : String) (ms : Nat) :
    Pending [Http, Async, Slots (Except HttpError Nat), Abort HttpError] (Option Nat) :=
  Async.timeout HttpError ms do
    match ← Http.foldLinesEnsured { url } 0 fun n _ => pure (.yield (n + 1)) with
    | .ok n => pure n
    | .error e => Abort.fail e

/-- `leakCheck` for `Async.timeout`: the run must end within a second of the
deadline, with no stream open, even if the server says nothing at all. -/
def interruptCheck (label url : String) (ms : Nat) : IO Bool := do
  let fds ← fdCount
  let streams ← Http.Streams.new
  let slots ← IO.mkRef ([] : List (Nat × Except HttpError Nat))
  let t0 ← IO.monoMsNow
  let r ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons (Var.io slots) Exec.nil))
    (readUntil url ms |> Abort.run HttpError)
  let took := (← IO.monoMsNow) - t0
  let left ← streams.openCount
  streams.closeAll
  IO.sleep 100
  let fdsAfter ← fdCount
  let outcome := match r with
    | some (.ok none) => "interrupted"
    | some (.ok (some n)) => s!"ended after {n} lines"
    | some (.error e) => s!"failed: {repr e}"
    | none => "no result"
  let ok := r matches some (.ok none) && ms ≤ took && took < ms + 1000 && left == 0 && fdsAfter ≤ fds
  IO.println s!"{label}: {outcome} {if took < ms + 1000 then "on time" else "late"} ({took} ms for a limit of {ms}); open streams after the run: {left}; fds before {fds}, after {fdsAfter}"
  return ok

def leakCheck (url : String) (ms : Nat) (onlyInterrupt : Bool := false) : IO UInt32 := do
  let mut ok := true
  for useScope in (if onlyInterrupt then [] else [true, false]) do
    let fds ← fdCount
    let streams ← Http.Streams.new
    let r ← Runtime.run (Exec.cons Clock.io (Exec.cons (Http.io streams) Exec.nil))
      (readFor useScope url ms |> Scope.run HttpError Fins)
    let left ← streams.openCount
    streams.closeAll
    IO.sleep 100
    let fdsAfter ← fdCount
    let label := if useScope then "scoped" else "unscoped"
    let outcome := match r with
      | some (.ok none) => "timed out"
      | some (.ok (some n)) => s!"ended after {n} lines"
      | some (.error e) => s!"failed: {repr e}"
      | none => "no result"
    IO.println s!"{label}: {outcome}; open streams after the run: {left}; fds before {fds}, after cleanup {fdsAfter}"
    if useScope && (left != 0 || fdsAfter > fds) then ok := false
  -- A stream that keeps talking, one that falls silent after its headers, and
  -- a server that accepts the request and never answers.
  for (label, path) in [("interrupted, busy", ""), ("interrupted, silent", "silent"), ("interrupted, no answer", "mute")] do
    unless ← interruptCheck label (url ++ path) ms do ok := false
  IO.println (if ok then "LEAK CHECK: ok" else "LEAK CHECK: leaked")
  return (if ok then 0 else 1)

/-! ## `say` -/

abbrev SayRow := [Speech, Abort SpeechError, Async, Clock, Random, Log]

def say (provider voice model : Option String) (out : String) (text : String) : IO UInt32 := do
  let name := provider.getD ((← env "ELE_SPEECH_PROVIDER").getD "gemini")
  let some p := SpeechProvider.byName? name
    | IO.eprintln s!"unknown speech provider {name}; one of {SpeechProvider.all.map (·.name)}"; return 2
  let baseUrl ← env "ELE_SPEECH_BASE_URL"
  let apiKey ← Config.getEnvOrKeyFile p.keyVar
  if apiKey.isNone && baseUrl.isNone then
    IO.eprintln s!"{p.keyVar} is not set (nor in its key file)"; return 2
  let cfg := p.config apiKey model baseUrl
  let req : Speech.Request :=
    { turns := [⟨"Speaker", text⟩], voices := (voice.map (("Speaker", ·))).toList }
  let program : Pending SayRow Speech.Audio := Speech.speak req
  let logLvl ← logLevel
  let r ← Http.withStreams fun streams => do
    let http ← Http.ioWithFaults streams
    Runtime.run (Exec.cons http (Exec.cons Clock.io (Exec.cons Random.io
      (Exec.cons (Log.io logLvl) Exec.nil))))
      (program |> Speech.via p cfg |> Abort.run SpeechError)
  match r with
  | some (.ok audio) =>
    IO.FS.writeBinFile out (Wav.wav audio.pcm)
    IO.println s!"wrote {out}: {p.name} {cfg.model}, {audio.pcm.size} bytes of audio"
    return 0
  | some (.error e) => IO.eprintln s!"failed: {e.explain ((← IO.getEnv "ELE_DEBUG").any (· != "0"))}"; return 1
  | none => IO.eprintln "failed: no result"; return 1

structure SayArgs where
  provider : Option String := none
  voice    : Option String := none
  model    : Option String := none
  words    : List String := []

def parseSay : Nat → List String → SayArgs → SayArgs
  | 0, _, a | _, [], a => a
  | n + 1, "--provider" :: p :: rest, a => parseSay n rest { a with provider := some p }
  | n + 1, "--voice" :: v :: rest, a => parseSay n rest { a with voice := some v }
  | n + 1, "--model" :: m :: rest, a => parseSay n rest { a with model := some m }
  | n + 1, w :: rest, a => parseSay n rest { a with words := a.words ++ [w] }

/-! ## Arguments -/

def usage : String := "usage:
  ele-ai ask [--provider anthropic|openai|gemini|local] [--model M] [--stream] [--mcp NAME -- CMD ARGS… ;]… PROMPT
  ele-ai mcp-serve
  ele-ai mcp-files ROOT
  ele-ai mcp-sandbox [--net] [--share DIR] [IMAGE]
  ele-ai mcp-tools [--call TOOL JSON] -- CMD ARGS…
  ele-ai mcp-tools [--call TOOL JSON] --url URL
  ele-ai say [--provider gemini|openai|elevenlabs] [--voice V] [--model M] OUT.wav TEXT
  ele-ai leak-check [--interrupt] URL MS"

structure AskArgs where
  provider : Option String := none
  model    : Option String := none
  stream   : Bool := false
  servers  : List ServerCmd := []
  prompt   : List String := []

/-- Read `ask`'s arguments; each step takes at least one, so `fuel` as
many steps as there are arguments is enough. -/
def parseAsk : Nat → List String → AskArgs → AskArgs
  | 0, _, a | _, [], a => a
  | n + 1, "--provider" :: p :: rest, a => parseAsk n rest { a with provider := some p }
  | n + 1, "--model" :: m :: rest, a => parseAsk n rest { a with model := some m }
  | n + 1, "--stream" :: rest, a => parseAsk n rest { a with stream := true }
  | n + 1, "--mcp" :: name :: "--" :: cmd :: rest, a =>
    let args := rest.takeWhile (· != ";")
    parseAsk n ((rest.dropWhile (· != ";")).drop 1) { a with servers := a.servers ++ [(name, cmd, args.toArray)] }
  | n + 1, w :: rest, a => parseAsk n rest { a with prompt := a.prompt ++ [w] }

end EleAi.Main

open EleAi.Main in
def main (args : List String) : IO UInt32 := do
  match args with
  | "ask" :: rest =>
    let a := parseAsk rest.length rest {}
    if a.prompt.isEmpty then IO.eprintln usage; return 2
    ask a.provider a.model a.stream a.servers (" ".intercalate a.prompt)
  | "say" :: rest =>
    match parseSay rest.length rest {} with
    | { provider, voice, model, words := out :: text@(_ :: _) } =>
      say provider voice model out (" ".intercalate text)
    | _ => IO.eprintln usage; return 2
  | ["mcp-serve"] => serve
  | ["mcp-files", root] => serveFiles root
  | "mcp-sandbox" :: as => boxArgs false none as
  | "mcp-tools" :: "--call" :: tool :: json :: "--" :: cmd :: rest =>
    match Lean.Json.parse json with
    | .ok j => tools (some (tool, j)) cmd rest.toArray
    | .error e => IO.eprintln s!"bad JSON: {e}"; return 2
  | "mcp-tools" :: "--" :: cmd :: rest => tools none cmd rest.toArray
  | ["mcp-tools", "--call", tool, json, "--url", url] =>
    match Lean.Json.parse json with
    | .ok j => toolsHttp (some (tool, j)) url
    | .error e => IO.eprintln s!"bad JSON: {e}"; return 2
  | ["mcp-tools", "--url", url] => toolsHttp none url
  | ["leak-check", url] => leakCheck url 1500
  | ["leak-check", url, ms] => leakCheck url (ms.toNat?.getD 1500)
  | ["leak-check", "--interrupt", url, ms] => leakCheck url (ms.toNat?.getD 1500) (onlyInterrupt := true)
  | _ => IO.eprintln usage; return 2
