import Lean.Data.Json
import Ele.Http

/-!
# Explaining HTTP failures to people

An `HttpError` carries everything the server said, but "HTTP 429" and a
kilobyte of JSON are not much use at a terminal. `HttpError.summary` gives one
plain line, and `HttpError.explain` adds what the provider said and what to
do about it. The raw body stays available: `explain (debug := true)` appends
it, and the command-line tools turn that on with `ELE_DEBUG=1`.

Providers wrap their errors in much the same JSON: Google (Gemini, YouTube),
OpenAI-compatible servers and Anthropic all put a human message at
`error.message`, Google adds a `status` such as `RESOURCE_EXHAUSTED` and
typed `details`. Google's `QuotaFailure` detail says *which* quota ran out
(per minute, per day), which is the difference between waiting a minute and
waiting until tomorrow; `quotaLimits` reads it.
-/

namespace Ele
open Lean (Json)

namespace Http.Explain

/-- At most `n` characters of `s`, with `…` if it was cut. -/
def clip (n : Nat) (s : String) : String :=
  if s.length ≤ n then s else String.ofList (s.toList.take n) ++ "…"

/-- The `error` object of a provider's error body. Google sometimes sends a
one-element array around it. -/
def errorObj (body : String) : Option Json := do
  let json ← (Json.parse body).toOption
  let json := match json.getArrVal? 0 with
    | .ok first => first
    | .error _ => json
  match json.getObjVal? "error" with
  | .ok e@(.obj _) => some e
  | _ => none

/-- The human-readable message in an error body, if there is one:
`error.message` (Google, OpenAI, Anthropic), or an `error` that is a bare
string (some OpenAI-compatible servers). -/
def providerMessage (body : String) : Option String :=
  match errorObj body with
  | some e => (e.getObjValAs? String "message").toOption
  | none => do
    let json ← (Json.parse body).toOption
    (json.getObjValAs? String "error").toOption

/-- Google's machine-readable status (`RESOURCE_EXHAUSTED`, …), or the
error `type` that OpenAI and Anthropic send (`rate_limit_error`, …). -/
def providerStatus (body : String) : Option String := do
  let e ← errorObj body
  match e.getObjValAs? String "status" with
  | .ok s => some s
  | .error _ => (e.getObjValAs? String "type").toOption

/-- The typed `details` of a Google error. -/
def details (body : String) : List Json :=
  match errorObj body with
  | some e => match (e.getObjValD "details").getArr? with
    | .ok xs => xs.toList
    | .error _ => []
  | none => []

/-- The `reason` of a Google `ErrorInfo` detail, such as `API_KEY_INVALID`
or `SERVICE_DISABLED`. -/
def reason (body : String) : Option String :=
  (details body).findSome? fun d => (d.getObjValAs? String "reason").toOption

/-- How often a Google quota resets, read from its id or metric name. -/
def quotaPeriod (id : String) : String :=
  let has (s : String) := (id.splitOn s).length > 1
  if has "PerDay" || has "per_day" then "daily"
  else if has "PerHour" || has "per_hour" then "hourly"
  else if has "PerMinute" || has "per_minute" then "per-minute"
  else if has "PerSecond" || has "per_second" then "per-second"
  else "a"

/-- One quota that a Google 429 says ran out. -/
structure Quota where
  /-- `daily`, `hourly`, `per-minute`, `per-second`, or `a` if unknown. -/
  period : String
  /-- `request` or `token`. -/
  kind   : String
  limit  : Option Nat
  model  : Option String
  deriving Repr, BEq

/-- The quotas that a Google 429 says ran out (`QuotaFailure` violations). -/
def quotas (body : String) : List Quota :=
  (details body).flatMap fun d =>
    match (d.getObjValD "violations").getArr? with
    | .error _ => []
    | .ok vs => vs.toList.map fun v =>
      let id := (v.getObjValAs? String "quotaId").toOption.getD
        ((v.getObjValAs? String "quotaMetric").toOption.getD "")
      { period := quotaPeriod id
        kind := if (id.splitOn "Token").length > 1 || (id.splitOn "token").length > 1
          then "token" else "request"
        limit := (v.getObjValAs? String "quotaValue").toOption.bind String.toNat?
        model := ((v.getObjValD "quotaDimensions").getObjValAs? String "model").toOption }

