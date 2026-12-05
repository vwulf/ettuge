import NoMagic
import NoMagicCompile.Math

/-!
# Stage 1 — Surface syntax

What a person writes and reads: `NoMagic.sumTo` and `NoMagic.two_mul_sumTo`
(see `NoMagic.SumFormula`). Notation (`*`, `+`, numerals) is on, implicit
arguments are hidden, and the proof is a tactic script.

The output under each command is Lean's own. The same outputs are pinned in
`NoMagicCompile.Checks`, so the project does not build if they ever change.
-/

open NoMagic

/-!
The function, as written in `NoMagic/SumFormula.lean` (`#source` prints the
declaration's own text):
-/

#source sumTo

/-!
And as mathematics. `#math` prints a definition as its defining equations, and a
theorem as its statement, generated from the declaration itself:
-/

#math sumTo

/-!
Read with ∑ for `sumTo`, the two equations are the two lines of the definition:
the empty sum is 0, and each step adds the next number. Then the two theorems
about it, each as written and as mathematics:
-/

#source two_mul_sumTo


#math two_mul_sumTo

#source sumTo_eq

#math sumTo_eq

/-!
The floor brackets in the second are not decoration. `/` on `Nat` rounds down,
and the display says so; a plain fraction would claim the real-number formula.
Here the two agree, because n(n + 1) is always even, which is why the first
theorem, with no division at all, is the one to trust (No Magic §6).

Then as Lean:
-/

#check @sumTo
#check two_mul_sumTo
#check sumTo_eq
