import EleAi.Mcp

/-!
# MCP: using a server's tools

`Mcp.connect` opens a session with a server, `Mcp.listTools` and
`Mcp.callTool` use it, and `Mcp.tools` turns every tool the server offers
into an Ele `Tool`, so an agent can hand them to `AI.chat` or `AI.gen` next
to its own.

## Layers

The client speaks JSON-RPC through the `McpRpc` effect: send a request to a
named server and get its result, or send a notification. How the message
travels is the handler's business:

- `McpRpc.io conns` (the runtime): servers started as subprocesses, one
  JSON line each way (the stdio transport).
- `McpRpc.viaHttp endpoints`: Streamable HTTP, through the `Http` effect.
  A response is either one JSON object or a stream of Server-Sent Events
  ending with the response; both are read.
- `McpRpc.loopback serve`: an in-process server, such as
  `Mcp.Server.handle`. Tests connect the client to Ele's own server this
  way, with no process or network.

## Two eras

`connect` follows the specification's backward-compatibility rule: it first
sends `server/discover` with modern `_meta`. A discovery result (or a
modern "unsupported version" error naming a version it shares) means a
modern server; any other answer means a legacy server, which then gets the
`initialize` handshake. The session remembers which, and every later
request is written for that era.
-/

namespace EleAi

open Lean Ele

/-- What can go wrong talking to an MCP server. -/
inductive McpError where
  /-- The server answered with a JSON-RPC error. -/
  | rpc (code : Int) (message : String) (data : Json := Json.null)
  /-- The message did not get through: process, pipe, HTTP. -/
  | transport (message : String)
  /-- The server answered something the client cannot use. -/
  | protocol (message : String)
  deriving Repr

def McpError.toString : McpError → String
  | .rpc code msg _ => s!"MCP error {code}: {msg}"
  | .transport m => s!"MCP transport: {m}"
  | .protocol m => s!"MCP protocol: {m}"

instance : ToString McpError := ⟨McpError.toString⟩

inductive McpRpcOp where
  /-- A request to the named server; the answer is its result. -/
  | request (server method : String) (params : Json)
  | notify (server method : String) (params : Json)

abbrev McpRpc : Sig := { Op := McpRpcOp, Ret := fun
  | .request .. => Except McpError Json
  | .notify .. => Unit }

namespace Mcp

