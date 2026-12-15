import EleAi.Provider

/-!
# MCP: serving Ele tools

The Model Context Protocol is JSON-RPC 2.0 between a client (an agent, an
IDE, Claude) and a server that offers tools. An Ele `Tool` is already
everything MCP needs (a name, a description, an argument schema, and a
function), so serving a list of tools is one pure function from a message to
its answer: `Mcp.Server.handle`. `Mcp.Server.serveStdio` runs it on
standard input and output, one message per line.

## Two eras

MCP changed shape in revision 2026-07-28:

- **Legacy** (2024-11-05 to 2025-11-25): a client opens with `initialize`,
  which agrees on a version for the rest of the connection, then sends
  `notifications/initialized`.
- **Modern** (2026-07-28): no handshake. Every request carries its version,
  and the client's identity and capabilities, in `params._meta`; results
  carry `resultType`. `server/discover` tells a client what the server
  supports.

`handle` serves both: a request with a modern `_meta` version is answered
statelessly, and `initialize` gets a legacy answer. A tools-only server keeps
no state in either era, so both are the same function.

The client side, which turns any MCP server's tools into Ele tools, is in
`EleAi.McpClient`.
-/

namespace EleAi

open Lean Ele

namespace Mcp

/-- Versions spoken statelessly, with per-request `_meta`. -/
def modernVersions : List String := ["2026-07-28"]

/-- Versions with an `initialize` handshake, newest first. -/
def legacyVersions : List String := ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

/-- The prefix of MCP's own `_meta` keys. -/
def metaKey (k : String) : String := "io.modelcontextprotocol/" ++ k

/-- Who a server or client is. -/
structure Info where
  name    : String := "ele"
  version : String := "0.1.0"
  /-- Guidance for the model on how to use the server's tools. -/
  instructions : Option String := none

def Info.toJson (i : Info) : Json := Json.mkObj [("name", .str i.name), ("version", .str i.version)]

/-! ## JSON-RPC -/

namespace Rpc

def parseError : Int := -32700
def invalidRequest : Int := -32600
def methodNotFound : Int := -32601
def invalidParams : Int := -32602
def unsupportedVersion : Int := -32022

def request (id : Json) (method : String) (params : Json) : Json :=
  Json.mkObj [("jsonrpc", "2.0"), ("id", id), ("method", .str method), ("params", params)]

def notification (method : String) (params : Json) : Json :=
  Json.mkObj [("jsonrpc", "2.0"), ("method", .str method), ("params", params)]

def result (id : Json) (r : Json) : Json :=
  Json.mkObj [("jsonrpc", "2.0"), ("id", id), ("result", r)]

def error (id : Json) (code : Int) (message : String) (data : Json := Json.null) : Json :=
  Json.mkObj [("jsonrpc", "2.0"), ("id", id), ("error", J.obj [("code", toJson code),
    ("message", .str message), ("data", data)])]

end Rpc

/-- Merge fields into a JSON object. -/
def merge (j : Json) (kvs : List (String × Json)) : Json :=
  match j with
  | .obj o => .obj (kvs.foldl (fun o (k, v) => o.insert k v) o)
  | _ => Json.mkObj kvs

/-! ## Tools as MCP sees them -/

/-- A tool's entry in `tools/list`. -/
def toolJson (t : ToolSpec) : Json :=
  Json.mkObj [("name", .str t.name), ("description", .str t.description), ("inputSchema", t.inputSchema)]

/-- A tool's result: text content, with an object result also given as
`structuredContent`. -/
def callResult : Except String Json → Json
  | .ok j =>
    let structured := match j with | .obj _ => j | _ => Json.null
    J.obj [("content", Json.arr #[Json.mkObj [("type", "text"), ("text", .str (Tool.render j))]]),
           ("structuredContent", structured), ("isError", false)]
  | .error e =>
    Json.mkObj [("content", Json.arr #[Json.mkObj [("type", "text"), ("text", .str e)]]), ("isError", true)]

/-! ## The server -/

namespace Server

variable {es : List Sig}

/-- Answer one message. Notifications and responses get no answer (`none`). -/
def handle (info : Info) (tools : List (Tool es)) (msg : Json) : Pending es (Option Json) := do
  let method := J.str msg "method"
  let id := J.get msg "id"
  -- A response from the client, or a notification: nothing to answer.
  if method.isEmpty || id == Json.null then return none
  let params := J.get msg "params"
  let reqMeta := J.get params "_meta"
  let version := J.str reqMeta (metaKey "protocolVersion")
  let modern := !version.isEmpty
  if modern && !modernVersions.contains version then
    return some (Rpc.error id Rpc.unsupportedVersion "Unsupported protocol version"
      (Json.mkObj [("supported", toJson (modernVersions ++ legacyVersions)), ("requested", .str version)]))
  -- Modern results say they are complete and who answered.
  let done (r : Json) : Json :=
    if modern then merge r [("resultType", "complete"),
      ("_meta", Json.mkObj [(metaKey "serverInfo", info.toJson)])] else r
  let cacheable (r : Json) : Json :=
    if modern then merge r [("ttlMs", toJson (60000 : Nat)), ("cacheScope", "public")] else r
  match method with
  | "initialize" =>
    let requested := J.str params "protocolVersion"
    let v := if legacyVersions.contains requested then requested else legacyVersions.head!
    return some (Rpc.result id (J.obj [("protocolVersion", .str v),
      ("capabilities", Json.mkObj [("tools", Json.mkObj [("listChanged", false)])]),
      ("serverInfo", info.toJson), ("instructions", J.opt info.instructions)]))
  | "server/discover" =>
    return some (Rpc.result id (done (cacheable (J.obj [
      ("supportedVersions", toJson (modernVersions ++ legacyVersions)),
      ("capabilities", Json.mkObj [("tools", Json.mkObj [])]),
      ("instructions", J.opt info.instructions)]))))
  | "ping" => return some (Rpc.result id (Json.mkObj []))
  | "tools/list" =>
    return some (Rpc.result id (done (cacheable
      (Json.mkObj [("tools", Json.arr (tools.map (toolJson ·.spec)).toArray)]))))
  | "tools/call" =>
    let name := J.str params "name"
    match tools.find? (·.spec.name == name) with
    | none => return some (Rpc.error id Rpc.invalidParams s!"Unknown tool: {name}")
    | some t =>
      let args := match J.get params "arguments" with | Json.null => Json.mkObj [] | a => a
      let r ← t.run args
      return some (Rpc.result id (done (callResult r)))
  | _ => return some (Rpc.error id Rpc.methodNotFound s!"Method not found: {method}")

/-- Answer one line of input: a message, or a parse error. -/
def handleLine (info : Info) (tools : List (Tool es)) (line : String) : Pending es (Option Json) :=
  match Json.parse line with
  | .ok msg => handle info tools msg
  | .error e => pure (some (Rpc.error Json.null Rpc.parseError s!"Parse error: {e}"))

/-- Serve on standard input and output, one JSON-RPC message per line, until
input ends. `answer` runs one line's answer (built with `handleLine`) on the
runtime. Standard output carries only messages; log to standard error. -/
partial def serveStdio (answer : String → IO (Option Json)) : IO Unit := do
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  let rec loop : IO Unit := do
    let line ← stdin.getLine
    if line.isEmpty then return
    let line := line.trimAscii.toString
    if !line.isEmpty then
      if let some reply ← answer line then
        stdout.putStrLn reply.compress
        stdout.flush
    loop
  loop

end Server

end Mcp

end EleAi
