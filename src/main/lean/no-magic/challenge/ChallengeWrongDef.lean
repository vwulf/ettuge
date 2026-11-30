/-! Negative control: the statement reads the same, but `sumTo` adds `k`
instead of `k + 1`, so it is 0 + 1 + … + (n − 1). The definition is part of
the statement, so `lake comparator` must reject the proofs against this. -/

namespace NoMagic

def sumTo : Nat → Nat
  | 0     => 0
  | k + 1 => sumTo k + k

theorem sumTo_eq (n : Nat) : sumTo n = n * (n + 1) / 2 := sorry

end NoMagic
