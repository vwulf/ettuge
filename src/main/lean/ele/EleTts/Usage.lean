import Ele

/-!
# Usage: counting requests against the provider's limits

Gemini limits each model's requests per minute and per day (and may per
hour). Pacing each lane on its own keeps to the per-minute limit only
roughly: lanes drift, retries add requests, and a run started soon after
another does not know what the last one sent. So every request first asks
`Usage.take`, which counts the requests already sent against every limit and
answers either "go" (and records the request) or how long until one may be
sent, and which limit is in the way.

- **Per minute** and **per hour** are sliding windows: never more than `max`
  requests in any window of that length (`check_admits` below).
- **Per day** is Google's calendar day, which resets at midnight Pacific
  time: the runtime passes the day's start and end.

The runtime keeps the log of sent requests in a file per model, so the
counts carry over between runs and scripts. They count only what this
machine sent: Google's own count is the final word, and its 429 is still
handled. When a 429 names a quota's size (`QuotaFailure.quotaValue`), the
handler tells `Usage.learn`, and the runtime remembers it for later runs.
-/

namespace EleTts
open Ele

/-- How a limit's window is measured. -/
inductive Window where
  /-- Requests in the last `ms` milliseconds. -/
  | sliding (ms : Nat)
  /-- Requests since the start of the calendar day. -/
  | day
  deriving Repr, BEq

/-- At most `max` requests per window. -/
structure Limit where
  /-- `per-minute`, `hourly`, `daily`: how it is shown and learned. -/
  name   : String
  max    : Nat
  window : Window
  deriving Repr, BEq

/-- When requests may be sent: the day's bounds (for `.day` limits), in the
same milliseconds as the log. -/
structure Day where
  start : Nat
  stop  : Nat
  deriving Repr, BEq

namespace Limit

/-- The logged requests that count against this limit at `now`. -/
def counted (l : Limit) (day : Day) (now : Nat) (log : List Nat) : List Nat :=
  match l.window with
  | .sliding ms => log.filter fun t => now < t + ms
  | .day => log.filter (day.start ≤ ·)

/-- How long from `now` until this limit admits one more request: `0` if it
admits one now. For a sliding window, that is when enough of the counted
requests have aged out; for a day, the day's end. -/
def waitFor (l : Limit) (day : Day) (now : Nat) (log : List Nat) : Nat :=
  let c := l.counted day now log
  if c.length < l.max then 0
  else match l.window with
    | .sliding ms =>
      -- The (length - max + 1)-th oldest must leave the window.
      let sorted := c.mergeSort (· ≤ ·)
      match sorted.drop (c.length - l.max) |>.head? with
      | some t => t + ms - now
      | none => ms
    | .day => day.stop - now

end Limit

/-- Whether a request may be sent at `now`: `none` if every limit admits it,
else the longest wait and the limit that needs it. -/
def check (limits : List Limit) (day : Day) (now : Nat) (log : List Nat) : Option (Nat × Limit) :=
  limits.foldl (init := none) fun acc l =>
    let w := l.waitFor day now log
    if w == 0 then acc
    else match acc with
      | some (w', _) => if w' ≥ w then acc else some (w, l)
      | none => some (w, l)

/-- How many more requests `l` admits today, from `now`, on `log`. -/
def remaining (l : Limit) (day : Day) (now : Nat) (log : List Nat) : Nat :=
  l.max - (l.counted day now log).length

/-! ## Examples -/

private def perMinute (n : Nat) : Limit := { name := "per-minute", max := n, window := .sliding 60000 }
private def daily (n : Nat) : Limit := { name := "daily", max := n, window := .day }
private def today : Day := { start := 0, stop := 86400000 }

-- Ten in the last minute: the eleventh waits until the oldest is a minute old.
#guard check [perMinute 10] today 60000 ((List.range 10).map (· * 1000 + 5000)) ==
  some (5000, perMinute 10)
-- Nine: go.
#guard check [perMinute 10] today 60000 ((List.range 9).map (· * 1000 + 5000)) == none
-- The daily limit, used up, waits for the day's end, even when the minute is free.
#guard check [perMinute 10, daily 3] today 80000000 [1, 2, 3] == some (6400000, daily 3)
#guard remaining (daily 100) today 5 [1, 2, 3] == 97

/-- Admitting requests one after another, each when `check` allows it, never
puts more than `max` in any window: a simulation over a burst of arrivals. -/
private def admitAll (limits : List Limit) (arrivals : List Nat) : List Nat :=
  arrivals.foldl (init := []) fun log t =>
    let rec go (fuel now : Nat) : Nat :=
      match fuel, check limits today now log with
      | 0, _ => now
      | _, none => now
      | n + 1, some (w, _) => go n (now + w)
    go 100 (max t (log.head?.getD 0)) :: log

private def worstMinute (log : List Nat) : Nat :=
  log.foldl (init := 0) fun m t => max m (log.filter (fun u => t ≤ u ∧ u < t + 60000)).length

#guard worstMinute (admitAll [perMinute 10] (List.replicate 35 0)) == 10
#guard worstMinute (admitAll [perMinute 10] ((List.range 40).map (· * 1500))) == 10

/-! ## The effect -/

inductive UsageOp where
  /-- Ask to send one request. -/
  | take
  /-- The provider says a limit has this size. -/
  | learn (name : String) (max : Nat)

/-- `take` answers `none` (go; the request is counted) or how long to wait
and the limit in the way. -/
abbrev Usage : Sig :=
  { Op := UsageOp, Ret := fun | .take => Option (Nat × Limit) | .learn _ _ => Unit }

namespace Usage
variable {es es' : List Sig} {α : Type}

def take [Member Usage es] : Pending es (Option (Nat × Limit)) := send Usage .take
def learn [Member Usage es] (name : String) (max : Nat) : Pending es Unit := send Usage (.learn name max)

/-- No limits: every request may go. For tests. -/
def unlimited [Remove Usage es es'] (x : Pending es α) : Pending es' α :=
  x.handle (e := Usage) .pure fun o k => match o with
    | .take => k none
    | .learn _ _ => k ()

/-- Answer every `take` with `answer`. For tests. -/
def runWith [Remove Usage es es'] (answer : Option (Nat × Limit)) (x : Pending es α) : Pending es' α :=
  x.handle (e := Usage) .pure fun o k => match o with
    | .take => k answer
    | .learn _ _ => k ()

end Usage
end EleTts
