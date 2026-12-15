import Ele.Row

/-!
# Clock: time as an effect

Kyo's `Clock`, ZIO's `Clock`. Reading the time and waiting are operations,
so a program that times out, retries or measures latency runs the same under
a virtual clock in tests as under the real one.

| Operation | What it does | Kyo / ZIO |
|---|---|---|
| `Clock.now` | milliseconds on a monotonic clock | `Clock.now` / `nanoTime` |
| `Clock.sleep ms` | wait | `Async.sleep` / `ZIO.sleep` |
| `Clock.timed x` | `x`'s result with how long it took | `ZIO.timed` |
| `Clock.timeout ms x` | `some` result, or `none` past the deadline | `Async.timeout` / `ZIO.timeout` |

Two handlers:

- `Clock.runTest t x` keeps a virtual time, starting at `t`. Only `sleep`
  moves it, and by exactly what was asked, so timing laws can be proved and
  `#guard`ed. This is ZIO's `TestClock`, except that time advances by itself
  as the program sleeps, which suits a single fiber.
- `Clock.io` (in `Ele.Runtime`) reads `IO.monoMsNow` and really sleeps.

## Timeouts are cooperative, for now

`Clock.timeout ms x` sets a deadline and watches `x`'s operations: a `sleep`
that would pass the deadline sleeps only until it and gives up, and after any
other operation it gives up if the deadline has passed. So under the test
clock a timeout returns by its deadline, which is proved below
(`timeout_by_deadline`). With the real runtime, an operation that blocks (an
HTTP request) cannot be stopped part way; give the request its own limit
(`Http.Request.timeoutMs`), and `timeout` gives up as soon as it returns.
Cancelling a running fiber is the job of structured concurrency (phase 3 of
the roadmap), which will turn this into a true race.
-/

namespace Ele

inductive ClockOp where
  | now
  | sleep (ms : Nat)

abbrev Clock : Sig := { Op := ClockOp, Ret := fun | .now => Nat | .sleep _ => Unit }

namespace Clock
variable {es es' : List Sig} {α β : Type}

/-- Milliseconds on a monotonic clock. Only differences mean anything. -/
def now [Member Clock es] : Pending es Nat := send Clock .now

/-- Wait `ms` milliseconds. -/
def sleep [Member Clock es] (ms : Nat) : Pending es Unit := send Clock (.sleep ms)

/-- Run `x` and say how long it took, in milliseconds. -/
def timed [Member Clock es] (x : Pending es α) : Pending es (Nat × α) := do
  let t0 ← now
  let a ← x
  let t1 ← now
  pure (t1 - t0, a)

/-- The virtual clock: time starts at `t` and moves only when the program
sleeps. Returns the final time with the result. -/
def runTest [Remove Clock es es'] (t : Nat) (x : Pending es α) : Pending es' (Nat × α) :=
  Pending.handleS (e := Clock) (fun t a => .pure (t, a))
    (fun t o k => match o, k with
      | .now, k => k t t
      | .sleep ms, k => k (t + ms) ())
    t x

/-- Watch `x` against the deadline `deadline` (a time on the clock): see
`timeout`. -/
def within (deadline : Nat) : Pending (Clock :: es) α → Pending (Clock :: es) (Option α)
  | .pure a => .pure (some a)
  | .suspend (.inl .now) k => .suspend (.inl .now) fun t => within deadline (k t)
  | .suspend (.inl (.sleep ms)) k =>
    (now).bind fun t =>
      if t + ms ≤ deadline then (sleep ms).bind fun _ => within deadline (k ())
      else (sleep (deadline - t)).bind fun _ => .pure none
  | .suspend (.inr u) k =>
    .suspend (.inr u) fun x => (now).bind fun t =>
      if t ≤ deadline then within deadline (k x) else .pure none

/-- Run `x` with a time limit of `ms` milliseconds: `some` result if it
finishes in time, `none` if not. Cooperative (see the module notes). The
clock is at the head of the row, where `runTest` and the runtime find it. -/
def timeout (ms : Nat) (x : Pending (Clock :: es) α) : Pending (Clock :: es) (Option α) :=
  (now).bind fun t0 => within (t0 + ms) x

/-! ## Laws, under the virtual clock -/

section Laws

theorem runTest_now_bind [r : Remove Clock es es'] (t : Nat) (f : Nat → Pending es α) :
    runTest t ((now (es := es)).bind f) = runTest t (f t) :=
  Pending.handleS_send_bind (e := Clock) t .now f _ _

theorem runTest_sleep_bind [r : Remove Clock es es'] (t ms : Nat) (f : Unit → Pending es α) :
    runTest t ((sleep (es := es) ms).bind f) = runTest (t + ms) (f ()) :=
  Pending.handleS_send_bind (e := Clock) t (.sleep ms) f _ _

/-- Sleeping moves the virtual clock by exactly the time asked. -/
theorem runTest_sleep [Remove Clock es es'] (t ms : Nat) :
    runTest t (sleep (es := es) ms) = .pure (t + ms, ()) := by
  have := runTest_sleep_bind (es := es) t ms Pending.pure
  simp only [Pending.bind_pure] at this
  rw [this]; rfl

/-- `timed` measures a sleep as exactly its length. -/
theorem runTest_timed_sleep [Remove Clock es es'] (t ms : Nat) :
    runTest t (timed (es := es) (sleep ms)) = .pure (t + ms, (ms, ())) := by
  show runTest t ((now).bind fun t0 => (sleep ms).bind fun a => (now).bind fun t1 =>
    .pure (t1 - t0, a)) = _
  rw [runTest_now_bind, runTest_sleep_bind, runTest_now_bind]
  simp [runTest, Pending.handleS, Nat.add_sub_cancel_left]

/-- **A timeout returns by its deadline.** Under the virtual clock, however
`x` sleeps, and whatever its other operations answer, `within deadline x`
ends with the clock at or before `deadline`, if it started there. -/
theorem runTest_within (deadline : Nat) (x : Pending (Clock :: es) α) :
    ∀ t, t ≤ deadline →
      Pending.All (fun p => p.1 ≤ deadline) (runTest t (within deadline x)) := by
  induction x with
  | pure a => intro t ht; exact .pure ht
  | suspend u k ih =>
    intro t ht
    match u, k, ih with
    | .inl .now, k, ih =>
      exact ih t t ht
    | .inl (.sleep ms), k, ih =>
      simp only [within]
      rw [runTest_now_bind]
      by_cases h : t + ms ≤ deadline
      · simp only [h, ite_true]
        rw [runTest_sleep_bind]; exact ih () _ h
      · simp only [h, ite_false]
        rw [runTest_sleep_bind]
        exact .pure (by simp [Nat.add_sub_cancel' ht])
    | .inr u, k, ih =>
      refine .suspend fun x => ?_
      show Pending.All _ (runTest t ((now).bind fun t' => _))
      rw [runTest_now_bind]
      simp only [ht, ite_true]
      exact ih x t ht

/-- **A timeout returns by its deadline**: `timeout ms x`, started at virtual
time `t`, ends by `t + ms` on every branch. -/
theorem timeout_by_deadline (ms t : Nat) (x : Pending (Clock :: es) α) :
    Pending.All (fun p => p.1 ≤ t + ms) (runTest t (timeout ms x)) := by
  simp only [timeout]
  rw [runTest_now_bind]
  exact runTest_within _ x t (Nat.le_add_right t ms)

end Laws
end Clock
end Ele
