import EleAi.Providers
import EleAi.McpClient

/-!
# `ele-ai`: the command-line tool

    lake exe ele-ai ask [--provider P] [--model M] [--stream] [--mcp NAME -- CMD ARGS… ;] PROMPT
    lake exe ele-ai mcp-serve
    lake exe ele-ai mcp-tools [--call TOOL JSON] -- CMD ARGS…
    lake exe ele-ai mcp-tools [--call TOOL JSON] --url URL

- **`ask`** puts a question to a model, with the tools of any MCP servers
  given with `--mcp` (each started as a subprocess; end its command with
  `;`). With `--stream`, the answer is printed as it arrives.
- **`mcp-serve`** serves a few example tools over stdio, for any MCP client
  (Claude Code: `claude mcp add ele -- lake exe ele-ai mcp-serve`, run from
  this directory).
- **`mcp-tools`** starts an MCP server (or reaches one over Streamable HTTP
  with `--url`), says which era it speaks, and lists its tools; `--call` also
  calls one.

The provider is `--provider`, else `ELE_AI_PROVIDER`, else the first of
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

/-! ## Providers -/

def env (k : String) : IO (Option String) := do
  match ← IO.getEnv k with
  | some v => pure (if v.isEmpty then none else some v)
  | none => pure none

/-- The provider and its configuration, from the flags and the environment. -/
def chooseProvider (provider model : Option String) : IO (Except String (Provider × ProviderConfig)) := do
  let provider ← match provider with
    | some p => pure p
    | none => do
      if let some p ← env "ELE_AI_PROVIDER" then pure p
      else if (← env "ANTHROPIC_API_KEY").isSome then pure "anthropic"
      else if (← env "OPENAI_API_KEY").isSome then pure "openai"
      else if (← env "GEMINI_API_KEY").isSome then pure "gemini"
      else pure "local"
  let model := model.orElse fun _ => none
  let model ← match model with
    | some m => pure (some m)
    | none => env "ELE_AI_MODEL"
  let anthropicKey ← env "ANTHROPIC_API_KEY"
  let openaiKey ← env "OPENAI_API_KEY"
  let geminiKey ← env "GEMINI_API_KEY"
  let key (k : String) (v : Option String) : Except String String :=
    match v with
    | some v => .ok v
    | none => .error s!"{k} is not set"
  let needModel : Except String String := match model with
    | some m => .ok m
    | none => .error s!"give a model with --model or ELE_AI_MODEL for {provider}"
  match provider with
  | "anthropic" => pure do
      let k ← key "ANTHROPIC_API_KEY" anthropicKey
      pure (Anthropic.provider, Anthropic.config k (model.getD "claude-sonnet-5-5"))
  | "openai" => pure do
      let k ← key "OPENAI_API_KEY" openaiKey
      pure (OpenAI.provider, OpenAI.config k (← needModel))
  | "gemini" => pure do
      let k ← key "GEMINI_API_KEY" geminiKey
      pure (Gemini.provider, Gemini.config k (← needModel))
  | "local" =>
    let base := (← env "ELE_AI_BASE_URL").getD "http://localhost:8080/v1"
    pure (.ok (OpenAI.provider, OpenAI.localServer (model.getD "local") base))
  | p => pure (.error s!"unknown provider {p} (anthropic, openai, gemini, local)")

/-! ## `ask` -/

/-- An MCP server to start: its name and command line. -/
abbrev ServerCmd := String × String × Array String

abbrev AskRow := [LLM, Async, McpRpc, Conversation, Abort AiError, Console]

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
    let streams ← Http.Streams.new
    let program := askProgram (servers.map (·.1)) prompt
      |> LLM.via p cfg (fun d => Console.print d)
      |> AI.run |> Abort.run AiError
    let r ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons (McpRpc.io conns) (Exec.cons Console.io Exec.nil))) program
    for (_, c) in conns do try c.kill catch _ => pure ()
    match r with
    | some (.ok answer) =>
      if stream then IO.println "" else IO.println answer
      return 0
    | some (.error e) => IO.eprintln s!"failed: {repr e}"; return 1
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
  let r ← Runtime.run (Exec.cons (McpRpc.io [("server", conn)]) (Exec.cons Console.io Exec.nil))
    (toolsProgram call)
  try conn.kill catch _ => pure ()
  return r.getD 1

/-- The same over Streamable HTTP. -/
def toolsHttp (call : Option (String × Json)) (url : String) : IO UInt32 := do
  let streams ← Http.Streams.new
  let r ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons Console.io Exec.nil))
    (toolsProgram call |> McpRpc.viaHttp [("server", { url })])
  return r.getD 1

/-! ## Arguments -/

def usage : String := "usage:
  ele-ai ask [--provider anthropic|openai|gemini|local] [--model M] [--stream] [--mcp NAME -- CMD ARGS… ;]… PROMPT
  ele-ai mcp-serve
  ele-ai mcp-tools [--call TOOL JSON] -- CMD ARGS…
  ele-ai mcp-tools [--call TOOL JSON] --url URL"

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
  | ["mcp-serve"] => serve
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
  | _ => IO.eprintln usage; return 2
