import Ele.Chan
import Ele.Clock
import Ele.Var

/-!
# Meter: concurrency caps and rate limits

Kyo's `Meter`, ZIO's `Semaphore` and rate limiting (Effect Oriented
Programming 9.2 and 9.3). Model APIs limit both how many requests may be in
flight and how many may start per second; a wide λ-RLM MAP level hits both.

## Semaphore

A `Semaphore` is a channel holding its free permits: `withPermit` takes one
(waiting if there is none) and gives it back. Waiting is the channel's, so it
works on the pure scheduler (`Chan.run`) and on real threads (`Chan.io`) with
no new machinery. With `k` permits, at most `k` computations run inside
`withPermit` at once, and none is ever lost: `Ele.Permits` proves both for every
schedule.

## Rate limiter

`Gcra` is the generic cell rate algorithm, the token bucket written as one
number: the *theoretical arrival time* `tat` of the next request. A request
at time `t` may start at `max t (tat - tolerance)`, after which `tat` moves
on by one `interval`. With `interval = 1000 / rate` ms and
`tolerance = (burst - 1) * interval`, it allows `rate` requests a second with
bursts of up to `burst`.

The law, `admits_spaced`: any two requests started `n` apart in order are at
least `n * interval - tolerance` ms apart. So over any window of `w` ms, at
most `(w + tolerance) / interval + 1` requests start: the bucket never admits
more than its rate allows.

`RateLimiter.limited` keeps the state in a `Var` shared by every fiber,
updated atomically (`Var.updateGet`), and sleeps on the `Clock` until the
request may start.
-/

namespace Ele

/-! ## Semaphore -/

/-- A semaphore: a channel of free permits. -/
structure Semaphore where
  chan : ChanId Unit

namespace Semaphore
variable {es : List Sig} {α : Type}

/-- A semaphore with `k` permits. -/
def make [Member (Chan Unit) es] (k : Nat) : Pending es Semaphore := do
  let c ← Chan.make
  for _ in [0:k] do Chan.send c ()
  pure ⟨c⟩

/-- Run `x` holding a permit, which is given back also when the fiber is
interrupted, during `x` or just after it got the permit. `x` should not fail with an `Abort` (or the
permit is lost with the rest of the computation); answer with values, as
`LLM.attempt` and `Http.attempt` do. -/
def withPermit [Member Async es] [Member (Chan Unit) es] (s : Semaphore) (x : Pending es α) : Pending es α :=
  (Chan.recv s.chan).bind fun _ => Async.ensuring (Chan.send s.chan ()) x

end Semaphore

/-! ## Rate limiting -/

/-- The generic cell rate algorithm's state and settings, in milliseconds. -/
structure Gcra where
  /-- The time one request uses up: `1000 / rate`. -/
  interval  : Nat
  /-- How far ahead of schedule a burst may run: `(burst - 1) * interval`. -/
  tolerance : Nat := 0
  /-- The theoretical arrival time of the next request. -/
  tat       : Nat := 0
  /-- When the last admitted request may start. -/
  last      : Nat := 0
  deriving Repr, BEq, Inhabited

namespace Gcra

/-- `rate` requests a second, in bursts of up to `burst`. -/
def perSecond (rate : Nat) (burst : Nat := 1) : Gcra :=
  let interval := 1000 / max rate 1
  { interval, tolerance := (burst - 1) * interval }

/-- When a request that arrives at `now` may start, and the state after it. -/
def admit (g : Gcra) (now : Nat) : Gcra × Nat :=
  let a := max now (g.tat - g.tolerance)
  ({ g with tat := max a g.tat + g.interval, last := a }, a)

/-- The start times, numbered, of requests arriving at times `ts`, from a
theoretical arrival time `tat` and the request number `i`. -/
def admitsFrom (T τ : Nat) : Nat → Nat → List Nat → List (Nat × Nat)
  | _, _, [] => []
  | tat, i, t :: ts =>
    let a := max t (tat - τ)
    (a, i) :: admitsFrom T τ (max a tat + T) (i + 1) ts

/-- `admitsFrom` is `admit`, step by step. -/
theorem admit_fst (g : Gcra) (t : Nat) :
    (g.admit t).2 = max t (g.tat - g.tolerance) ∧
    (g.admit t).1.tat = max (max t (g.tat - g.tolerance)) g.tat + g.interval := ⟨rfl, rfl⟩

/-- Every request starts no earlier than the schedule allows: `j - i`
intervals after the current theoretical arrival time, less the tolerance. -/
theorem admitsFrom_lower (T τ : Nat) (ts : List Nat) :
    ∀ tat i, ∀ p ∈ admitsFrom T τ tat i ts, i ≤ p.2 ∧ tat + (p.2 - i) * T ≤ p.1 + τ := by
  induction ts with
  | nil => intro _ _ p hp; cases hp
  | cons t ts ih =>
    intro tat i p hp
    simp only [admitsFrom, List.mem_cons] at hp
    rcases hp with rfl | hp
    · simp only [Nat.sub_self, Nat.zero_mul, Nat.add_zero, Nat.le_refl, true_and]
      omega
    · have ⟨hi, hle⟩ := ih _ (i + 1) p hp
      refine ⟨by omega, ?_⟩
      have hsplit : (p.2 - i) * T = (p.2 - (i + 1)) * T + T := by
        rw [show p.2 - i = (p.2 - (i + 1)) + 1 by omega, Nat.succ_mul]
      rw [hsplit]
      have : tat + T ≤ max (max t (tat - τ)) tat + T := by omega
      omega

/-- **The rate law.** Requests started `n` apart in order start at least
`n * interval - tolerance` ms apart. -/
theorem admits_spaced (T τ tat i : Nat) (ts : List Nat) :
    (admitsFrom T τ tat i ts).Pairwise fun p q => p.1 + (q.2 - p.2) * T ≤ q.1 + τ := by
  induction ts generalizing tat i with
  | nil => exact .nil
  | cons t ts ih =>
    simp only [admitsFrom]
    refine List.Pairwise.cons ?_ (ih _ _)
    intro q hq
    have ⟨hi, hle⟩ := admitsFrom_lower T τ ts _ (i + 1) q hq
    have hsplit : (q.2 - i) * T = (q.2 - (i + 1)) * T + T := by
      rw [show q.2 - i = (q.2 - (i + 1)) + 1 by omega, Nat.succ_mul]
    show max t (tat - τ) + (q.2 - i) * T ≤ q.1 + τ
    rw [hsplit]
    have : max t (tat - τ) + T ≤ max (max t (tat - τ)) tat + T := by omega
    omega

#guard (admitsFrom 100 0 0 0 [0, 0, 0, 0]).map (·.1) == [0, 100, 200, 300]
-- A burst of 3 starts at once, then one per interval.
#guard (admitsFrom 100 200 0 0 [0, 0, 0, 0, 0]).map (·.1) == [0, 0, 0, 100, 200]

end Gcra

/-- A rate limiter shared by fibers: its state is a `Var Gcra`, handled
outside the scheduler (or on an `IO.Ref` on the runtime). -/
abbrev RateLimiter : Sig := Var Gcra

namespace RateLimiter
variable {es : List Sig} {α : Type}

/-- Wait until the limiter admits a request, then run `x`. -/
def limited [Member Clock es] [Member RateLimiter es] (x : Pending es α) : Pending es α := do
  let now ← Clock.now
  -- Take the slot atomically: the new state's `tat` says when it starts.
  let g ← Var.updateGet (σ := Gcra) fun g => (g.admit now).1
  if g.last > now then Clock.sleep (g.last - now)
  x

end RateLimiter
end Ele
