import Ele.Abort
import Ele.Runtime
import Ele.Retry
import Ele.Scope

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
for the status and headers, `next` reads one line of the body, and `close`
ends it. `Http.foldLines` and `Http.foldSse` wrap the three.

Two handlers:

- `Http.io streams` performs requests for real, with `curl` (Lean's
  `Std.Http` has no TLS). Headers go through a private temporary file rather
  than the command line, so secrets such as API keys do not show up in the
  process list. Open streams are kept in `streams`.
- `Http.runWith f` answers requests with a pure function, so programs that use
  HTTP can be tested deterministically, without a network. A stream reads the
  lines of the body `f` returns.
-/

namespace Ele

namespace Http

structure Request where
  method  : String := "GET"
  url     : String
  headers : List (String × String) := []
  body    : String := ""
  /-- Give up on the whole request after this many milliseconds (`curl
  --max-time`); a timeout is a transport error. -/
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
  | close : Http.StreamId → HttpOp

/-- Sending a request answers with a response or a failure. Opening a stream
answers once the status and headers are in; each `next` is one line of the
body, or `none` at its end. -/
abbrev Http : Sig := { Op := HttpOp, Ret := fun
  | .send _       => Except HttpError Http.Response
  | .openStream _ => Except HttpError Http.Opened
  | .next _       => Except HttpError (Option String)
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

/-- Close a stream, whether or not its body was read to the end. -/
def close [Member Http es] (s : StreamId) : Pending es Unit :=
  send Http (.close s)

/-- Read up to `fuel` lines of an open stream, folding each into the state,
and close it. Stops early when `step` answers `.done`. A transport failure
part way closes the stream and is returned with the state so far. -/
def foldOpen [Member Http es] (s : StreamId) (init : σ)
    (step : σ → String → Pending es (ForInStep σ)) (fuel : Nat) :
    Pending es (Except HttpError σ) :=
  let rec go : Nat → σ → Pending es (Except HttpError σ)
    | 0, acc => do close s; pure (.ok acc)
    | n + 1, acc => do
      match ← next s with
      | .error e    => do close s; pure (.error e)
      | .ok none    => do close s; pure (.ok acc)
      | .ok (some line) =>
        match ← step acc line with
        | .done acc'  => do close s; pure (.ok acc')
        | .yield acc' => go n acc'
  go fuel init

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

/-! ## The pure handler -/

/-- The lines of a body, as a stream reads them: split at line feeds, with a
carriage return before one dropped, and no empty line after a final line
feed. -/
def bodyLines (body : String) : List String :=
  let ls := (body.splitOn "\n").map fun l => if l.endsWith "\r" then (l.dropEnd 1).toString else l
  match ls.reverse with
  | "" :: rest => rest.reverse
  | _ => ls

