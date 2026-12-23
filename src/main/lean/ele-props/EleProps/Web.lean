import EleProps.Handlers
import Std.Async.TCP

/-!
# The real HTTP handler, replayed

A small server on this machine answers each path in a way that `answer` knows:
bodies with multi-byte characters and all kinds of line ends, sent in pieces cut
anywhere, connections that are refused, break off or stall. Random programs use
it through `Http.io` and libcurl, with faults injected on top, and
`Ele.Trace.linearize` has to explain what they were told (`Trace.httpRule`). In
the end no stream may be left open.
-/

namespace EleProps
open Ele

/-! ## The server -/

def bodies : Array String := #["", "one line", "a\nb\n", "ಎಲೆ\r\nx\r\n\r\nend", "data: {\"x\":1}\n\n\ndata: €𝔼\n",
  "\n".intercalate ((List.range 300).map fun i => s!"line {i} ಕನ್ನಡ"), "\n", "\r\nafter"]

def statuses : Array Nat := #[200, 200, 201, 200, 404, 200, 503]

/-- What the server answers on the path `/n`, or `/echo/n` with what it was
sent. -/
def answer (r : Http.Request) : Trace.Answer :=
  let n := ((r.url.splitOn "/").getLast?.bind (·.toNat?)).getD 0
  if n % 23 = 22 then { response := none } else
  let body := if r.url.contains "/echo/" then
      s!"{r.method} {(r.headers.lookup "x-token").getD "-"}\n{r.body}"
    else bodies[n % bodies.size]!
  { response := some { status := statuses[n % statuses.size]!, body, headers := [("x-number", toString n)] },
    ending := if n % 11 = 9 then .stall else if n % 5 = 3 then .cut else .whole }

/-- Read a request: its method, path, headers and body. -/
partial def readRequest (c : Std.Async.TCP.Socket.Client) (got : ByteArray := .empty) : Std.Async.Async (Option Http.Request) := do
  let text := Lines.decode got
  match text.splitOn "\r\n\r\n" with
  | head :: body@(_ :: _) =>
    let lines := head.splitOn "\r\n"
    let headers := lines.tail.filterMap Http.parseHeader
    let have_ := got.size - head.utf8ByteSize - 4
    if have_ ≥ ((headers.lookup "content-length").bind (·.toNat?)).getD 0 then
      match (lines.headD "").splitOn " " with
      | method :: url :: _ => return some { method, url, headers, body := "\r\n\r\n".intercalate body }
      | _ => return none
    else more
  | _ => more
where more := do
  match ← c.recv? 65536 with
  | some b => readRequest c (got ++ b)
  | none => return none

/-- The lengths of the pieces a body is sent in, for path `n`. -/
def pieces (n : Nat) (b : ByteArray) : List ByteArray :=
  let size := #[1000000, 3, 7, 1, 50][n / 8 % 5]!
  let size := max size (b.size / 12 + 1)
  (List.range ((b.size + size - 1) / size)).map fun i => b.extract (i * size) ((i + 1) * size)

def hex (n : Nat) : String := String.ofList (Nat.toDigits 16 n)

def respond (c : Std.Async.TCP.Socket.Client) (r : Http.Request) : Std.Async.Async Unit := do
  let n := ((r.url.splitOn "/").getLast?.bind (·.toNat?)).getD 0
  let a := answer r
  let some resp := a.response | return
  let body := resp.body.toUTF8
  -- An answer that breaks off or stalls has promised more. One that ends with
  -- its connection cannot be seen to break off.
  let chunked := n / 2 % 3 = 1
  let bare := n / 2 % 3 = 2 && a.ending != .cut
  let framing := if chunked then "Transfer-Encoding: chunked\r\n" else if bare then ""
    else s!"Content-Length: {body.size + if a.ending == .whole then 0 else 5}\r\n"
  let headers := String.join (resp.headers.map fun (k, v) => s!"{k}: {v}\r\n")
  c.send s!"HTTP/1.1 {resp.status} Answer\r\n{framing}{headers}Connection: close\r\n\r\n".toUTF8
  for p in pieces n body do
    if n % 3 = 0 then IO.sleep 1
    c.send (if chunked then s!"{hex p.size}\r\n".toUTF8 ++ p ++ "\r\n".toUTF8 else p)
  if a.ending == .whole then if chunked then c.send "0\r\n\r\n".toUTF8
  -- Until the client hangs up.
  if a.ending == .stall then let _ ← c.recv? 1

