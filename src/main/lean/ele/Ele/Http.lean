import Ele.Abort
import Ele.Runtime
import Ele.Retry
import Ele.Scope
import Ele.Curl
import Ele.Lines

/-!
# Http: an HTTP client effect

Kyo's `kyo-http` client, cut down to what JSON and streaming APIs need: send
a request and get the response, or open a request and read its body line by
line as it arrives. Failures are typed: `Http.request` raises
`Abort HttpError`, as the README's rule for later layers says.

Streaming is what LLM token streams and MCP's HTTP transport need: both send
Server-Sent Events (`Ele.Sse`), one line at a time, on a response that may
stay open for a long while.

A stream is a handle (`StreamId`): `openStream` starts the request and waits
for the status and headers, `next` reads one line of the body, `read` reads
the next chunk of it as raw bytes, and `close` ends it. `Http.foldLines`,
`Http.foldChunks` and `Http.foldSse` wrap them; `Ele.HttpStream` has more
(NDJSON, `Emit`, paged APIs).

Two handlers:

- `Http.io streams` performs requests for real. Since Lean's `Std` has no
  HTTP client and no TLS, it uses libcurl, in process (`Ele.Curl`), and
  falls back to the `curl` command only where libcurl cannot be loaded.
  Open streams are kept in `streams`.
- `Http.runWith f` answers requests with a pure function, so programs that use
  HTTP can be tested deterministically, without a network. A stream reads the
  body `f` returns, one line per `next` or per `read`.
-/

namespace Ele

namespace Http

structure Request where
  method  : String := "GET"
  url     : String
  headers : List (String × String) := []
  body    : String := ""
  /-- Give up on the whole request after this many milliseconds (`curl
  --max-time`); a timeout is a transport error. Without it too, the server has
  only ten seconds to accept the connection. -/
  timeoutMs : Option Nat := none

structure Response where
  status  : Nat
  body    : String
  /-- Response headers, names in lower case. -/
  headers : List (String × String) := []

/-- An open response stream. -/
structure StreamId where
  id : Nat
  deriving BEq, Repr

/-- What `openStream` gives back: the stream, its status and its headers. -/
structure Opened where
  stream  : StreamId
  status  : Nat
  headers : List (String × String) := []

/-- A response header, by name (case-insensitive). -/
def header (headers : List (String × String)) (name : String) : Option String :=
  headers.lookup name.toLower

end Http

/-- What can go wrong with a request. -/
inductive HttpError where
  /-- The request did not complete: no connection, DNS, TLS, … -/
  | transport (message : String)
  /-- The server answered with a status outside 200–299. The headers say,
  for a 429 or 503, how long to wait (`Retry-After`). -/
  | status (code : Nat) (body : String) (headers : List (String × String) := [])
  deriving Repr

inductive HttpOp where
  | send : Http.Request → HttpOp
  | openStream : Http.Request → HttpOp
  | next : Http.StreamId → HttpOp
  | read : Http.StreamId → HttpOp
  | close : Http.StreamId → HttpOp

/-- Sending a request answers with a response or a failure. Opening a stream
answers once the status and headers are in; each `next` is one line of the
body, and each `read` the next chunk of its bytes, or `none` at its end. -/
abbrev Http : Sig := { Op := HttpOp, Ret := fun
  | .send _       => Except HttpError Http.Response
  | .openStream _ => Except HttpError Http.Opened
  | .next _       => Except HttpError (Option String)
  | .read _       => Except HttpError (Option ByteArray)
  | .close _      => Unit }

namespace Http

