import Lean.Data.Json
import Ele.Emit
import Ele.Sse

/-!
# Streaming extensions for `Http`

`Http` reads a body one line (`next`) or one chunk (`read`) at a time. This
module builds the shapes real APIs stream in on top of that:

- **NDJSON** (`foldNdjson`): one JSON value per line, as Ollama, many log
  and export APIs, and some LLM providers send.
- **`Emit` streams** (`emitLines`, `emitChunks`, `emitSse`, `emitNdjson`,
  `emitPaged`): the body as a stream of values in Kyo's `Emit` style, so the
  consumer is a handler (`Emit.runForeach` to act on each value as it
  arrives, `Emit.run` to collect them in tests) and the producer does not
  know which.
- **Paged APIs** (`Paged`, `foldPaged`): JSON APIs that answer a page of
  items and a way to the next page (YouTube's `nextPageToken`, Spotify's
  `next` URL). The items stream across pages, and the next page is requested
  only when the consumer asks for more: stop early and no further request is
  made.

It also has the small pieces such APIs need: query strings (`query`,
`percentEncode`) and HTTP Basic credentials (`basicAuth`).
-/

namespace Ele

open Lean (Json)

/-- What can go wrong reading a stream of values: the request, or a value
that does not decode. -/
inductive StreamError where
  | http (e : HttpError)
  /-- `what` (a line, a page) did not decode. -/
  | decode (what : String) (message : String)
  deriving Repr

namespace Http

variable {es : List Sig} {σ β : Type}

/-! ## Query strings and credentials -/

/-- Percent-encode a string for a URL query (RFC 3986: letters, digits and
`-._~` stay as they are; every other byte becomes `%XX`). -/
def percentEncode (s : String) : String :=
  let hex := "0123456789ABCDEF".toList.toArray
  s.toUTF8.foldl (fun out b =>
    let c := Char.ofNat b.toNat
    if c.isAlphanum || c == '-' || c == '.' || c == '_' || c == '~' then out.push c
    else (out.push '%').push hex[b.toNat / 16]! |>.push hex[b.toNat % 16]!) ""

/-- A query string, `?k=v&…`, with keys and values encoded; empty without
parameters. -/
def query (params : List (String × String)) : String :=
  if params.isEmpty then ""
  else "?" ++ "&".intercalate (params.map fun (k, v) => s!"{percentEncode k}={percentEncode v}")

/-- A form body (`application/x-www-form-urlencoded`). -/
def form (params : List (String × String)) : String := (query params).drop 1 |>.toString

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

/-- An `Authorization` header with HTTP Basic credentials. -/
def basicAuth (user password : String) : String × String :=
  ("Authorization", "Basic " ++ base64 s!"{user}:{password}".toUTF8)

#guard percentEncode "ಎಲೆ leaf&x=1" == "%E0%B2%8E%E0%B2%B2%E0%B3%86%20leaf%26x%3D1"
#guard query [("part", "snippet"), ("q", "a b")] == "?part=snippet&q=a%20b"
#guard query [] == ""
#guard form [("grant_type", "client_credentials")] == "grant_type=client_credentials"
#guard basicAuth "Aladdin" "open sesame" == ("Authorization", "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")

/-! ## NDJSON -/

/-- Open a request and fold its body as NDJSON, one JSON value per line, as
the values arrive. Blank lines are skipped; a line that is not JSON stops
the stream with `decode`. -/
def foldNdjson [Member Http es] (req : Request) (init : σ)
    (step : σ → Json → Pending es (ForInStep σ)) (fuel : Nat := 1000000) :
    Pending es (Except StreamError σ) := do
  let r ← foldLines req (Except.ok init : Except StreamError σ) (fun acc line =>
    match acc with
    | .error e => pure (.done (.error e))
    | .ok acc =>
      if line.trimAscii.isEmpty then pure (.yield (.ok acc))
      else match Json.parse line with
        | .error msg => pure (.done (.error (.decode line msg)))
        | .ok j => do
          match ← step acc j with
          | .yield a => pure (.yield (.ok a))
          | .done a => pure (.done (.ok a))) fuel
  pure (match r with
    | .error e => .error (.http e)
    | .ok r => r)

/-! ## Bodies as `Emit` streams -/

/-- Emit each line of the body as it arrives. -/
def emitLines [Member Http es] [Member (Emit String) es] (req : Request) (fuel : Nat := 1000000) :
    Pending es (Except HttpError Unit) :=
  foldLines req () (fun _ l => do Emit.emit l; pure (.yield ())) fuel

/-- Emit each chunk of the body as it arrives. -/
def emitChunks [Member Http es] [Member (Emit ByteArray) es] (req : Request) (fuel : Nat := 1000000) :
    Pending es (Except HttpError Unit) :=
  foldChunks req () (fun _ c => do Emit.emit c; pure (.yield ())) fuel

/-- Emit each Server-Sent Event as it arrives. -/
def emitSse [Member Http es] [Member (Emit Sse.Event) es] (req : Request) (fuel : Nat := 1000000) :
    Pending es (Except HttpError Unit) :=
  foldSse req () (fun _ ev => do Emit.emit ev; pure (.yield ())) fuel

/-- Emit each NDJSON value as it arrives. -/
def emitNdjson [Member Http es] [Member (Emit Json) es] (req : Request) (fuel : Nat := 1000000) :
    Pending es (Except StreamError Unit) :=
  foldNdjson req () (fun _ j => do Emit.emit j; pure (.yield ())) fuel

