import Std.Time
import Ele

/-!
# `ele-tts --check`: the real limits and usage, from Google Cloud

Gemini's API key can generate speech but cannot read its own quota: the
responses carry no remaining-quota headers. The Cloud project behind the key
can, through two Google Cloud APIs, with the person's own `gcloud` login:

- **Cloud Quotas** (`cloudquotas.googleapis.com`) lists every quota of the
  Generative Language API with its value, per model where the quota is per
  model (`quotaInfos`, `dimensionsInfos[].details.value`).
- **Cloud Monitoring** (`monitoring.googleapis.com`) has the usage: the
  Generative Language API's own quota metrics,
  `generativelanguage.googleapis.com/quota/<quota>/usage`, summed since
  midnight Pacific (when Google's daily quotas reset).

This is opt-in and separate from the request counts `ele-tts` keeps itself:
it needs `gcloud auth login` (or application-default credentials) and the
Cloud project of the API key, from `ELE_GCP_PROJECT` or `gcloud config get
project`. The token and project go only to Google's APIs.
-/

namespace EleTts.Check
open Ele Lean

def service : String := "generativelanguage.googleapis.com"

/-! ## Small pure helpers -/

/-- Percent-encode a query value (RFC 3986 unreserved characters pass). -/
def encode (s : String) : String :=
  let hex := "0123456789ABCDEF".toList
  String.join <| s.toUTF8.toList.map fun b =>
    let c := Char.ofNat b.toNat
    if c.isAlphanum || c == '-' || c == '_' || c == '.' || c == '~' then c.toString
    else "%" ++ (String.singleton (hex[b.toNat / 16]!)) ++ (String.singleton (hex[b.toNat % 16]!))

#guard encode "a b=\"c\"/" == "a%20b%3D%22c%22%2F"

/-- The civil date of a day count since 1970-01-01 (Howard Hinnant's
`civil_from_days`). -/
def civil (days : Nat) : Nat × Nat × Nat :=
  let z := days + 719468
  let era := z / 146097
  let doe := z - era * 146097
  let yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp := (5 * doy + 2) / 153
  let d := doy - (153 * mp + 2) / 5 + 1
  let m := if mp < 10 then mp + 3 else mp - 9
  let y := yoe + era * 400 + (if m ≤ 2 then 1 else 0)
  (y, m, d)

/-- Unix milliseconds as RFC 3339 in UTC, to the second. -/
def rfc3339 (ms : Nat) : String :=
  let s := ms / 1000
  let (y, m, d) := civil (s / 86400)
  let t := s % 86400
  let two (n : Nat) := if n < 10 then s!"0{n}" else toString n
  s!"{y}-{two m}-{two d}T{two (t / 3600)}:{two (t / 60 % 60)}:{two (t % 60)}Z"

#guard rfc3339 0 == "1970-01-01T00:00:00Z"
#guard rfc3339 1797321600000 == "2026-12-15T08:00:00Z"
#guard rfc3339 951782400000 == "2000-02-29T00:00:00Z"

/-- A JSON number that Google sends as a string (int64) or a number. -/
def natOf (j : Json) : Option Nat :=
  match j with
  | .str s => s.toNat?
  | .num n => if n.exponent == 0 && n.mantissa ≥ 0 then some n.mantissa.toNat else none
  | _ => none

/-- A time series' value: the sum of its points for a DELTA metric (usage
per interval), the newest point otherwise (points come newest first). -/
def seriesValue (ts : Json) : Option Nat :=
  let pts := match (ts.getObjValD "points").getArr? with | .ok a => a.toList | .error _ => []
  let val (p : Json) : Option Nat := do
    let v := p.getObjValD "value"
    match natOf (v.getObjValD "int64Value") with
    | some n => some n
    | none => match (v.getObjValD "doubleValue") with
      | .num n => some (n.toFloat.round.toUInt64.toNat)
      | _ => none
  if (ts.getObjValAs? String "metricKind").toOption == some "DELTA" then
    some ((pts.filterMap val).foldl (· + ·) 0)
  else pts.head?.bind val

#guard seriesValue (Json.mkObj [("metricKind", "DELTA"), ("points", Json.arr #[
  Json.mkObj [("value", Json.mkObj [("int64Value", "3")])],
  Json.mkObj [("value", Json.mkObj [("int64Value", "4")])]])]) == some 7
