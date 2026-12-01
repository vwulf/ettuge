import MiniLean.Compare

/-!
# The MiniLean sum formula, frozen

What `MiniLean.Prelude` is supposed to prove, stated apart from any proof. This
module imports no proofs: it declares its own `Nat`, `Eq` and definitions, which
must be identical to the prelude's, and freezes the statement with
`mini_statement`. `MiniLean.Challenge.Check` compares the two.

This is the file a reader checks against the mathematics:

* `sumTo n` is meant to be 0 + 1 + … + n: `sumTo zero = zero` and
  `sumTo (succ k) = add (sumTo k) (succ k)`, written with `Nat.rec`.
* `add` and `mul` recurse on their second argument; `two` is `succ (succ zero)`.
* The statement is 2 · S(n) = n(n + 1), with `NatEq` for `=` and no division.
-/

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
  Nat.rec.{1} (λ (k : Nat) => Nat) zero (λ (k ih : Nat) => add ih (succ k)) n

mini_def two : Nat := succ (succ zero)

mini_statement two_mul_sumTo (n : Nat) : NatEq (mul two (sumTo n)) (mul n (succ n))