variable {es es' a : List Sig} {α : Type}

/-- A JSON-RPC response's result, or its error. -/
def responseResult (msg : Json) : Except McpError Json :=
  match J.get msg "error" with
  | Json.null => .ok (J.get msg "result")
  | e => .error (.rpc ((e.getObjValAs? Int "code").toOption.getD 0) (J.str e "message") (J.get e "data"))

/-! ## Sessions -/

inductive Era where
  | modern (version : String)
  | legacy (version : String)
  deriving BEq, Repr

structure Session where
  server       : String
  era          : Era
  serverInfo   : Json := Json.null
  instructions : String := ""
  deriving Repr

/-- The `_meta` a modern request carries. -/
def requestMeta (version : String) (client : Info) : Json :=
  Json.mkObj [(metaKey "protocolVersion", .str version), (metaKey "clientInfo", client.toJson),
    (metaKey "clientCapabilities", Json.mkObj [])]

/-- A request's parameters, written for the session's era. -/
def Session.params (s : Session) (client : Info) (params : Json) : Json :=
  match s.era with
  | .modern v => merge params [("_meta", requestMeta v client)]
  | .legacy _ => params

/-- Open a session with `server`: discover whether it is modern, and fall
back to the `initialize` handshake if not. -/
def connect [Member McpRpc es] (server : String) (client : Info := {}) :
    Pending es (Except McpError Session) := do
  let ours := modernVersions.head!
  let probe ← send McpRpc (.request server "server/discover" (Json.mkObj [("_meta", requestMeta ours client)]))
  let modern : Option String := match probe with
    | .ok r =>
      let supported := ((J.get r "supportedVersions").getArr?.toOption.getD #[]).toList.filterMap (·.getStr?.toOption)
      modernVersions.find? supported.contains
    | .error (.rpc code _ data) =>
      if code == Rpc.unsupportedVersion then
        let supported := ((J.get data "supported").getArr?.toOption.getD #[]).toList.filterMap (·.getStr?.toOption)
        modernVersions.find? supported.contains
      else none
    | .error _ => none
  match modern, probe with
  | some v, .ok r =>
    pure (.ok { server, era := .modern v, serverInfo := J.get (J.get r "_meta") (metaKey "serverInfo"),
                instructions := J.str r "instructions" })
  | some v, .error _ => pure (.ok { server, era := .modern v })
  | none, _ =>
    let init ← send McpRpc (.request server "initialize" (Json.mkObj [
      ("protocolVersion", .str legacyVersions.head!), ("capabilities", Json.mkObj []),
      ("clientInfo", client.toJson)]))
    match init with
    | .error e => pure (.error e)
    | .ok r =>
      send McpRpc (.notify server "notifications/initialized" (Json.mkObj []))
      let v := J.str r "protocolVersion"
      pure (.ok { server, era := .legacy (if v.isEmpty then legacyVersions.head! else v),
                  serverInfo := J.get r "serverInfo", instructions := J.str r "instructions" })

/-- A request in the session's era. -/
def request [Member McpRpc es] (s : Session) (method : String) (params : Json) (client : Info := {}) :
    Pending es (Except McpError Json) :=
  send McpRpc (.request s.server method (s.params client params))

/-- The server's tools, following `nextCursor` through at most `pages`
pages. -/
def listTools [Member McpRpc es] (s : Session) (pages : Nat := 100) :
    Pending es (Except McpError (List ToolSpec)) :=
  let rec go : Nat → Option String → List ToolSpec → Pending es (Except McpError (List ToolSpec))
    | 0, _, acc => pure (.ok acc)
    | n + 1, cursor, acc => do
      let params := match cursor with
        | some c => Json.mkObj [("cursor", .str c)]
        | none => Json.mkObj []
      match ← request s "tools/list" params with
      | .error e => pure (.error e)
      | .ok r =>
        let tools := (J.arr r "tools").map fun t =>
          { name := J.str t "name", description := J.str t "description",
            inputSchema := J.get t "inputSchema" : ToolSpec }
        let acc := acc ++ tools
        match J.get r "nextCursor" with
        | .str c => go n (some c) acc
        | _ => pure (.ok acc)
  go pages none []

/-- The text in a tool result's content. Other kinds of content are named. -/
def contentText (r : Json) : String :=
  "\n".intercalate ((J.arr r "content").map fun c =>
    match J.str c "type" with
    | "text" => J.str c "text"
    | "resource" => (J.get (J.get c "resource") "text").getStr?.toOption.getD "[resource]"
    | t => s!"[{t}]")

/-- Call a tool. The outer result is whether the call got through; the
inner one is the tool's own success or failure, which is the model's to
handle. A structured result is preferred to its text. -/
def callTool [Member McpRpc es] (s : Session) (name : String) (args : Json) :
    Pending es (Except McpError (Except String Json)) := do
  match ← request s "tools/call" (Json.mkObj [("name", .str name), ("arguments", args)]) with
  | .error e => pure (.error e)
  | .ok r =>
    if J.str r "resultType" == "input_required" then
      pure (.error (.protocol s!"tool {name} asked the client for input, which Ele does not support yet"))
    else if J.get r "isError" == true then pure (.ok (.error (contentText r)))
    else match J.get r "structuredContent" with
      | Json.null => pure (.ok (.ok (.str (contentText r))))
      | sc => pure (.ok (.ok sc))

/-- The server's tools as Ele tools, named `prefix ++ name`. A call that does
not get through is reported to the model as the tool's error. -/
def tools [Member McpRpc es] (s : Session) (pre : String := "") :
    Pending es (Except McpError (List (Tool es))) := do
  match ← listTools s with
  | .error e => pure (.error e)
  | .ok specs => pure (.ok (specs.map fun spec =>
      { spec := { spec with name := pre ++ spec.name },
        run := fun args => do
          match ← callTool s spec.name args with
          | .ok r => pure r
          | .error e => pure (.error (toString e)) }))

end Mcp

/-! ## Transports -/

namespace McpRpc

variable {es es' a : List Sig} {α : Type}

/-- Talk to in-process servers: `serve name msg` answers a message for
server `name`, as `Mcp.Server.handle` does. Ids are numbered from 1. -/
def loopback [Remove McpRpc es es'] (serve : String → Json → Pending es' (Option Json))
    (x : Pending es α) : Pending es' α :=
  Pending.handleS (e := McpRpc) (fun _ a => .pure a)
    (fun (n : Nat) o k => match o with
      | .request server method params => do
        match ← serve server (Mcp.Rpc.request (toJson (n + 1)) method params) with
        | some reply => k (n + 1) (Mcp.responseResult reply)
        | none => k (n + 1) (.error (.transport "no answer"))
      | .notify server method params => do
        let _ ← serve server (Mcp.Rpc.notification method params)
        k n ())
    0 x

/-! ### Streamable HTTP -/

/-- An MCP server over HTTP. -/
structure Endpoint where
  url     : String
  /-- Extra headers, such as `Authorization`. -/
  headers : List (String × String) := []

/-- What the HTTP transport remembers about a server: a legacy session's id
and version, from `initialize`. -/
structure HttpState where
  nextId   : Nat := 1
  sessions : List (String × (Option String × String)) := []

/-- Standard Base64, with padding. -/
def base64 (b : ByteArray) : String := Id.run do
  let alphabet := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toList.toArray
  let mut out := ""
  let mut i := 0
  while i < b.size do
    let b0 := b[i]!.toNat
    let b1 := if i + 1 < b.size then b[i + 1]!.toNat else 0
    let b2 := if i + 2 < b.size then b[i + 2]!.toNat else 0
    let n := b0 * 65536 + b1 * 256 + b2
    out := out.push alphabet[n / 262144 % 64]!
    out := out.push alphabet[n / 4096 % 64]!
    out := out.push (if i + 1 < b.size then alphabet[n / 64 % 64]! else '=')
    out := out.push (if i + 2 < b.size then alphabet[n % 64]! else '=')
    i := i + 3
  return out

/-- A header value as the transport sends it: as is if plain printable
ASCII, otherwise in the `=?base64?…?=` form the specification gives. -/
def headerValue (s : String) : String :=
  let plain := s.all (fun c => c.toNat ≥ 0x20 && c.toNat ≤ 0x7E) && s.trimAscii.toString == s &&
    !(s.startsWith "=?base64?" && s.endsWith "?=")
  if plain then s else s!"=?base64?{base64 s.toUTF8}?="

/-- The headers for one message. -/
def httpHeaders (ep : Endpoint) (st : HttpState) (server method : String) (params : Json) :
    List (String × String) :=
  let version := J.str (J.get params "_meta") (Mcp.metaKey "protocolVersion")
  let session := st.sessions.lookup server
  let version := if !version.isEmpty then version else (session.map (·.2)).getD ""
  [("Content-Type", "application/json"), ("Accept", "application/json, text/event-stream"),
   ("Mcp-Method", method)] ++
  (if version.isEmpty then [] else [("MCP-Protocol-Version", version)]) ++
  (match J.get params "name", J.get params "uri" with
    | .str n, _ => [("Mcp-Name", headerValue n)]
    | _, .str u => [("Mcp-Name", headerValue u)]
    | _, _ => []) ++
  (match session.bind (·.1) with | some id => [("Mcp-Session-Id", id)] | none => []) ++
  ep.headers

/-- A POST of one message. -/
def post (ep : Endpoint) (headers : List (String × String)) (msg : Json) : Http.Request :=
  { method := "POST", url := ep.url, headers, body := msg.compress }

/-- A JSON-RPC error in an error response's body, if there is one: modern
servers send one with `400` and `404`, and the client's fallback depends on
telling it apart from a bare HTTP error. -/
def errorInBody (body : String) : Option McpError :=
  match Json.parse body with
  | .ok j => match Mcp.responseResult j with
    | .error e => some e
    | .ok _ => none
  | .error _ => none

/-- Read a response with id `id`: one JSON object, or the first event
carrying it in a stream. -/
def readResponse [Member Http es] (o : Http.Opened) (id : Json) : Pending es (Except McpError Json) := do
  let ct := (Http.header o.headers "content-type").getD ""
  if ct.startsWith "text/event-stream" then
    let r ← Http.foldOpen o.stream ((none : Option Json), ({} : Sse.State)) (fun (found, st) line =>
      match Sse.feed st line with
      | (st', some ev) =>
        match Json.parse ev.data with
        | .ok msg => if J.get msg "id" == id && J.get msg "method" == Json.null
            then pure (.done (some msg, st')) else pure (.yield (found, st'))
        | .error _ => pure (.yield (found, st'))
      | (st', none) => pure (.yield (found, st'))) 1000000
    pure <| match r with
      | .error e => .error (.transport (reprStr e))
      | .ok (some msg, _) => Mcp.responseResult msg
      | .ok (none, _) => .error (.protocol "the event stream ended without a response")
  else
    let r ← Http.foldOpen o.stream "" (fun acc line => pure (.yield (acc ++ line ++ "\n"))) 1000000
    pure <| match r with
      | .error e => .error (.transport (reprStr e))
      | .ok body => match Json.parse body with
        | .ok msg => Mcp.responseResult msg
        | .error e => .error (.protocol s!"not JSON: {e}")

/-- Talk to MCP servers over Streamable HTTP, through the `Http` effect this
handler adds to the front of the row. `endpoints` names each server. -/
def viaHttp [Remove McpRpc es es'] (endpoints : List (String × Endpoint)) (x : Pending es α) :
    Pending (Http :: es') α :=
  Pending.handleS (e := McpRpc) (fun _ a => .pure a)
    (fun (st : HttpState) o k => match o with
      | .request server method params =>
        match endpoints.lookup server with
        | none => k st (.error (.transport s!"no endpoint named {server}"))
        | some ep => do
          let id : Json := toJson st.nextId
          let st := { st with nextId := st.nextId + 1 }
          match ← Http.openStream (post ep (httpHeaders ep st server method params)
              (Mcp.Rpc.request id method params)) with
          | .error (.status code body _) =>
            k st (.error ((errorInBody body).getD (.transport s!"HTTP {code}: {body.take 200}")))
          | .error e => k st (.error (.transport (reprStr e)))
          | .ok opened =>
            let r ← readResponse opened id
            -- A legacy `initialize` starts a session: keep its id and version.
            let st := match method, r with
              | "initialize", .ok res =>
                { st with sessions := (server, (Http.header opened.headers "mcp-session-id",
                    J.str res "protocolVersion")) :: st.sessions.filter (·.1 != server) }
              | _, _ => st
            k st r
      | .notify server method params =>
        match endpoints.lookup server with
        | none => k st ()
        | some ep => do
          let _ ← Http.attempt (post ep (httpHeaders ep st server method params)
            (Mcp.Rpc.notification method params))
          k st ())
    {} (Pending.lift (e := Http) x)

/-! ### stdio: servers as subprocesses -/

/-- A server running as a subprocess. -/
structure Conn where
  /-- Write one line to the server. -/
  writeLine : String → IO Unit
  /-- Read one line, or `none` after `timeoutMs` (the read carries on, and
  the next call picks it up). -/
  readLine  : Nat → IO (Option String)
  nextId    : IO.Ref Nat
  kill      : IO Unit
  /-- How long to wait for an answer, in milliseconds. -/
  timeoutMs : Nat := 60000

/-- Start a server: `cmd args`, speaking MCP on its standard input and
output. Its standard error is passed through, for its logs. -/
def Conn.spawn (cmd : String) (args : Array String) (env : Array (String × Option String) := #[])
    (timeoutMs : Nat := 60000) : IO Conn := do
  let child ← IO.Process.spawn { cmd, args, env, stdin := .piped, stdout := .piped, stderr := .inherit }
  let (stdin, child) ← child.takeStdin
  let stdinRef ← IO.mkRef stdin
  let pending ← IO.mkRef (none : Option (Task (Except IO.Error String)))
  let stdout := child.stdout
  let readLine (ms : Nat) : IO (Option String) := do
    let t ← match ← pending.get with
      | some t => pure t
      | none => IO.asTask stdout.getLine Task.Priority.dedicated
    -- The timer checks for cancellation every 50 ms, so it can be stopped
    -- once the line is in: a program does not end while a task still runs.
    -- It also ends the wait when the fiber is interrupted.
    let stop ← Interrupt.current
    let timer ← IO.asTask do
      for _ in [0:ms / 50 + 1] do
        if ← IO.checkCanceled then return "\x00timeout"
        if let some stop := stop then
          if ← stop.isCancelled then return "\x00timeout"
        IO.sleep 50
      return "\x00timeout"
    let r ← IO.waitAny [t, timer]
    IO.cancel timer
    match r with
    | .ok "\x00timeout" => pending.set (some t); return none
    | .ok line => pending.set none; return some line
    | .error e => pending.set none; throw e
  return { writeLine := fun l => do let h ← stdinRef.get; h.putStrLn l; h.flush,
           readLine, nextId := ← IO.mkRef 1, kill := child.kill, timeoutMs }

/-- Send a request and wait for its response. Requests from the server are
answered (`ping`) or refused; notifications and stray lines are skipped. -/
partial def Conn.request (c : Conn) (method : String) (params : Json) : IO (Except McpError Json) := do
  let n ← c.nextId.modifyGet fun n => (n, n + 1)
  let id : Json := toJson n
  try c.writeLine (Mcp.Rpc.request id method params).compress
  catch e => return .error (.transport s!"cannot write to the server: {e}")
  let rec wait : IO (Except McpError Json) := do
    match ← c.readLine c.timeoutMs with
    | none => return .error (.transport s!"no answer to {method} in {c.timeoutMs} ms")
    | some "" => return .error (.transport "the server closed its output")
    | some line =>
      match Json.parse line with
      | .error _ => wait
      | .ok msg =>
        let m := J.str msg "method"
        if !m.isEmpty then
          -- A request from the server (legacy servers may send them).
          if J.get msg "id" != Json.null then
            let reply := if m == "ping" then Mcp.Rpc.result (J.get msg "id") (Json.mkObj [])
              else Mcp.Rpc.error (J.get msg "id") Mcp.Rpc.methodNotFound s!"Method not found: {m}"
            try c.writeLine reply.compress catch _ => pure ()
          wait
        else if J.get msg "id" == id then return Mcp.responseResult msg
        else wait
  wait

def Conn.notify (c : Conn) (method : String) (params : Json) : IO Unit :=
  try c.writeLine (Mcp.Rpc.notification method params).compress catch _ => pure ()

/-- The `Exec` handler for `McpRpc`: subprocess servers, by name. -/
def io (conns : List (String × Conn)) : (o : McpRpc.Op) → IO (McpRpc.Ret o)
  | .request server method params =>
    match conns.lookup server with
    | some c => c.request method params
    | none => pure (.error (.transport s!"no server named {server}"))
  | .notify server method params =>
    match conns.lookup server with
    | some c => c.notify method params
    | none => pure ()

end McpRpc

end EleAi