#guard seriesValue (Json.mkObj [("metricKind", "GAUGE"), ("points", Json.arr #[
  Json.mkObj [("value", Json.mkObj [("int64Value", "37")])],
  Json.mkObj [("value", Json.mkObj [("int64Value", "30")])]])]) == some 37

/-- All the string labels of an object, as `k=v`. -/
def labels (j : Json) : List (String × String) :=
  match j with
  | .obj kvs => kvs.toList.filterMap fun (k, v) => match v with
    | .str s => some (k, s)
    | _ => none
  | _ => []

/-- One quota's value for each of its dimension sets, from a `QuotaInfo`:
`(quotaId, dimensions, value)`. -/
def quotaValues (q : Json) : List (String × List (String × String) × Nat) :=
  let id := (q.getObjValAs? String "quotaId").toOption.getD "?"
  match (q.getObjValD "dimensionsInfos").getArr? with
  | .error _ => []
  | .ok ds => ds.toList.filterMap fun d =>
    (natOf ((d.getObjValD "details").getObjValD "value")).map fun v =>
      (id, labels (d.getObjValD "dimensions"), v)

/-- Whether a set of labels is about `model` (or names no model at all). -/
def forModel (model : String) (ls : List (String × String)) : Bool :=
  match ls.find? fun (k, _) => k == "model" || k == "base_model" with
  | some (_, m) => m == model || m == s!"models/{model}"
  | none => true

#guard forModel "m" [("model", "m"), ("location", "global")]
#guard !forModel "m" [("model", "other")]
#guard forModel "m" [("location", "global")]
#guard quotaValues (Json.mkObj [("quotaId", "GenerateRequestsPerDayPerProjectPerModel"),
  ("dimensionsInfos", Json.arr #[Json.mkObj [("dimensions", Json.mkObj [("model", "m")]),
    ("details", Json.mkObj [("value", "100")])]])]) ==
  [("GenerateRequestsPerDayPerProjectPerModel", [("model", "m")], 100)]

/-! ## Talking to Google -/

/-- Run a command and give its trimmed standard output, or `none`. -/
def command (cmd : String) (args : Array String) : IO (Option String) := do
  try
    let out ← IO.Process.output { cmd, args }
    if out.exitCode != 0 then return none
    let s := out.stdout.trimAscii.toString
    return if s.isEmpty || s == "(unset)" then none else some s
  catch _ => return none

/-- GET a Google API URL as JSON. -/
def getJson (token project url : String) : IO (Except String Json) := do
  let req : Http.Request := { url, headers := [("Authorization", s!"Bearer {token}"),
    ("x-goog-user-project", project)] }
  let streams ← Http.Streams.new
  match ← Runtime.run (Exec.cons (Http.io streams) Exec.nil) (Http.attempt (es := [Async, Http]) req) with
  | some (.ok resp) => return (Json.parse resp.body)
  | some (.error e) => return .error (e.explain (debugHint := false))
  | none => return .error "no result"

/-- Every page of a list call, `items` from each. -/
partial def getAll (token project url items : String) (page : Option String := none) :
    IO (Except String (List Json)) := do
  let u := match page with
    | some p => s!"{url}{if (url.splitOn "?").length > 1 then "&" else "?"}pageToken={encode p}"
    | none => url
  match ← getJson token project u with
  | .error e => return .error e
  | .ok j =>
    let here := match (j.getObjValD items).getArr? with | .ok a => a.toList | .error _ => []
    match (j.getObjValAs? String "nextPageToken").toOption with
    | some p => if p.isEmpty then return .ok here else
      return (← getAll token project url items (some p)).map (here ++ ·)
    | none => return .ok here

/-- Midnight Pacific today, in Unix milliseconds (UTC−8 without zone data). -/
def pacificMidnight : IO Nat := do
  let now ← Std.Time.Timestamp.now
  let ms := now.toMillisecondsSinceUnixEpoch.toInt.toNat
  try
    let rules ← Std.Time.Database.defaultGetZoneRules "America/Los_Angeles"
    let dt := Std.Time.DateTime.ofTimestamp now rules
    return (Std.Time.DateTime.ofPlainDateTime ⟨dt.date.get.date, Std.Time.PlainTime.midnight⟩ rules)
      |>.toTimestamp.toMillisecondsSinceUnixEpoch.toInt.toNat
  catch _ =>
    let day := 86400000
    let off := 8 * 3600000
    return (ms + day - off) / day * day + off - day