/-- Answer every request with `f`: a pure, deterministic handler for tests.
A stream reads the lines of the body that `f` gives. -/
def runWith [Remove Http es es'] (f : Request → Except HttpError Response) (x : Pending es α) :
    Pending es' α :=
  Pending.handleS (e := Http) (fun _ a => .pure a)
    (fun (st : Nat × List (Nat × List String)) o k => match o with
      | .send req => k st (check (f req))
      | .openStream req =>
        match check (f req) with
        | .ok resp => k (st.1 + 1, (st.1, bodyLines resp.body) :: st.2)
            (.ok { stream := ⟨st.1⟩, status := resp.status, headers := resp.headers })
        | .error e => k st (.error e)
      | .next s =>
        match st.2.lookup s.id with
        | some (l :: rest) =>
          k (st.1, st.2.map fun p => if p.1 == s.id then (p.1, rest) else p) (.ok (some l))
        | _ => k st (.ok none)
      | .close s => k (st.1, st.2.filter (·.1 != s.id)) ())
    (0, []) x

/-! ## The real handler -/

/-- A stream that `curl` is still writing: how to read its next line, and how
to end it (stop `curl` if need be, then report its exit code and stderr). -/
structure Live where
  readLine : IO String
  /-- Stop `curl` before the body has ended. -/
  kill     : IO Unit
  finish   : IO (UInt32 × String)

/-- The streams open on the real handler, by number. -/
structure Streams where
  next : IO.Ref Nat
  open_ : IO.Ref (List (Nat × Live))

/-- No streams open yet. -/
def Streams.new : IO Streams := do
  pure { next := ← IO.mkRef 0, open_ := ← IO.mkRef [] }

/-- How many streams are open: the leak counter. A program that has ended
should leave none. -/
def Streams.openCount (s : Streams) : IO Nat := return (← s.open_.get).length

/-- Close every stream still open: stop its `curl` and collect it. -/
def Streams.closeAll (s : Streams) : IO Unit := do
  let open_ ← s.open_.modifyGet fun l => (l, [])
  for (_, live) in open_ do
    try live.kill catch _ => pure ()
    try let _ ← live.finish catch _ => pure ()

/-- Run `f` with a fresh set of streams, and close any it leaves open, also
when `f` throws. The last line of defence: inside a program, `openScoped`
closes streams as soon as their scope ends. -/
def withStreams {β : Type} (f : Streams → IO β) : IO β := do
  let s ← Streams.new
  try f s finally s.closeAll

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
    match l.splitOn ":" with
    | name :: rest => headers := headers ++ [(name.trimAscii.toString.toLower,
        (":".intercalate rest).trimAscii.toString)]
    | [] => pure ()
  if 100 ≤ status && status < 200 then readHead readLine
  else return some (status, headers)

/-- Start `curl` on a request and read its status and headers. The body is
left to read from the returned `Live`. -/
def start (req : Request) : IO (Except HttpError (Nat × List (String × String) × Live)) := do
  let (h, headerFile) ← IO.FS.createTempFile
  let removeHeaders : IO Unit := try IO.FS.removeFile headerFile catch _ => pure ()
  try
    for (k, v) in req.headers do h.putStrLn s!"{k}: {v}"
    h.flush
    -- `-D -` writes the status line and headers to stdout before the body;
    -- `-N` passes the body on as it arrives. Proxy CONNECT answers are left out.
    let child ← IO.Process.spawn {
      cmd := "curl",
      args := #["-sS", "-N", "--suppress-connect-headers", "-X", req.method, req.url,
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
    let finish : IO (UInt32 × String) := do
      let code ← child.wait
      removeHeaders
      let err := match stderr.get with | .ok s => s.trimAscii.toString | .error e => toString e
      pure (code, err)
    let live : Live := { readLine := child.stdout.getLine, kill := child.kill, finish }
    match ← readHead live.readLine with
    | some (status, headers) => return .ok (status, headers, live)
    | none =>
      let (code, err) ← finish
      return .error (.transport s!"curl exited with {code}: {err}")
  catch e =>
    removeHeaders
    return .error (.transport (toString e))

/-- Read the rest of a body and end `curl`. -/
private def finishBody (live : Live) (status : Nat) (headers : List (String × String)) :
    IO (Except HttpError Response) := do
  let mut body := ""
  repeat
    let l ← live.readLine
    if l.isEmpty then break
    body := body ++ l
  let (code, err) ← live.finish
  if code != 0 then return .error (.transport s!"curl exited with {code}: {err}")
  return .ok { status, body, headers }

/-- Perform a request with `curl`. -/
def perform (req : Request) : IO (Except HttpError Response) := do
  match ← start req with
  | .error e => return .error e
  | .ok (status, headers, live) => finishBody live status headers

/-- The `Exec` handler for `Http`: perform requests for real, keeping open
streams in `streams`. -/
def io (streams : Streams) : (o : Http.Op) → IO (Http.Ret o)
  | .send req => perform req
  | .openStream req => do
    match ← start req with
    | .error e => return .error e
    | .ok (status, headers, live) =>
      if !ok status then
        return match ← finishBody live status headers with
          | .ok resp => .error (.status status resp.body headers)
          | .error e => .error e
      let n ← streams.next.modifyGet fun n => (n, n + 1)
      streams.open_.modify ((n, live) :: ·)
      return .ok { stream := ⟨n⟩, status, headers }
  | .next s => do
    match (← streams.open_.get).lookup s.id with
    | none => return .ok none
    | some live =>
      let l ← live.readLine
      if !l.isEmpty then return .ok (some (chomp l))
      streams.open_.modify (·.filter (·.1 != s.id))
      let (code, err) ← live.finish
      if code != 0 then return .error (.transport s!"curl exited with {code}: {err}")
      return .ok none
  | .close s => do
    match (← streams.open_.get).lookup s.id with
    | none => pure ()
    | some live =>
      streams.open_.modify (·.filter (·.1 != s.id))
      -- Closing early: stop `curl`, whose body may never end (an event
      -- stream), then collect it.
      try live.kill catch _ => pure ()
      let _ ← live.finish

end Http

end Ele
