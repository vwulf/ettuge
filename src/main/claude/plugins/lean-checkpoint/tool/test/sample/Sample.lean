/-!
# A sample checkpointed page

Each kind of checkpoint the review page shows: a value, a theorem, a failing
check and a `sorry`.
-/

def triangle : Nat → Nat
  | 0 => 0
  | n + 1 => triangle n + (n + 1)

/-! ## Checkpoint: Triangle numbers
The first ten values. They should be 0, 1, 3, 6, 10, … -/

#eval (List.range 10).map triangle
#guard triangle 100 = 5050

/-! ## Checkpoint: Gauss's formula
Proved for every `n`, and the proof uses only the standard axioms. -/

theorem two_mul_triangle (n : Nat) : 2 * triangle n = n * (n + 1) := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [triangle]; grind

#print axioms two_mul_triangle

/-! ## Checkpoint: A wrong expectation
This one is meant to fail. -/

#guard triangle 4 = 11

/-! ## Checkpoint: An unfinished proof -/

theorem triangle_le (n : Nat) : triangle n ≤ n * n := by
  sorry

/-! ## Notes

Not a checkpoint: this heading ends the one above. -/
#eval "outside"
