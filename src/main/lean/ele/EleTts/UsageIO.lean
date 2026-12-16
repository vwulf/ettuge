import Std.Time
import EleTts.Usage

/-!
# Usage on the runtime: request counts kept on disk

`UsageIO.make dir model limits` gives a handler for `Usage` that keeps the
times of sent requests (Unix milliseconds) in `dir/<model>.requests`, one per
line, so every run with that model shares one count. Limits learned from a
429 (`Usage.learn`) are kept in `dir/<model>.limits` and used by later runs
for any limit not set by the environment. The calendar day is Google's:
midnight to midnight Pacific time.
-/

namespace EleTts.UsageIO
open Ele EleTts

/-- Now, in Unix milliseconds. -/
def nowMs : IO Nat := do
  let t ← Std.Time.Timestamp.now
  return t.toMillisecondsSinceUnixEpoch.toInt.toNat

/-- The Pacific calendar day around `ms`. Without time zone data, Pacific
standard time (UTC−8) is assumed. -/
def pacificDay (ms : Nat) : IO Day := do
  try
    let rules ← Std.Time.Database.defaultGetZoneRules "America/Los_Angeles"
    let ts := Std.Time.Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)
    let dt := Std.Time.DateTime.ofTimestamp ts rules
    let date := dt.date.get.date
    let at_ (d : Std.Time.PlainDate) : Nat :=
      (Std.Time.DateTime.ofPlainDateTime ⟨d, Std.Time.PlainTime.midnight⟩ rules).toTimestamp
        |>.toMillisecondsSinceUnixEpoch.toInt.toNat
    return { start := at_ date, stop := at_ (date.addDays 1) }
  catch _ =>
    let dayMs := 86400000
    let off := 8 * 3600000
    let start := (ms + dayMs - off) / dayMs * dayMs + off - dayMs
    return { start, stop := start + dayMs }

/-- A limit by name: `per-minute` and `hourly` are sliding windows with a
second's margin (Google's clock and ours differ a little), `daily` is the
Pacific day. -/
def limitOf (name : String) (max : Nat) : Option Limit :=
  match name with
  | "per-minute" => some { name, max, window := .sliding 61000 }
  | "hourly" => some { name, max, window := .sliding 3601000 }
  | "daily" => some { name, max, window := .day }
  | _ => none

/-- Read `name=max` lines. -/
def readLimits (path : System.FilePath) : IO (List (String × Nat)) := do
  if !(← path.pathExists) then return []
  return (← IO.FS.readFile path).splitOn "\n" |>.filterMap fun line =>
    match line.splitOn "=" with
    | [k, v] => v.trimAscii.toString.toNat?.map (k.trimAscii.toString, ·)
    | _ => none

structure State where
  dir     : System.FilePath
  model   : String
  /-- Limits set by the environment: never replaced by learned ones. -/
  fixed   : List String
  limits  : IO.Ref (List Limit)
  log     : IO.Ref (List Nat)

def logPath (s : State) : System.FilePath := s.dir / s!"{s.model}.requests"
def limitsPath (s : State) : System.FilePath := s.dir / s!"{s.model}.limits"

/-- Load the counts for `model` from `dir`. `env` holds the limits the
environment sets; learned limits fill in the rest. Requests older than a day
and an hour are dropped from the file. -/
def load (dir : System.FilePath) (model : String) (env : List (String × Nat)) : IO State := do
  IO.FS.createDirAll dir
  let limits ← IO.mkRef ([] : List Limit)
  let log ← IO.mkRef ([] : List Nat)
  let s : State := { dir, model, fixed := env.map Prod.fst, limits, log }
  let learned ← readLimits (limitsPath s)
  let named := env ++ learned.filter fun (k, _) => !env.any (·.1 == k)
  s.limits.set (named.filterMap fun (k, v) => limitOf k v)
  let now ← nowMs
  let path := logPath s
  let text ← if ← path.pathExists then IO.FS.readFile path else pure ""
  let times := (text.splitOn "\n").filterMap (·.trimAscii.toString.toNat?)
  let kept := times.filter (· + 90000000 > now)
  IO.FS.writeFile path (String.join (kept.map (s!"{·}\n")))
  s.log.set kept.reverse
  return s

/-- The handler. -/
def handler (s : State) : (o : Usage.Op) → IO (Usage.Ret o)
  | .take => do
    let now ← nowMs
    let day ← pacificDay now
    let limits ← s.limits.get
    let r ← s.log.modifyGet fun log =>
      match check limits day now log with
      | none => (none, now :: log)
      | some w => (some w, log)
    if r.isNone then
      let h ← IO.FS.Handle.mk (logPath s) .append
      h.putStrLn (toString now)
    return r
  | .learn name max => do
    if s.fixed.contains name then return
    let some l := limitOf name max | return
    let changed ← s.limits.modifyGet fun ls =>
      if ls.any (· == l) then (false, ls) else (true, l :: ls.filter (·.name != name))
    if changed then
      -- Only learned limits go in the file, never the environment's.
      let learned := (← readLimits (limitsPath s)).filter (·.1 != name) ++ [(name, max)]
      IO.FS.writeFile (limitsPath s) (String.join (learned.map fun (k, v) => s!"{k}={v}\n"))

/-- One line on where the counts stand: requests today and, for each limit,
how many are left. -/
def status (s : State) : IO String := do
  let now ← nowMs
  let day ← pacificDay now
  let log ← s.log.get
  let today := (log.filter (day.start ≤ ·)).length
  let parts := (← s.limits.get).map fun l =>
    s!"{remaining l day now log} of {l.max} {l.name} left"
  let known := if (← s.limits.get).any (·.name == "daily") then ""
    else "; daily limit not known yet (set ELE_TTS_RPD, or it is learned from Google's first daily 429)"
  return s!"{s.model}: {today} request{if today == 1 then "" else "s"} sent today (Pacific, this machine's count); " ++
    ", ".intercalate parts ++ known

end EleTts.UsageIO
