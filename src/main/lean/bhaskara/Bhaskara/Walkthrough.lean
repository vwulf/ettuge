import Bhaskara
import Bhaskara.Math

/-!
# Read the Verse, Almost: Bhāskara's zero, compiled

This is the companion to the article *Read the verse, almost: A surreal take
on Bhāskara's 0/0* (<https://vwulf.github.io/ettuge/FP/bhaskara-read-the-verse>).
It follows the article in order: the rule, the theorem that proves it, and
Lean's own output. This page is generated from a file that CI builds, so it
cannot drift from the proofs.

Each main theorem is shown twice: first as mathematics, printed from the
declaration itself by `#math` (using Kyle Miller's LeanTeX), then as Lean.

The reading is a reconstruction, not a claim about what Bhāskara meant: zero
added, subtracted or raised to a power is plain `0`; zero as a multiplier or a
divisor is a positive infinitesimal `ε`, which is `1/ω` in the surreal numbers.
Every theorem assumes only an ordered field with such an `ε`, so it holds in
the surreals, in Mathlib's hyperreals, and in every other such field.
-/

namespace Bhaskara.Walkthrough

open Bhaskara

/-!
## §2. The rules

*Līlāvatī* 46: "a number multiplied by zero is a *khaguṇa*, and is to be
kept in mind for the rest of the operation." As `a · ε` it is not zero, but it
is smaller than every positive rational:
-/

#math khaguna_infinitesimal
#check @khaguna_infinitesimal

/-!
"A number divided by zero is a *khahara*." As `a / ε` it is larger than every
rational:
-/

#math khahara_infinite

/-!
*Līlāvatī* 47: "if zero is the multiplier and zero the divisor, the number is
unchanged." This one holds exactly:
-/

#math khaguna_div

/-!
*Bījagaṇita* 2.20: the khahara is not changed when finite quantities enter or
leave it. Read literally, it is false:
-/

#math khahara_add_ne

/-!
Read as "to leading order" (the ratio is `1` plus an infinitesimal), it is
true. This is the one relaxation the reading needs:
-/

#math khahara_add

/-!
And here is where the reading strains. The verse says the square of zero is
zero. The square of the kept zero is not the kept zero:
-/

#math ε_sq_ne

/-!
## §3. *Līlāvatī* 48: exact

"A number multiplied by zero, its half added, multiplied by three, divided by
zero, gives sixty-three. What is it?" In the reading, the zeros cancel and the
answer is Bhāskara's:
-/

#math lilavati_eq
#math lilavati_63

/-!
To watch the cancellation, here is the same calculation in `ℚ` with `ε` a
small rational instead of an infinitesimal. The answer does not depend on `ε`:
-/

/-- `lilavati`, with a rational `e` standing in for `ε`. -/
def lilavatiQ (e x : ℚ) : ℚ := ((x * e + x * e / 2) * 3) / e

#eval [lilavatiQ (1/10) 14, lilavatiQ (1/1000) 14, lilavatiQ (1/10^9) 14]

/-!
## §4. *Bījagaṇita* §136: two, or five?

"A number, its half added, multiplied by zero, squared, twice its root added,
divided by zero, gives fifteen." In the reading:
-/

#math bija136_eq

/-!
Bhāskara's answer, two, does not solve it:
-/

#math bija136_two

/-!
With `ε` a small rational, the value at two tends to six, not fifteen:
-/

/-- `bija136`, with a rational `e` standing in for `ε`. -/
def bija136Q (e x : ℚ) : ℚ := (((x + x / 2) * e) ^ 2 + 2 * ((x + x / 2) * e)) / e

#eval [bija136Q (1/10) 2, bija136Q (1/1000) 2, bija136Q (1/10^9) 2]

/-!
Every nonnegative solution is five, up to an infinitesimal:
-/

#math bija136_near_five
#eval [bija136Q (1/10) 5, bija136Q (1/1000) 5, bija136Q (1/10^9) 5]

/-!
Bhāskara gets two because he squares the kept zero and gets the same zero
back, so the zeros cancel and leave `(9/4) x² + 3x = 15`:
-/

#math bhaskara136
#eval (9/4 : ℚ) * 2 ^ 2 + 3 * 2

/-!
## §5. *Bījagaṇita* §135: no rational answer at all

"A number divided by zero, the number added, nine taken away, squared, its
root added, multiplied by zero, gives ninety." In the reading:
-/

#math bija135_eq
#math bija135_nine
#math bija135_none

/-- `bija135`, with a rational `e` standing in for `ε`. -/
def bija135Q (e x : ℚ) : ℚ := ((x / e + x - 9) ^ 2 + (x / e + x - 9)) * e

/-! At nine it grows without bound as `e` shrinks: -/

#eval [bija135Q (1/10) 9, bija135Q (1/1000) 9, bija135Q (1/10^6) 9]

/-!
Bhāskara drops the finite parts beside the khahara (2.20), squares the zero to
zero, and cancels, leaving `x² + x = 90`:
-/

#math bhaskara135
#eval (9 : ℚ) ^ 2 + 9

/-!
## §6. Why no algebra can have it both ways

Read "times zero" as `k` and "divided by zero" as `h`. *Līlāvatī* 47 says
`k * h = 1`; the working of §§135–136 uses `k * k = k`. In any associative
arithmetic the two together give `k = 1`:
-/

#math no_idempotent_cancel

/-!
Lean's own zero is different again. Lean (like the meadows of Bergstra and
Tucker) sets `a / 0 = 0`, so the *Līlāvatī*'s cancellation fails for it:
-/

#math lean_div_zero
#eval ((5 : ℚ) * 0 / 0, (5 : ℚ) / 0)

/-!
## §7. The kept zero in the surreals

The theorems are about any ordered field with a positive infinitesimal. The
surreal numbers are one: the combinatorial-games project builds them in Lean
and proves they form a field. There the kept zero is `1/ω`, with `ω` the first
infinite ordinal, a khahara is `a · ω`, and the examples run as before:
-/

#check surrealKha
#math natCast_lt_surrealOmega
#math surreal_khahara
#math surreal_cancel
#math surreal_khahara_add
#math surreal_lilavati
#math surreal_bija136_two
#math surreal_bija135_none

/-!
Mathlib's hyperreals are another such field, with Mathlib's `ε = ω⁻¹`:
-/

#check hyperKha
#check @hyper_khahara

end Bhaskara.Walkthrough