variable {es es' : List Sig} {α σ : Type}

/-- Whether a status is a success (200–299). -/
def ok (status : Nat) : Bool := 200 ≤ status && status < 300

/-- A response with a status outside 200–299 is an error. -/
def check : Except HttpError Response → Except HttpError Response
  | .ok resp =>
    if ok resp.status then .ok resp
    else .error (.status resp.status resp.body resp.headers)
  | .error e => .error e

/-- Send a request and get the outcome as a value: the response, or why it
failed (transport, or a status outside 200–299). For handlers that turn
`HttpError` into their own error type. -/
def attempt [Member Http es] (req : Request) : Pending es (Except HttpError Response) :=
  (send Http (.send req)).bind fun r => .pure (check r)

/-- Send a request. Transport failures and non-2xx statuses are raised as
typed `HttpError`s. -/
def request [Member Http es] [Member (Abort HttpError) es] (req : Request) : Pending es Response :=
  (attempt req).bind Abort.get

/-! ## Which failures to retry -/

/-- How long a response asks the client to wait, in milliseconds:
`retry-after-ms` (sent by OpenAI and Anthropic), or `Retry-After` in whole
seconds. An HTTP date in `Retry-After` is not read. -/
def retryAfterMs (headers : List (String × String)) : Option Nat :=
  match (header headers "retry-after-ms").bind (·.trimAscii.toString.toNat?) with
  | some ms => some ms
  | none => (header headers "retry-after").bind (·.trimAscii.toString.toNat?) |>.map (· * 1000)

/-- Whether a status is worth retrying: timeouts (408), rate limits (429),
server errors (5xx, including Anthropic's 529 "overloaded"). -/
def retryableStatus (code : Nat) : Bool := code == 408 || code == 429 || code ≥ 500

/-- The classifier for `Retry`: transport failures and retryable statuses are
transient, honouring `Retry-After`; any other 4xx is permanent. -/
def classify : HttpError → Retry.Decision
  | .transport _ => .retry
  | .status code _ headers =>
    if retryableStatus code then
      match retryAfterMs headers with
      | some ms => .retryAfter ms
      | none => .retry
    else .stop

#guard classify (.status 429 "" [("retry-after", "7")]) == .retryAfter 7000
#guard classify (.status 529 "" [("retry-after-ms", "250")]) == .retryAfter 250
#guard classify (.status 503 "") == .retry
#guard classify (.status 400 "") == .stop
#guard classify (.status 404 "") == .stop
#guard classify (.transport "reset") == .retry

/-! ## Streams -/

/-- Open a request as a stream. A status outside 200–299 is an error, with
the whole body read, as `attempt` gives it. -/
def openStream [Member Http es] (req : Request) : Pending es (Except HttpError Opened) :=
  send Http (.openStream req)

/-- The next line of a stream's body, without its line ending; `none` at the
end of the body. -/
def next [Member Http es] (s : StreamId) : Pending es (Except HttpError (Option String)) :=
  send Http (.next s)

/-- The next chunk of a stream's body, as raw bytes, in whatever pieces the
network delivered it; `none` at the end of the body. Use `next` or `read` on
a stream, not both: lines that `next` has decoded but not given back come
back from `read` with `\n` endings. -/
def read [Member Http es] (s : StreamId) : Pending es (Except HttpError (Option ByteArray)) :=
  send Http (.read s)

/-- Close a stream, whether or not its body was read to the end. -/
def close [Member Http es] (s : StreamId) : Pending es Unit :=
  send Http (.close s)

/-- Read up to `fuel` lines of an open stream, folding each into the state,
and close it. Stops early when `step` answers `.done`. Gives the state it
got to, and the transport failure that ended the stream part way, if one
did. -/
def foldOpenTo [Member Http es] (s : StreamId) (init : σ)
    (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat) :
    Pending es (σ × Option HttpError) :=
  let rec go : Nat → σ → Pending es (σ × Option HttpError)
    | 0, acc => do close s; pure (acc, none)
    | n + 1, acc => do
      match ← next s with
      | .error e    => do close s; pure (acc, some e)
      | .ok none    => do close s; pure (acc, none)
      | .ok (some line) =>
        match ← step acc line with
        | .done acc'  => do close s; pure (acc', none)
        | .yield acc' => go n acc'
  go fuel init

/-- `foldOpenTo` for a caller with no use for part of a stream: the final
state, or the failure. -/
def foldOpen [Member Http es] (s : StreamId) (init : σ)
    (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat) :
    Pending es (Except HttpError σ) := do
  match ← foldOpenTo s init step fuel with
  | (acc, none) => pure (.ok acc)
  | (_, some e) => pure (.error e)

/-- Read up to `fuel` chunks of an open stream, folding each into the state,
and close it; `foldOpen` for raw bytes. -/
def foldOpenChunks [Member Http es] (s : StreamId) (init : σ)
    (step : σ → ByteArray → Pending es (ForInStep σ)) (fuel : Nat) :
    Pending es (Except HttpError σ) :=
  let rec go : Nat → σ → Pending es (Except HttpError σ)
    | 0, acc => do close s; pure (.ok acc)
    | n + 1, acc => do
      match ← read s with
      | .error e    => do close s; pure (.error e)
      | .ok none    => do close s; pure (.ok acc)
      | .ok (some chunk) =>
        match ← step acc chunk with
        | .done acc'  => do close s; pure (.ok acc')
        | .yield acc' => go n acc'
  go fuel init

