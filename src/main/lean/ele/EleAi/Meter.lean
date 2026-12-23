import EleAi.Provider
import Ele.Meter

/-!
# Metering model calls

Ele's `Meter` and friends, applied to every call a program makes to `LLM`,
by wrapping each call where it is sent (`LLM.wrapEach`), whichever handler
answers it:

| Wrapper | What it does | State |
|---|---|---|
| `LLM.capped sem` | at most `k` calls in flight | a `Semaphore` (`Chan Unit`) |
| `LLM.rateLimited` | calls start no faster than the limiter allows | `RateLimiter` (`Var Gcra`) |
| `LLM.budgeted limit` | stop once the run has used `limit` tokens | `Var LLM.Spend` |
| `LLM.breaker cfg` | after `threshold` failures in a row, hold calls back for `cooldownMs`, then let one through to test | `Var LLM.Breaker` |

The state lives in `Var`s handled outside the scheduler (or on `IO.Ref`s on
the runtime), so every fiber shares it; updates are atomic
(`Var.updateGet`). Each wrapper answers with a value (`.error (.budget …)`,
`.error (.circuitOpen …)`) rather than failing, as `LLM.attempt` does, so a
fiber's permit is never lost.
-/

namespace EleAi

open Lean Ele

namespace LLM

variable {es c r : List Sig} {α : Type}

/-- Run `wrap` around every model call `x` makes. -/
def wrapEach (wrap : Pending (LLM :: es) (Except AiError Completion) → Pending (LLM :: es) (Except AiError Completion)) :
    Pending (LLM :: es) α → Pending (LLM :: es) α
  | .pure a => .pure a
  | .suspend (.inl (.complete req)) k => (wrap (attempt req)).bind fun r => wrapEach wrap (k r)
  | .suspend (.inr u) k => .suspend (.inr u) fun x => wrapEach wrap (k x)

/-- At most as many calls in flight as `sem` has permits. A call that is
interrupted (by `Async.timeout`, say) gives its permit back. -/
def capped [Remove Async es r] [Remove (Chan Unit) es c] (sem : Semaphore) (x : Pending (LLM :: es) α) : Pending (LLM :: es) α :=
  wrapEach (sem.withPermit ·) x

/-- Calls start no faster than the shared limiter allows. -/
def rateLimited [Remove Clock es c] [Remove RateLimiter es r] (x : Pending (LLM :: es) α) :
    Pending (LLM :: es) α :=
  wrapEach RateLimiter.limited x

/-- Tokens used so far. -/
structure Spend where
  input  : Nat := 0
  output : Nat := 0
  calls  : Nat := 0
  deriving Repr, BEq, Inhabited

def Spend.total (s : Spend) : Nat := s.input + s.output

/-- Stop once the run has used `limit` tokens (input and output): a call
made after that answers `.error (.budget spent limit)` without reaching the
model. -/
def budgeted [Remove (Var Spend) es c] (limit : Nat) (x : Pending (LLM :: es) α) : Pending (LLM :: es) α :=
  wrapEach (fun call => do
    let s ← Var.get (σ := Spend)
    if s.total ≥ limit then pure (.error (.budget s.total limit))
    else
      let r ← call
      if let .ok comp := r then
        Var.update (σ := Spend) fun s =>
          { input := s.input + comp.usage.inputTokens, output := s.output + comp.usage.outputTokens,
            calls := s.calls + 1 }
      pure r) x

/-- A circuit breaker's settings and state. -/
structure Breaker where
  /-- Failures in a row that open the circuit. -/
  threshold  : Nat := 5
  /-- How long it stays open before one trial call. -/
  cooldownMs : Nat := 30000
  failures   : Nat := 0
  /-- Closed while `now ≥ openUntil` (and failures are below the threshold). -/
  openUntil  : Nat := 0
  deriving Repr, BEq, Inhabited

/-- Hold calls back while the provider keeps failing: after `threshold`
failures in a row, calls answer `.error (.circuitOpen t)` until time `t`;
then one call goes through, and its outcome closes the circuit or opens it
again. -/
def breaker [Remove Clock es c] [Remove (Var Breaker) es r] (x : Pending (LLM :: es) α) : Pending (LLM :: es) α :=
  wrapEach (fun call => do
    let now ← Clock.now
    let b ← Var.get (σ := Breaker)
    if now < b.openUntil then pure (.error (.circuitOpen b.openUntil))
    else
      let res ← call
      let after ← Clock.now
      match res with
      | .ok _ => Var.update (σ := Breaker) fun b => { b with failures := 0 }
      | .error _ => Var.update (σ := Breaker) fun b =>
        let f := b.failures + 1
        if f ≥ b.threshold then { b with failures := f, openUntil := after + b.cooldownMs }
        else { b with failures := f }
      pure res) x

end LLM
end EleAi
