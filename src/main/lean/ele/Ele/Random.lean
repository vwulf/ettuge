import Ele.Row

/-!
# Random: randomness as an effect

Kyo's `Random`, ZIO's `Random`. Retries add jitter, λ-RLM may sample, and
evals draw several samples per task; with randomness as an effect, all of it
is reproducible in tests.

Two handlers:

- `Random.runSeeded seed x` draws from SplitMix64 started at `seed`: the
  same seed gives the same numbers, so a test can `#guard` them. This is
  ZIO's `TestRandom` with a fixed seed.
- `Random.io` (in `Ele.Runtime`) draws from Lean's global generator.
-/

namespace Ele

inductive RandomOp where
  /-- A number in `[0, bound)`; `0` when `bound` is `0`. -/
  | nat (bound : Nat)

abbrev Random : Sig := { Op := RandomOp, Ret := fun _ => Nat }

namespace Random
variable {es es' : List Sig} {α : Type}

/-- A number in `[0, bound)` (`0` when `bound` is `0`). -/
def nat [Member Random es] (bound : Nat) : Pending es Nat := send Random (.nat bound)

/-- A number in `[lo, hi]`. -/
def between [Member Random es] (lo hi : Nat) : Pending es Nat :=
  (nat (hi + 1 - lo)).bind fun n => .pure (lo + n)

/-- One step of SplitMix64: the next state and the number it gives. -/
def splitMix (s : UInt64) : UInt64 × UInt64 :=
  let s := s + 0x9E3779B97F4A7C15
  let z := (s ^^^ (s >>> 30)) * 0xBF58476D1CE4E5B9
  let z := (z ^^^ (z >>> 27)) * 0x94D049BB133111EB
  (s, z ^^^ (z >>> 31))

/-- Draw from SplitMix64 started at `seed`. -/
def runSeeded [Remove Random es es'] (seed : UInt64) (x : Pending es α) : Pending es' α :=
  Pending.handleS (e := Random) (fun _ a => .pure a)
    (fun s o k => match o with
      | .nat bound =>
        let (s', z) := splitMix s
        k s' (if bound = 0 then 0 else z.toNat % bound))
    seed x

/-- Law: a draw is below its bound, whatever the seed. -/
theorem nat_lt (s : UInt64) (bound : Nat) (h : 0 < bound) :
    (if bound = 0 then 0 else (splitMix s).2.toNat % bound) < bound := by
  simp [Nat.pos_iff_ne_zero.mp h, Nat.mod_lt _ h]

end Random
end Ele