/-- Open a request and fold the chunks of its body as they arrive: for
bodies that are not lines (audio, images, archives). -/
def foldChunks [Member Http es] (req : Request) (init : σ)
    (step : σ → ByteArray → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except HttpError σ) := do
  match ← openStream req with
  | .error e => pure (.error e)
  | .ok o    => foldOpenChunks o.stream init step fuel

/-- Open a request and fold the lines of its body, as they arrive. At most
`fuel` lines are read (the model is total), a million by default. -/
def foldLines [Member Http es] (req : Request) (init : σ)
    (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except HttpError σ) := do
  match ← openStream req with
  | .error e => pure (.error e)
  | .ok o    => foldOpen o.stream init step fuel

/-- Open a stream and register its `close` with the enclosing `Scope`, whose
finalizers run in `fs`. However the block ends (success, an `ε` failure, or
a timeout that abandons the rest of it), the stream is closed when the scope
closes. Closing a stream twice is harmless: the second close finds nothing
open. -/
def openScoped {fs : List Sig} [Member Http es] [Member (Scope fs) es] [Member Http fs] (req : Request) :
    Pending es (Except HttpError Opened) := do
  match ← openStream req with
  | .ok o => Scope.ensure (fs := fs) (close o.stream); pure (.ok o)
  | .error e => pure (.error e)

/-- `foldLines`, with the stream's `close` registered with the enclosing
`Scope` (see `openScoped`). -/
def foldLinesScoped {fs : List Sig} [Member Http es] [Member (Scope fs) es] [Member Http fs]
    (req : Request) (init : σ) (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except HttpError σ) := do
  match ← openScoped (fs := fs) req with
  | .error e => pure (.error e)
  | .ok o    => foldOpen o.stream init step fuel

/-- `foldLines` for a fiber that may be interrupted, by `Async.timeout` say:
the stream is closed then too, wherever the fiber was stopped. -/
def foldLinesEnsured [Member Http es] [Member Async es] (req : Request) (init : σ)
    (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except HttpError σ) :=
  (send Http (.openStream req)).bind fun
    | .error e => .pure (.error e)
    | .ok o    => Async.ensuring (close o.stream) (foldOpen o.stream init step fuel)

/-! ## The pure handler -/

/-- The lines of a body, as a stream reads them: split at line feeds, with a
carriage return before one dropped, and no empty line after a final line
feed. -/
def bodyLines (body : String) : List String :=
  let ls := (body.splitOn "\n").map fun l => if l.endsWith "\r" then (l.dropEnd 1).toString else l
  match ls.reverse with
  | "" :: rest => rest.reverse
  | _ => ls

/-- The text of a line's bytes, without the carriage return that may end it. -/
def lineText (l : List UInt8) : String :=
  Lines.decode ⟨(if l.getLast? = some 13 then l.dropLast else l).toArray⟩

/-- The bytes of the first line and those after its line feed, if there is one. -/
def cutLine : List UInt8 → Option (List UInt8 × List UInt8)
  | [] => none
  | b :: bs => if b = Lines.lf then some ([], bs) else (cutLine bs).map fun (l, rest) => (b :: l, rest)

/-- The state of the pure handler: the next stream's number, and for each open
stream the bytes not yet read. -/
structure Served where
  next  : Nat := 0
  open_ : List (Nat × List UInt8) := []

/-- `id` has `rest` left. -/
def Served.put (st : Served) (id : Nat) (rest : List UInt8) : Served :=
  { st with open_ := (id, rest) :: st.open_.filter (·.1 != id) }

/-- One operation of the pure handler. -/
def Served.step (f : Request → Except HttpError Response) (st : Served) : (o : Http.Op) → Served × Http.Ret o
  -- Any status is an answer here, as with `io`; `attempt` checks it.
  | .send req => (st, f req)
  | .openStream req => match check (f req) with
    | .ok resp => ({ next := st.next + 1, open_ := (st.next, resp.body.toUTF8.data.toList) :: st.open_ },
        .ok { stream := ⟨st.next⟩, status := resp.status, headers := resp.headers })
    | .error e => (st, .error e)
  | .next s => match st.open_.lookup s.id with
    | none | some [] => (st, .ok none)
    | some (b :: bs) => match cutLine (b :: bs) with
      | some (l, rest) => (st.put s.id rest, .ok (some (lineText l)))
      | none => (st.put s.id [], .ok (some (lineText (b :: bs))))
  | .read s => match st.open_.lookup s.id with
    | none | some [] => (st, .ok none)
    | some (b :: bs) => match cutLine (b :: bs) with
      | some (l, _) => (st.put s.id ((b :: bs).drop (l.length + 1)), .ok (some ⟨((b :: bs).take (l.length + 1)).toArray⟩))
      | none => (st.put s.id [], .ok (some ⟨(b :: bs).toArray⟩))
  | .close s => ({ st with open_ := st.open_.filter (·.1 != s.id) }, ())

