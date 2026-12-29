import Ele

/-!
# Traffic

Requests come at random moments, one after another without memory (a Poisson process).
Lengths are random too: prompts are log-normal, answers exponential, which is how
[ServeGen](https://arxiv.org/abs/2505.09999) found answers in production to be. The
numbers come from Ele's `Random`, so a seed gives the same traffic to every plan.
-/

namespace ServeSim

open Ele

structure Request where
  /-- Microseconds. -/
  at' : Nat
  /-- Tokens in the prompt, those with keys and values in store included. -/
  prompt : Nat
  /-- How many at its start need no computing. -/
  stored : Nat := 0
  /-- Tokens to write, at least 1. -/
  answer : Nat
  deriving Inhabited, Repr

/-- A kind of traffic, by its means. -/
structure Kind where
  name : String
  prompt : Nat
  /-- Share of a prompt that is in store. -/
  stored : Float := 0
  answer : Nat
  /-- The standard deviation of a prompt length's logarithm. -/
  spread : Float := 0.5

/-- A number above 0 and at most 1. -/
def uniform : Pending [Random] Float := do
  return ((← Random.nat 1000000000) + 1).toFloat / 1e9

def exponential (mean : Float) : Pending [Random] Float := do
  return -mean * (← uniform).log

/-- Log-normal, with this mean. -/
def logNormal (mean spread : Float) : Pending [Random] Float := do
  let (u, v) := (← uniform, ← uniform)
  let z := (-2 * u.log).sqrt * (2 * 3.141592653589793 * v).cos
  return mean * (spread * z - spread * spread / 2).exp

def natOf (x : Float) (lo hi : Nat) : Nat := min hi (max lo x.round.toUInt64.toNat)

/-- `n` requests, `rate` of them a second. Prompts are at most 8 times the mean. -/
def requests (k : Kind) (rate : Float) (seed : UInt64) (n : Nat) : Array Request := Id.run do
  let mut out := Array.emptyWithCapacity n
  let mut t := 0.0
  for i in [0:n] do
    let one : Pending [Random] (Float × Float × Float) := do
      return (← exponential (1e6 / rate), ← logNormal k.prompt.toFloat k.spread, ← exponential k.answer.toFloat)
    let (gap, p, a) := (one |> Random.runSeeded (seed * 1000003 + i.toUInt64 * 7919)).run
    t := t + gap
    let prompt := natOf p 16 (8 * k.prompt)
    out := out.push { at' := t.toUInt64.toNat, prompt, answer := natOf a 1 (8 * k.answer),
                      stored := natOf (prompt.toFloat * k.stored) 0 (prompt - 1) }
  return out

end ServeSim
