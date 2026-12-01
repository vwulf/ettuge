import MiniLean.Compare

/-! Negative control: the statement reads the same, but `sumTo` adds `k`
instead of `succ k`, so it is 0 + 0 + 1 + … + (n − 1). The definition is part
of the statement, so `#mini_compare` must reject the prelude against it. -/

mini_inductive Nat : Type where
  | zero : Nat
  | succ : Nat → Nat

mini_inductive Eq.{u} (α : Sort u) (a : α) : α → Prop where
  | refl : Eq.{u} α a a

mini_open Nat

mini_def NatEq (a b : Nat) : Prop := Eq.{1} Nat a b

mini_def add (m n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) m (λ (k ih : Nat) => succ ih) n

mini_def mul (m n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) zero (λ (k ih : Nat) => add ih m) n

mini_def sumTo (n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) zero (λ (k ih : Nat) => add ih k) n

mini_def two : Nat := succ (succ zero)

mini_statement two_mul_sumTo (n : Nat) : NatEq (mul two (sumTo n)) (mul n (succ n))