/-- Start the server on a free port; its address. It runs as long as the
process does. -/
def serve : IO String := do
  let s ← Std.Async.TCP.Socket.Server.mk
  s.bind (.v4 { addr := Std.Net.IPv4Addr.ofParts 127 0 0 1, port := 0 })
  s.listen 128
  let port := match ← s.getSockName with | .v4 a => a.port | .v6 a => a.port
  let _ ← IO.asTask (prio := .dedicated) do
    repeat
      let c ← (s.accept).block
      let _ ← IO.asTask (prio := .dedicated) <| Std.Async.Async.block do
        try
          c.noDelay
          if let some r ← readRequest c then respond c r
        catch _ => pure ()
        try c.shutdown catch _ => pure ()
  return s!"http://127.0.0.1:{port}"

/-! ## Programs -/

inductive Visit where
  /-- Send a request, a GET or an echoed POST, and read the whole answer. -/
  | fetch (n : Nat) | post (n : Nat) (body : Nat)
  /-- The same, tried again up to twice. -/
  | retry (n : Nat)
  /-- Read a stream by lines or by chunks, at most so many. -/
  | lines (n most : Nat) | chunks (n most : Nat)
  | sleep (ms : Nat)
  deriving Repr, Inhabited

/-- What each fiber does, with its time limit; and faults, in percent. -/
structure Tour where
  faults : Nat
  fibers : List (Nat × List Visit)
  deriving Repr, Inhabited

abbrev WRow := [Async, Http, Slots (Except String Unit), Clock, Random, Abort String]
abbrev WRest := [Http, Slots (Except String Unit), Clock, Random]

def Visit.run (base : String) : Visit → Pending WRow Unit
  | fetch n => do let _ ← Ele.send Http (.send { url := s!"{base}/{n}" })
  | post n b => do
    let _ ← Ele.send Http (.send { method := "POST", url := s!"{base}/echo/{n}", headers := [("x-token", s!"t{b}")],
                                   body := bodies[b % bodies.size]! })
  | retry n => do
    let _ ← Retry.retry (Schedule.fixed 1 2) Http.classify fun _ => Http.attempt { url := s!"{base}/{n}" }
  | lines n most => do
    let _ ← Http.foldLinesEnsured { url := s!"{base}/{n}" } () (fun _ _ => pure (.yield ())) most
  | chunks n most => do
    (← Http.openStream { url := s!"{base}/{n}" }).toOption.forM fun o =>
      Async.ensuring (Http.close o.stream) do
        let _ ← Http.foldOpenChunks o.stream () (fun _ _ => pure (.yield ())) most
  | sleep ms => Clock.sleep ms

def Tour.main (base : String) (t : Tour) : Pending WRow Unit := do
  for (limit, visits) in t.fibers do
    Async.fork do let _ ← Async.timeout String limit (visits.forM (·.run base))
  Async.awaitAll

def Tour.gen (fibers visits : Nat) : IO Tour := do
  let upTo (n : Nat) : IO Nat := IO.rand 0 n
  let visit : IO Visit := do
    let n ← upTo 499
    let few ← upTo 3
    let most := if (← upTo 2) = 0 then few else 1000
    match ← upTo 9 with
    | 0 | 1 => return .fetch n
    | 2 => return .post n (← upTo 7)
    | 3 => return .retry n
    | 4 | 5 | 6 => return .lines n most
    | 7 | 8 => return .chunks n most
    | _ => return .sleep (← upTo 3)
  return { faults := if (← upTo 1) = 0 then 0 else 20,
           fibers := ← (List.range fibers).mapM fun _ => return (1 + (← upTo 60), ← (List.range visits).mapM fun _ => visit) }

