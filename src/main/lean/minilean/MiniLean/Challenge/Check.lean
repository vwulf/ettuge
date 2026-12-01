import MiniLean.Prelude
import MiniLean.Challenge.SumFormula
import MiniLean.Challenge.WrongStatement
import MiniLean.Challenge.WrongDef

/-!
# Does the prelude prove what was promised?

`MiniLean.Challenge.SumFormula` freezes the sum formula's statement and the
definitions it mentions, apart from any proof. `#mini_compare` checks that the
theorem the prelude proved states exactly that, about exactly those definitions.
The outputs are pinned, so the build fails if any verdict changes.
-/

/--
info: the solution proves the challenge
statements: two_mul_sumTo
identical in both, with everything they depend on: Eq, Eq.rec, Eq.refl, Nat, Nat.rec, Nat.succ, Nat.zero, NatEq, add, mul, sumTo, two
-/
#guard_msgs in
#mini_compare MiniLean.Challenge.SumFormula against MiniLean.Prelude

/-!
A check that never fails proves nothing, so two negative controls must be
rejected. A different statement:
-/

/--
error: the solution does not prove the challenge:
theorem 'two_mul_sumTo': the statements differ
-/
#guard_msgs in
#mini_compare MiniLean.Challenge.WrongStatement against MiniLean.Prelude

/-!
The same statement about a different `sumTo`, one that adds `k` instead of
`succ k`. Nothing in the prelude's own file would reveal this; only the
comparison with the frozen definition does.
-/

/--
error: the solution does not prove the challenge:
'sumTo' is declared differently in the solution
-/
#guard_msgs in
#mini_compare MiniLean.Challenge.WrongDef against MiniLean.Prelude
