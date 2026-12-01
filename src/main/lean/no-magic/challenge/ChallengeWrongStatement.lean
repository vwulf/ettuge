/-! Negative control: the same `sumTo`, but `sumTo_eq` claims a different
formula. `lake comparator` must reject the proofs against this statement. -/

namespace NoMagic

def sumTo : Nat → Nat
  | 0     => 0
  | k + 1 => sumTo k + (k + 1)

theorem sumTo_eq (n : Nat) : sumTo n = n * n / 2 := sorry

end NoMagic