/-- The quotas that a Google 429 says ran out, each as a phrase such as
`the daily request quota (100) for gemini-3.8-flash-tts`. -/
def quotaLimits (body : String) : List String :=
  (quotas body).map fun q =>
    let value := match q.limit with | some n => s!" ({n})" | none => ""
    let model := match q.model with | some m => s!" for {m}" | none => ""
    s!"the {q.period} {q.kind} quota{value}{model}"

/-- What a status code means, in a few words. -/
def statusName : Nat → String
  | 400 => "bad request"
  | 401 => "not signed in"
  | 402 => "payment required"
  | 403 => "not allowed"
  | 404 => "not found"
  | 405 => "method not allowed"
  | 408 => "request timed out"
  | 409 => "conflict"
  | 413 => "request too large"
  | 415 => "unsupported content type"
  | 422 => "request not understood"
  | 429 => "too many requests"
  | 500 => "server error"
  | 501 => "not implemented"
  | 502 => "bad gateway"
  | 503 => "service unavailable"
  | 504 => "gateway timed out"
  | 529 => "overloaded"
  | c => if c ≥ 500 then "server error" else if c ≥ 400 then "client error" else "unexpected status"

/-- A wait in words: `45 s`, `3 min`, `1 h 1 min`. -/
def waitText (ms : Nat) : String :=
  let s := (ms + 999) / 1000
  if s < 120 then s!"{s} s"
  else
    let m := (s + 59) / 60
    if m < 60 then s!"{m} min"
    else if m % 60 == 0 then s!"{m / 60} h" else s!"{m / 60} h {m % 60} min"

/-- What to do about a failure, given its status and body. -/
def hint (code : Nat) (body : String) : String :=
  let msg := (providerMessage body).getD ""
  let low := msg.toLower
  let says (s : String) := (low.splitOn s).length > 1
  let why := reason body
  match code with
  | 400 =>
    if why == some "API_KEY_INVALID" || says "api key not valid" then
      "the API key is wrong: check the key in your environment (for Gemini, GEMINI_API_KEY)"
    else "the request was rejected as malformed; the provider's message says what it did not accept"
  | 401 =>
    if says "api keys are not supported" then
      "this endpoint does not take an API key; it needs OAuth credentials, or a different endpoint"
    else if says "oauth 2 access token" || says "invalid authentication credentials" then
      "the sign-in token is missing or expired: for Google Cloud, run `gcloud auth login` and try again"
    else "the API key is missing, wrong or expired: check it in your environment"
  | 403 =>
    if why == some "SERVICE_DISABLED" || says "has not been used" || says "is disabled" then
      "the API is not enabled for this key's project: enable it in the Google Cloud console"
    else if says "location" || says "region" || says "country" then
      "the service is not offered where the request came from"
    else "the key works but may not use this resource: check the key's project, plan and permissions"
  | 404 =>
    if says "model" then
      "the model name is wrong or the model was retired (or is closed to new users): pick a current model"
    else "the URL or resource does not exist: check the endpoint and any ids in it"
  | 408 => "the server gave up waiting for the request; it is retried"
  | 413 => "the request is too big: send less (a shorter chunk, fewer tokens)"
  | 429 =>
    match quotaLimits body with
    | [] => "slow down: a rate limit or quota is used up; wait and retry, or ask for a higher quota"
    | qs =>
      let daily := qs.any fun q => (q.splitOn "daily").length > 1
      let reset := if daily then " Google's daily quotas reset at midnight Pacific time." else ""
      s!"{", ".intercalate qs} is used up.{reset}"
  | 529 => "the provider is overloaded; it is retried"
  | c =>
    if c ≥ 500 then "a problem on the provider's side, usually brief; it is retried"
    else "see the provider's message"

/-- What a transport failure (no HTTP answer at all) probably means. -/
def transportHint (message : String) : String :=
  let low := message.toLower
  let says (s : String) := (low.splitOn s).length > 1
  if says "resolve" || says "name or service" then
    "the host name could not be looked up: are you offline, or is the URL wrong?"
  else if says "refused" then
    "nothing is listening there: is the local server running, and on that port?"
  else if says "timed out" || says "timeout" then
    "no answer in time: the network or the server is slow or unreachable"
  else if says "ssl" || says "tls" || says "certificate" then
    "the secure connection failed: a proxy, or a wrong clock, can cause this"
  else if says "reset" || says "broken pipe" || says "closed" then
    "the connection dropped part way; it is usually retried"
  else "the request did not complete"