/-! ## Paged APIs -/

/-- A paged API: the request for the first page, and how to read a page:
its items, and the request for the next page if there is one. -/
structure Paged (β : Type) where
  first : Request
  page  : Response → Except String (List β × Option Request)

/-- Fold the items of a paged API, page by page. A page is requested only
when the items before it have all been folded and `step` has not answered
`.done`, so stopping early makes no further request. At most `maxPages`
pages are read. -/
def foldPaged [Member Http es] (p : Paged β) (init : σ)
    (step : σ → β → Pending es (ForInStep σ)) (maxPages : Nat := 1000) :
    Pending es (Except StreamError σ) :=
  let rec items : List β → σ → Pending es (ForInStep σ)
    | [], acc => pure (.yield acc)
    | b :: bs, acc => do
      match ← step acc b with
      | .done a => pure (.done a)
      | .yield a => items bs a
  let rec go : Nat → Request → σ → Pending es (Except StreamError σ)
    | 0, _, acc => pure (.ok acc)
    | n + 1, req, acc => do
      match ← attempt req with
      | .error e => pure (.error (.http e))
      | .ok resp =>
        match p.page resp with
        | .error msg => pure (.error (.decode req.url msg))
        | .ok (bs, next) =>
          match ← items bs acc with
          | .done a => pure (.ok a)
          | .yield a =>
            match next with
            | none => pure (.ok a)
            | some req' => go n req' a
  go maxPages p.first init

/-- Emit the items of a paged API, page by page, up to `limit` items. -/
def emitPaged [Member Http es] [Member (Emit β) es] (p : Paged β) (limit : Nat := 1000000)
    (maxPages : Nat := 1000) : Pending es (Except StreamError Unit) := do
  let r ← foldPaged p limit (fun left b =>
    if left == 0 then pure (.done 0)
    else do Emit.emit b; pure (if left == 1 then .done 0 else .yield (left - 1))) maxPages
  pure (r.map fun _ => ())

end Http

/-! ## Checks, with no network -/

namespace HttpStream.Checks
open Http

/-- A paged API of numbers over three pages, `/p?page=0`, 1, 2. -/
private def numbers : Paged Nat where
  first := { url := "/p?page=0" }
  page resp := do
    let j ← Json.parse resp.body
    let items ← j.getObjValAs? (List Nat) "items"
    let next := (j.getObjValAs? Nat "next").toOption.map fun n => { url := s!"/p?page={n}" }
    pure (items, next)

private def server (req : Request) : Except HttpError Response :=
  match req.url with
  | "/p?page=0" => .ok { status := 200, body := "{\"items\": [1, 2], \"next\": 1}" }
  | "/p?page=1" => .ok { status := 200, body := "{\"items\": [3, 4], \"next\": 2}" }
  | "/p?page=2" => .ok { status := 200, body := "{\"items\": [5]}" }
  | "/nd" => .ok { status := 200, body := "{\"n\": 1}\n\n{\"n\": 2}\r\n" }
  | "/bad" => .ok { status := 200, body := "{\"n\": 1}\nnot json\n{\"n\": 3}\n" }
  | "/sse" => .ok { status := 200, body := "data: a\n\nevent: e\ndata: b\n\n" }
  | _ => .ok { status := 404, body := "no" }

/-- Answer requests with `server`, counting them. -/
private def counted {α : Type} (x : Pending [Http, Emit Nat] α) : List Nat × α × Nat :=
  let r := x
    |> Pending.handleS (e := Http) (es' := [Emit Nat]) (fun n a => .pure (a, n)) (fun n o k => match o with
      | .send req => k (n + 1) (check (server req))
      | .openStream _ => k n (.error (.transport "not here"))
      | .next _ => k n (.ok none)
      | .read _ => k n (.ok none)
      | .close _ => k n ()) 0
    |> Emit.run |> Pending.run
  (r.1, r.2.1, r.2.2)

-- All five numbers, over three requests.
#guard let (xs, r, n) := counted (emitPaged numbers); xs == [1, 2, 3, 4, 5] && r matches .ok () && n == 3
-- Stopping after three items reads two pages and never asks for the third.
#guard let (xs, _, n) := counted (emitPaged numbers 3); xs == [1, 2, 3] && n == 2
#guard let (xs, _, n) := counted (emitPaged numbers 2); xs == [1, 2] && n == 1

#guard (Http.foldNdjson (es := [Http]) { url := "/nd" } [] (fun acc j => pure (.yield (acc ++ [j.compress])))
  |> runWith server |> Pending.run) matches .ok ["{\"n\":1}", "{\"n\":2}"]
#guard (Http.foldNdjson (es := [Http]) { url := "/bad" } 0 (fun n _ => pure (.yield (n + 1)))
  |> runWith server |> Pending.run) matches .error (.decode "not json" _)
#guard ((Http.emitSse (es := [Http, Emit Sse.Event]) { url := "/sse" }) |> runWith server
  |> Emit.run (ω := Sse.Event) |> Pending.run).1 == ([{ data := "a" }, { event := "e", data := "b" }] : List Sse.Event)
#guard ((Http.emitChunks (es := [Http, Emit ByteArray]) { url := "/nd" }) |> runWith server
  |> Emit.run (ω := ByteArray) |> Pending.run).1.length == 3

end HttpStream.Checks

end Ele