/-- Answer every request with `f`: a pure, deterministic handler for tests.
A stream reads the body that `f` gives: one line per `next`, and one line,
with its line ending, per `read`, so a test sees a body in several chunks.
`Ele.Trace.served_follows` proves that it obeys the rule the real handler is
tested against. -/
def runWith [Remove Http es es'] (f : Request → Except HttpError Response) (x : Pending es α) :
    Pending es' α :=
  Pending.handleS (e := Http) (fun _ a => .pure a)
    (fun (st : Served) o k => let (st', x) := st.step f o; k st' x) {} x

/-! ## The real handler

A transport starts a request and hands back a `Raw` response: status,
headers, and a way to pull the body one chunk at a time. Two transports:

- `native`, the default: libcurl in this process (`Ele.Curl`). No process
  is started, headers (and the API keys in them) never leave memory, and the
  body arrives in the chunks the network delivers.
- `cli`, the `curl` command, as Ele used before. Kept as a fallback for a
  machine where libcurl cannot be loaded, or on request (`ELE_HTTP=cli`).

On top of either, `Live` turns chunks into lines for `next` with
`Lines.Decoder`, so a line, a CRLF or a UTF-8 character split across
chunks comes out whole. -/

/-- A response being received, from either transport. -/
structure Raw where
  status    : Nat
  headers   : List (String × String)
  /-- The next chunk of the body as it arrives; empty at its end. A transport
  failure part way is thrown. -/
  readChunk : IO ByteArray
  /-- Stop the transfer if it is still running, and free it. -/
  close     : IO Unit

/-- How requests reach the network. -/
abbrev Transport := Request → IO (Except HttpError Raw)

/-- A header line `Name: value`, name in lower case. -/
def parseHeader (line : String) : Option (String × String) :=
  match line.splitOn ":" with
  | name :: rest@(_ :: _) =>
    some (name.trimAscii.toString.toLower, (":".intercalate rest).trimAscii.toString)
  | _ => none

#guard parseHeader "Retry-After: 7" == some ("retry-after", "7")
#guard parseHeader "location: https://x/y" == some ("location", "https://x/y")
#guard parseHeader "garbage" == none

/-- The native transport: libcurl, in process. -/
def native : Transport := fun req => do
  -- libcurl drops a header written `Name:` with no value; `Name;` sends it empty.
  let lines := req.headers.toArray.map fun (k, v) => if v.isEmpty then s!"{k};" else s!"{k}: {v}"
  try
    let t ← Curl.start req.method req.url lines req.body.toUTF8 (req.timeoutMs.getD 0).toUInt64
    let status ← Curl.status t
    let headers := (← Curl.headerLines t).toList.filterMap parseHeader
    return .ok { status := status.toNat, headers, readChunk := Curl.read t, close := Curl.close t }
  catch e =>
    return .error (.transport (toString e))

/-- A line read from `curl`, without its line ending. -/
private def chomp (s : String) : String :=
  let s := if s.endsWith "\n" then (s.dropEnd 1).toString else s
  if s.endsWith "\r" then (s.dropEnd 1).toString else s

/-- Read the status line and headers `curl -D -` writes before the body.
Informational answers (`100 Continue`) come first in their own block and are
skipped. `none` if `curl` wrote no status line, which means it failed. -/
private partial def readHead (readLine : IO String) : IO (Option (Nat × List (String × String))) := do
  let first ← readLine
  if first.isEmpty then return none
  let status := ((chomp first).splitOn " ")[1]?.bind String.toNat? |>.getD 0
  let mut headers := []
  repeat
    let l ← readLine
    let l := chomp l
    if l.isEmpty then break
    if let some h := parseHeader l then headers := headers ++ [h]
  if 100 ≤ status && status < 200 then readHead readLine
  else return some (status, headers)

/-- The `curl` command as a transport. Headers go through a private
temporary file rather than the command line, so secrets such as API keys do
not show up in the process list. -/
def cli : Transport := fun req => do
  let (h, headerFile) ← IO.FS.createTempFile
  let removeHeaders : IO Unit := try IO.FS.removeFile headerFile catch _ => pure ()
  try
    for (k, v) in req.headers do h.putStrLn s!"{k}: {v}"
    h.flush
    -- `-D -` writes the status line and headers to stdout before the body;
    -- `-N` passes the body on as it arrives. Proxy CONNECT answers are left out.
    let child ← IO.Process.spawn {
      cmd := "curl",
      args := #["-sS", "-N", "--connect-timeout", "10", "--suppress-connect-headers", "-X", req.method, req.url,
                "-H", s!"@{headerFile}", "-D", "-", "-o", "-"] ++
              (if req.body.isEmpty then #[] else #["--data-binary", "@-"]) ++
              (match req.timeoutMs with
                | some ms => #["--max-time", toString ((ms.toFloat / 1000.0))]
                | none => #[]),
      stdin := .piped, stdout := .piped, stderr := .piped }
    let (stdin, child) ← child.takeStdin
    stdin.putStr req.body
    stdin.flush
    let stderr ← IO.asTask child.stderr.readToEnd Task.Priority.dedicated
    let finished ← IO.mkRef (none : Option (UInt32 × String))
    let finish : IO (UInt32 × String) := do
      if let some r ← finished.get then return r
      let code ← child.wait
      removeHeaders
      let err := match stderr.get with | .ok s => s.trimAscii.toString | .error e => toString e
      finished.set (some (code, err))
      pure (code, err)
    let head ← try readHead (Interrupt.blocking child.stdout.getLine) catch e =>
      -- Interrupted: stop `curl`, which also ends the read left behind.
      try child.kill catch _ => pure ()
      let _ ← finish
      throw e
    match head with
    | none =>
      let (code, err) ← finish
      return .error (.transport s!"curl exited with {code}: {err}")
    | some (status, headers) =>
      let readChunk : IO ByteArray := do
        let b ← Interrupt.blocking (child.stdout.read 65536)
        if !b.isEmpty then return b
        let (code, err) ← finish
        if code != 0 then throw (IO.userError s!"curl exited with {code}: {err}")
        return b
      let close : IO Unit := do
        if (← finished.get).isNone then
          try child.kill catch _ => pure ()
          let _ ← finish
      return .ok { status, headers, readChunk, close }
  catch e =>
    removeHeaders
    return .error (.transport (toString e))

/-- The transport to use: `ELE_HTTP=cli` asks for the `curl` command;
otherwise libcurl, falling back to the command (with a warning) where libcurl
cannot be loaded. -/
def defaultTransport : IO Transport := do
  if (← IO.getEnv "ELE_HTTP") == some "cli" then return cli
  try
    let _ ← Curl.version
    return native
  catch e =>
    IO.eprintln s!"[http] {e}; using the curl command instead"
    return cli

/-- A stream open on the real handler: its response, and the lines decoded
from it but not yet read. -/
structure Live where
  raw     : Raw
  decoder : IO.Ref Lines.Decoder
  queued  : IO.Ref (List String)
  ended   : IO.Ref Bool

/-- The streams open on the real handler, by number, and the transport they
use. -/
structure Streams where
  transport : Transport
  next : IO.Ref Nat
  open_ : IO.Ref (List (Nat × Live))

/-- No streams open yet, over `transport` (by default, `defaultTransport`). -/
def Streams.new (transport : Option Transport := none) : IO Streams := do
  let transport ← match transport with | some t => pure t | none => defaultTransport
  pure { transport, next := ← IO.mkRef 0, open_ := ← IO.mkRef [] }

/-- How many streams are open: the leak counter. A program that has ended
should leave none. -/
def Streams.openCount (s : Streams) : IO Nat := return (← s.open_.get).length

/-- Close every stream still open. -/
def Streams.closeAll (s : Streams) : IO Unit := do
  let open_ ← s.open_.modifyGet fun l => (l, [])
  for (_, live) in open_ do
    try live.raw.close catch _ => pure ()

/-- Run `f` with a fresh set of streams, and close any it leaves open, also
when `f` throws. The last line of defence: inside a program, `openScoped`
closes streams as soon as their scope ends. -/
def withStreams {β : Type} (f : Streams → IO β) (transport : Option Transport := none) : IO β := do
  let s ← Streams.new transport
  try f s finally s.closeAll

/-- Close a stream and forget it. Closing it twice is harmless. -/
def Streams.close (s : Streams) (id : Nat) : IO Unit := do
  let live ← s.open_.modifyGet fun l => (l.lookup id, l.filter (·.1 != id))
  if let some live := live then
    -- Closing early stops the transfer, whose body may never end (an event
    -- stream).
    try live.raw.close catch _ => pure ()

/-- After a read of stream `id`: if the read was cut short because its fiber
was interrupted, close the stream, since the fiber will not. -/
private def Streams.closeIfInterrupted (s : Streams) (id : Nat) : IO Unit := do
  if ← Interrupt.requested then s.close id

private def transportError (e : IO.Error) : HttpError := .transport (toString e)

/-- The next line of a live stream, reading chunks until one completes it. -/
partial def Live.nextLine (live : Live) : IO (Except HttpError (Option String)) := do
  match ← live.queued.get with
  | l :: rest => live.queued.set rest; return .ok (some l)
  | [] =>
    if ← live.ended.get then return .ok none
    let chunk ← try live.raw.readChunk catch e => return .error (transportError e)
    if chunk.isEmpty then
      live.ended.set true
      let last := (← live.decoder.get).finish
      live.decoder.set {}
      return .ok last
    let (ls, d) := (← live.decoder.get).push chunk
    live.decoder.set d
    live.queued.set ls.toList
    live.nextLine

/-- The next chunk of a live stream. Lines already decoded by `next` come
back first (with line feeds), then the bytes of an unfinished line, so a
stream can switch from lines to chunks without losing anything. -/
def Live.nextChunk (live : Live) : IO (Except HttpError (Option ByteArray)) := do
  let queued ← live.queued.modifyGet fun q => (q, [])
  let pending ← live.decoder.modifyGet fun d => (d.pending, {})
  let held := queued.foldl (fun b l => b ++ (l ++ "\n").toUTF8) .empty ++ pending
  if !held.isEmpty then return .ok (some held)
  if ← live.ended.get then return .ok none
  let chunk ← try live.raw.readChunk catch e => return .error (transportError e)
  if chunk.isEmpty then live.ended.set true; return .ok none
  return .ok (some chunk)

/-- Read the rest of a body, then free the transfer. -/
private partial def drain (raw : Raw) (acc : ByteArray := .empty) : IO (Except HttpError ByteArray) := do
  let chunk ← try raw.readChunk catch e => do
    try raw.close catch _ => pure ()
    return .error (transportError e)
  if chunk.isEmpty then
    raw.close
    return .ok acc
  drain raw (acc ++ chunk)

/-- Perform a request and read its whole body. -/
def perform (transport : Transport) (req : Request) : IO (Except HttpError Response) := do
  match ← transport req with
  | .error e => return .error e
  | .ok raw =>
    return (← drain raw).map fun body => { status := raw.status, body := Lines.decode body, headers := raw.headers }

/-- The answer, unless it is a failure and the fiber was interrupted: then the
failure is only the transfer being cut short, and like any other operation
this one ends without an answer. -/
private def unlessStopped {β : Type} (r : Except HttpError β) : IO (Except HttpError β) := do
  -- The transfer is cut short only after the token is cancelled, so looking now is not too early.
  match Interrupt.report (← Interrupt.requested) r with
  | some r => return r
  | none => throw Interrupt.stopped

/-- The `Exec` handler for `Http`: perform requests for real, over
`streams`' transport, keeping open streams in `streams`. -/
def io (streams : Streams) : (o : Http.Op) → IO (Http.Ret o)
  | .send req => do unlessStopped (← perform streams.transport req)
  | .openStream req => do
    match ← streams.transport req with
    | .error e => unlessStopped (.error e)
    | .ok raw =>
      if !ok raw.status then
        return ← unlessStopped (match ← drain raw with
          | .ok body => .error (.status raw.status (Lines.decode body) raw.headers)
          | .error e => .error e)
      let n ← streams.next.modifyGet fun n => (n, n + 1)
      let live : Live := { raw, decoder := ← IO.mkRef {}, queued := ← IO.mkRef [], ended := ← IO.mkRef false }
      streams.open_.modify ((n, live) :: ·)
      return .ok { stream := ⟨n⟩, status := raw.status, headers := raw.headers }
  | .next s => do
    match (← streams.open_.get).lookup s.id with
    | none => return .ok none
    | some live => do let r ← live.nextLine; streams.closeIfInterrupted s.id; unlessStopped r
  | .read s => do
    match (← streams.open_.get).lookup s.id with
    | none => return .ok none
    | some live => do let r ← live.nextChunk; streams.closeIfInterrupted s.id; unlessStopped r
  | .close s => streams.close s.id

end Http

end Ele