/-- Print the model's quotas and today's usage. Returns the exit code. -/
def run (model : String) (debug : Bool) : IO UInt32 := do
  let some token ← command "gcloud" #["auth", "print-access-token"]
    | IO.eprintln "--check needs gcloud, signed in: run `gcloud auth login` first"; return 2
  let project ← match ← IO.getEnv "ELE_GCP_PROJECT" with
    | some p => pure (some p)
    | none => command "gcloud" #["config", "get", "project"]
  let some project := project
    | IO.eprintln "set ELE_GCP_PROJECT to the Cloud project of your Gemini API key (AI Studio shows it next to the key)"
      return 2
  IO.println s!"project {project}, model {model}"
  -- Limits, from Cloud Quotas.
  let quotasUrl := s!"https://cloudquotas.googleapis.com/v1/projects/{project}/locations/global/services/{service}/quotaInfos?pageSize=500"
  match ← getAll token project quotasUrl "quotaInfos" with
  | .error e =>
    IO.eprintln s!"could not read the quotas (Cloud Quotas API): {e}"
    if (e.splitOn "HTTP 403").length > 1 then
      IO.eprintln "  if the API is not enabled: gcloud services enable cloudquotas.googleapis.com"
  | .ok qs =>
    let rows := (qs.flatMap quotaValues).filter fun (_, ds, _) =>
      ds.any (fun (k, _) => k == "model" || k == "base_model") && forModel model ds
    if rows.isEmpty then IO.println "limits: none found for this model"
    else
      IO.println "limits (Cloud Quotas):"
      for (id, ds, v) in rows do
        let extra := ds.filter (fun (k, _) => k != "model" && k != "base_model")
        let dims := if extra.isEmpty then "" else
          " [" ++ ", ".intercalate (extra.map fun (k, x) => s!"{k}={x}") ++ "]"
        IO.println s!"  {id}: {v}{dims}"
    if debug then IO.println (Json.arr qs.toArray).compress
  -- Usage today, from Cloud Monitoring.
  let start ← pacificMidnight
  let now := (← Std.Time.Timestamp.now).toMillisecondsSinceUnixEpoch.toInt.toNat
  let filter := s!"metric.type = starts_with(\"{service}/quota/\") AND metric.type = ends_with(\"/usage\")"
  let tsUrl := s!"https://monitoring.googleapis.com/v3/projects/{project}/timeSeries" ++
    s!"?filter={encode filter}&interval.startTime={encode (rfc3339 start)}" ++
    s!"&interval.endTime={encode (rfc3339 now)}"
  match ← getAll token project tsUrl "timeSeries" with
  | .error e =>
    IO.eprintln s!"could not read the usage (Cloud Monitoring API): {e}"
    if (e.splitOn "HTTP 403").length > 1 then
      IO.eprintln "  if the API is not enabled: gcloud services enable monitoring.googleapis.com"
    return 1
  | .ok series =>
    let rows := series.filterMap fun ts =>
      let metric := (ts.getObjValD "metric")
      let ls := labels (metric.getObjValD "labels") ++ labels ((ts.getObjValD "resource").getObjValD "labels")
      let name := (metric.getObjValAs? String "type").toOption.getD "?"
      if forModel model ls then
        (seriesValue ts).map fun v =>
          let name := ((name.splitOn "/quota/").getLast?.getD name).replace "/usage" ""
          let shown := ls.filter fun (k, _) => k != "project_id" && k != "model" && k != "base_model"
          (name, shown, v)
      else none
    if rows.isEmpty then
      IO.println "usage since midnight Pacific: none recorded for this model (Monitoring can lag a few minutes)"
    else
      IO.println "usage since midnight Pacific (Cloud Monitoring, can lag a few minutes):"
      for (n, ls, v) in rows do
        let dims := if ls.isEmpty then "" else
          " [" ++ ", ".intercalate (ls.map fun (k, x) => s!"{k}={x}") ++ "]"
        IO.println s!"  {n}: {v}{dims}"
    if debug then IO.println (Json.arr series.toArray).compress
    return 0

end EleTts.Check