/-- What performs `Http`, over these streams. -/
abbrev WebHandler := Http.Streams → (o : Http.Op) → IO (Http.Ret o)

def webRules : Trace.Rules WRest :=
  .cons {} (Trace.httpRule answer) <| .cons [] Trace.varRule <| .cons {} Trace.clockRule <| .cons () Trace.randomRule .nil

def showWeb : Trace.Entry WRest → String
  | .did (.other i (.inl o) x) =>
    let err : HttpError → String := reprStr
    let what : String := match o, x with
      | .send r, (x : Except HttpError Http.Response) => s!"{r.method} {r.url} → " ++ match x with
        | .ok y => s!"{y.status} {y.body.length} characters" | .error e => err e
      | .openStream r, (x : Except HttpError Http.Opened) => s!"open {r.url} → " ++ match x with
        | .ok y => s!"{y.status}, stream {y.stream.id}" | .error e => err e
      | .next s, (x : Except HttpError (Option String)) => s!"next {s.id} → " ++ match x with
        | .ok y => reprStr y | .error e => err e
      | .read s, (x : Except HttpError (Option ByteArray)) => s!"read {s.id} → " ++ match x with
        | .ok y => reprStr (y.map (·.size)) ++ " bytes" | .error e => err e
      | .close s, _ => s!"close {s.id}"
    s!"{i}: {what}"
  | e => toString e

def Tour.check (base : String) (t : Tour) (h : WebHandler := Http.io) (transport : Http.Transport := Http.native) : IO Outcome := do
  let streams ← Http.Streams.new (some transport)
  try
    let x := t.main base |> Abort.run String
    let http ← Http.faultyIO (← IO.rand 0 1000000) { failPct := t.faults, transportPct := 50, cutPct := t.faults / 4 } (h streams)
    let (_, log) ← Runtime.runTraced (.cons http <| .cons (Var.io (← IO.mkRef [])) <| .cons Clock.io <| .cons Random.io .nil) x
    match Trace.linearize webRules x log with
    | .unknown => return Outcome.unknown
    | .refused n =>
      return .bad s!"no order explains entry {n + 1} of {log.length}:\n  {"\n  ".intercalate ((log.take (n + 1)).map showWeb)}"
    | .found tr =>
      let some s := Trace.replay webRules x tr | return .bad "what was found does not replay"
      if !s.complete then return .bad "the run stops before every fiber has ended"
      let left ← streams.openCount
      if left != 0 || !s.world.1.open_.isEmpty then
        return .bad s!"{left} streams left open, {s.world.1.open_.length} in the model"
      return .good
  finally streams.closeAll

/-! ## Broken on purpose -/

/-- The native transport with its chunks changed. -/
def tampered (f : IO ByteArray → IO ByteArray) : Http.Transport := fun r =>
  return (← Http.native r).map fun raw => { raw with readChunk := f raw.readChunk }

def brokenWeb : List (String × WebHandler × Http.Transport) := [
  ("a body that breaks off and passes for whole", Http.io, tampered fun read => try read catch _ => pure .empty),
  ("chunks decoded one by one, so a character is cut", Http.io, tampered fun read => return (Lines.decode (← read)).toUTF8),
  ("a request without its headers", Http.io, fun r => Http.native { r with headers := [] }),
  ("a stream that stays open after close", fun s => fun | .close _ => pure () | o => Http.io s o, Http.native),
  ("an answer that ignores its status", fun s => fun
    | .openStream r => do
      match ← Http.io s (.openStream r) with
      | .error (.status _ _ _) => return .error (.transport "failed")
      | x => return x
    | o => Http.io s o, Http.native)]

end EleProps
