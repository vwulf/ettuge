import Ele.Clock
import Ele.Random
import Ele.Abort

/-!
# Schedule and Retry

Kyo's `Schedule` and `Retry`, ZIO's `Schedule` and `retry`. A `Schedule`
says how many times to retry and how long to wait before each retry. `Retry`
runs an attempt, asks a classifier whether a failure is worth retrying, waits
as the schedule says (or as long as the server asked, if longer), and tries
again.

## Schedules

A schedule is data: a limit on retries, the wait before retry `n` (counting
from 0), and a jitter in percent. Every schedule has a limit, because
`Pending` is finite: a retry loop that could run forever is not a value.

| Schedule | Waits | Retries |
|---|---|---|
| `Schedule.fixed ms n` | `ms` each time | `n` |
| `Schedule.exponential ms n` | `ms`, `2ms`, `4ms`, … | `n` |
| `s.capped max` | at most `max` | as `s` |
| `s.upTo n` | as `s` | at most `n` |
| `s.jittered pct` | ± `pct` percent, drawn from `Random` | as `s` |
| `s.both t` | the longer wait | while both go on |
| `s.either t` | the shorter wait | while either goes on |

`both` and `either` are associative (proved below), so long chains need no
brackets.

## The classifier

A failure is `stop` (permanent: a 400, a bad key), `retry` (transient: a
dropped connection, a 5xx), or `retryAfter ms` (the server said how long to
wait, as a 429's `Retry-After` does). With `retryAfter`, the wait is the
longer of the schedule's and the server's.

## Laws

- `retry_attempts`: `retry` never makes more than `limit + 1` attempts. It
  numbers its attempts from 0, and never asks for one numbered above
  `limit`, so two attempt functions that agree up to `limit` give the same
  program.
- `both_assoc`, `either_assoc`: composition is associative.
-/

namespace Ele

structure Schedule where
  /-- At most this many retries after the first attempt. -/
  limit  : Nat
  /-- The wait before retry `n`, counting from 0, in milliseconds. -/
  delay  : Nat → Nat
  /-- Spread each wait by up to this many percent either way. -/
  jitter : Nat := 0

namespace Schedule

/-- Retry `n` times, without waiting. -/
def recurs (n : Nat) : Schedule := { limit := n, delay := fun _ => 0 }

/-- Retry `n` times, waiting `ms` each time. -/
def fixed (ms n : Nat) : Schedule := { limit := n, delay := fun _ => ms }

/-- Retry `n` times, waiting `ms`, then twice as long each time. -/
def exponential (ms n : Nat) (factor : Nat := 2) : Schedule :=
  { limit := n, delay := fun i => ms * factor ^ i }

/-- Never wait longer than `max`. -/
def capped (s : Schedule) (max : Nat) : Schedule := { s with delay := fun i => min (s.delay i) max }

/-- Retry at most `n` times. -/
def upTo (s : Schedule) (n : Nat) : Schedule := { s with limit := min s.limit n }

/-- Spread waits by up to `pct` percent either way, so clients that failed
together do not retry together. -/
def jittered (s : Schedule) (pct : Nat) : Schedule := { s with jitter := pct }

/-- Go on while both go on, waiting the longer of the two. -/
def both (s t : Schedule) : Schedule :=
  { limit := min s.limit t.limit, delay := fun i => max (s.delay i) (t.delay i),
    jitter := max s.jitter t.jitter }

/-- Go on while either goes on, waiting the shorter of the two while both
go on, and the one still going after that. -/
def either (s t : Schedule) : Schedule :=
  { limit := max s.limit t.limit,
    delay := fun i =>
      if i < s.limit then (if i < t.limit then min (s.delay i) (t.delay i) else s.delay i)
      else t.delay i,
    jitter := max s.jitter t.jitter }

/-- The waits a schedule gives, before jitter. -/
def delays (s : Schedule) : List Nat := (List.range s.limit).map s.delay

theorem both_assoc (s t u : Schedule) : (s.both t).both u = s.both (t.both u) := by
  simp only [both, Nat.min_assoc, Nat.max_assoc]

theorem either_assoc (s t u : Schedule) : (s.either t).either u = s.either (t.either u) := by
  simp only [either, Nat.max_assoc, Schedule.mk.injEq, and_true, true_and]
  funext i
  by_cases hs : i < s.limit <;> by_cases ht : i < t.limit <;> by_cases hu : i < u.limit <;>
    simp [hs, ht, hu, Std.lt_max_iff, Nat.min_assoc]

theorem both_comm (s t : Schedule) : s.both t = t.both s := by
  simp only [both, Nat.min_comm, Nat.max_comm]

end Schedule

/-- What to do about a failure. -/
inductive Retry.Decision where
  /-- Permanent: give up. -/
  | stop
  /-- Transient: retry as the schedule says. -/
  | retry
  /-- Transient, and the server asked to wait at least `ms`. -/
  | retryAfter (ms : Nat)
  deriving Repr, BEq, Inhabited

namespace Retry
variable {es es' : List Sig} {ε α : Type}

/-- The wait before retry `n`: the schedule's, spread by its jitter. -/
def wait [Member Random es] (s : Schedule) (n : Nat) : Pending es Nat :=
  let d := s.delay n
  if s.jitter = 0 || d = 0 then .pure d
  else
    let spread := d * s.jitter / 100
    (Random.nat (2 * spread + 1)).bind fun r => .pure (d - spread + r)

/-- Attempts `n`, `n + 1`, … with `fuel` retries left. -/
def go [Member Clock es] [Member Random es] (s : Schedule) (classify : ε → Decision)
    (onRetry : Nat → ε → Nat → Pending es Unit) (attempt : Nat → Pending es (Except ε α)) :
    Nat → Nat → Pending es (Except ε α)
  | 0, n => attempt n
  | fuel + 1, n => (attempt n).bind fun
    | .ok a => .pure (.ok a)
    | .error e =>
      let after := match classify e with | .retryAfter ms => some ms | .retry => some 0 | .stop => none
      match after with
      | none => .pure (.error e)
      | some floor => (wait s n).bind fun w =>
        let w := max w floor
        (onRetry n e w).bind fun _ => (Clock.sleep w).bind fun _ => go s classify onRetry attempt fuel (n + 1)

/-- Run `attempt`, retrying failures that `classify` says are transient, as
`s` says. `attempt n` is attempt number `n`, from 0; `onRetry n e w` runs
before retry `n`, with the failure and the wait (to log it). -/
def retry [Member Clock es] [Member Random es] (s : Schedule) (classify : ε → Decision)
    (attempt : Nat → Pending es (Except ε α))
    (onRetry : Nat → ε → Nat → Pending es Unit := fun _ _ _ => .pure ()) :
    Pending es (Except ε α) :=
  go s classify onRetry attempt s.limit 0

/-- `retry` for a computation that raises `Abort ε`. -/
def retryAbort (ε : Type) [Member Clock es] [Member Random es] [Remove (Abort ε) es es']
    (s : Schedule) (classify : ε → Decision) (x : Pending es α)
    (onRetry : Nat → ε → Nat → Pending es Unit := fun _ _ _ => .pure ()) : Pending es α :=
  (retry s classify (fun _ => Pending.weaken (e := Abort ε) (Abort.run ε x)) onRetry).bind Abort.get

/-! ## Laws -/

theorem go_congr [Member Clock es] [Member Random es] (s : Schedule) (classify : ε → Decision)
    (onRetry : Nat → ε → Nat → Pending es Unit) (a b : Nat → Pending es (Except ε α)) :
    ∀ fuel n, (∀ i, n ≤ i → i ≤ n + fuel → a i = b i) →
      go s classify onRetry a fuel n = go s classify onRetry b fuel n := by
  intro fuel
  induction fuel with
  | zero => intro n h; exact h n (Nat.le_refl n) (Nat.le_refl n)
  | succ f ih =>
    intro n h
    simp only [go]
    rw [h n (Nat.le_refl n) (Nat.le_add_right n _)]
    congr 1; funext r
    rcases r with e | x
    · simp only
      split
      · rfl
      · congr 1; funext w; congr 1; funext _; congr 1; funext _
        exact ih (n + 1) fun i h1 h2 => h i (Nat.le_of_succ_le h1) (by omega)
    · rfl

/-- **Retries never exceed the schedule's limit.** Attempts are numbered from
0, and `retry` never asks for one above `s.limit`: whatever an attempt
function does past that number makes no difference. So at most
`s.limit + 1` attempts are made. -/
theorem retry_attempts [Member Clock es] [Member Random es] (s : Schedule)
    (classify : ε → Decision) (onRetry : Nat → ε → Nat → Pending es Unit)
    (a b : Nat → Pending es (Except ε α)) (h : ∀ i, i ≤ s.limit → a i = b i) :
    retry s classify a onRetry = retry s classify b onRetry :=
  go_congr s classify onRetry a b s.limit 0 fun i _ hi => h i (by omega)

/-- A permanent failure is not retried. -/
theorem retry_stop [Member Clock es] [Member Random es] (s : Schedule)
    (classify : ε → Decision) (onRetry : Nat → ε → Nat → Pending es Unit) (e : ε)
    (h : classify e = .stop) (rest : Nat → Pending es (Except ε α)) :
    retry s classify (fun n => if n = 0 then .pure (.error e) else rest n) onRetry = .pure (.error e) := by
  unfold retry
  cases s.limit with
  | zero => rfl
  | succ f => simp [go, h]

end Retry
end Ele