end Http.Explain

namespace HttpError
open Http.Explain

/-- One plain line: the status in words and, for a quota, which one.
`HTTP 429 (too many requests): the daily request quota (100) for … is used up`. -/
def summary : HttpError → String
  | .transport m => s!"no answer ({clip 100 m})"
  | .status code body _ =>
    let head := s!"HTTP {code} ({statusName code})"
    match code, quotaLimits body with
    | 429, q :: _ => s!"{head}: {q} is used up"
    | _, _ => head

/-- A few lines for a person: the summary, what the provider said, and what
to do. With `debug`, the raw body and headers follow; without it, a last
line says how to see them (`ELE_DEBUG=1`), unless `debugHint` is off for a
tool that does not read that variable. -/
def explain (e : HttpError) (debug : Bool := false) (debugHint : Bool := true) : String :=
  match e with
  | .transport m =>
    s!"{e.summary}\n  {transportHint m}" ++ (if debug then s!"\n  raw: {m}" else "")
  | .status code body headers =>
    let said := match providerMessage body, providerStatus body with
      | some m, some s => s!"\n  the server says: {clip 300 m} [{s}]"
      | some m, none => s!"\n  the server says: {clip 300 m}"
      | none, _ => if body.trimAscii.isEmpty then "" else s!"\n  the server says: {clip 200 body}"
    let raw := if debug then
        s!"\n  headers: {headers}\n  body: {body}"
      else if debugHint then "\n  (set ELE_DEBUG=1 for the full response)" else ""
    s!"HTTP {code} ({statusName code})" ++ said ++ s!"\n  what to do: {hint code body}" ++ raw

end HttpError

/-! ## Examples -/

private def googleQuota : String :=
  "{\"error\":{\"code\":429,\"message\":\"You exceeded your current quota.\"," ++
  "\"status\":\"RESOURCE_EXHAUSTED\",\"details\":[{\"@type\":" ++
  "\"type.googleapis.com/google.rpc.QuotaFailure\",\"violations\":[{\"quotaMetric\":" ++
  "\"generativelanguage.googleapis.com/generate_requests_per_model_per_day\",\"quotaId\":" ++
  "\"GenerateRequestsPerDayPerProjectPerModel\",\"quotaDimensions\":{\"model\":" ++
  "\"gemini-3.8-flash-tts\"},\"quotaValue\":\"100\"}]},{\"@type\":" ++
  "\"type.googleapis.com/google.rpc.RetryInfo\",\"retryDelay\":\"3641s\"}]}}"

#guard Http.Explain.quotaLimits googleQuota ==
  ["the daily request quota (100) for gemini-3.8-flash-tts"]
#guard (HttpError.status 429 googleQuota).summary ==
  "HTTP 429 (too many requests): the daily request quota (100) for gemini-3.8-flash-tts is used up"
#guard (HttpError.status 503 "").summary == "HTTP 503 (service unavailable)"
#guard Http.Explain.providerMessage googleQuota == some "You exceeded your current quota."
#guard Http.Explain.providerStatus googleQuota == some "RESOURCE_EXHAUSTED"
-- Anthropic and OpenAI shapes.
#guard Http.Explain.providerMessage
  "{\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}" == some "Overloaded"
#guard Http.Explain.providerStatus
  "{\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}" == some "overloaded_error"
#guard Http.Explain.providerMessage "{\"error\":\"model not loaded\"}" == some "model not loaded"
-- Google's array wrapper.
#guard Http.Explain.providerMessage "[{\"error\":{\"code\":404,\"message\":\"gone\"}}]" == some "gone"
#guard Http.Explain.waitText 45000 == "45 s"
#guard Http.Explain.waitText 3641000 == "1 h 1 min"
#guard Http.Explain.waitText 600000 == "10 min"
#guard (Http.Explain.hint 401 "{\"error\":{\"message\":\"API keys are not supported by this API.\"}}").startsWith
  "this endpoint does not take an API key"
#guard (Http.Explain.hint 404 "{\"error\":{\"message\":\"models/x is no longer available to new users\"}}").startsWith
  "the model name is wrong"
#guard (Http.Explain.hint 429 googleQuota).endsWith "midnight Pacific time."
#guard (HttpError.transport "Could not resolve host: example.invalid").explain.endsWith
  "are you offline, or is the URL wrong?"

end Ele
