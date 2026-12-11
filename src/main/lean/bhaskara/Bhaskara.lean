import Bhaskara.Basic
import Bhaskara.Bija
import Bhaskara.Hyperreal
import Bhaskara.Surreal
import Bhaskara.Simplest

/-!
# Read the Verse, Almost: Bhāskara's zero

Bhāskara II's rules for zero (*Līlāvatī* 46–48, *Bījagaṇita* 2.18–2.20) and his
worked examples, read with the zero he "keeps in mind" as a positive
infinitesimal, in Lean 4 with Mathlib. Companion to the article
`src/main/md/pl/bhaskara-read-the-verse.md`.
-/

-- Standard axioms only.
#print axioms Bhaskara.khaguna_infinitesimal
#print axioms Bhaskara.khahara_infinite
#print axioms Bhaskara.khaguna_div
#print axioms Bhaskara.khahara_add
#print axioms Bhaskara.ε_sq_ne
#print axioms Bhaskara.lilavati_63
#print axioms Bhaskara.bija136_two
#print axioms Bhaskara.bija136_near_five
#print axioms Bhaskara.bhaskara136
#print axioms Bhaskara.bija135_nine
#print axioms Bhaskara.bija135_none
#print axioms Bhaskara.bhaskara135
#print axioms Bhaskara.bija136_roots
#print axioms Bhaskara.bija136_neg_infinite
#print axioms Bhaskara.bija136_expansion
#print axioms Bhaskara.hyper_bija136_solved
#print axioms Bhaskara.hyper_bija135_solved
#print axioms Bhaskara.bija135_roots
#print axioms Bhaskara.bija135_infinitesimal
#print axioms Bhaskara.bija135_sq_div_near
#print axioms Bhaskara.no_idempotent_cancel
#print axioms Bhaskara.no_idempotent_cancel_left
#print axioms Bhaskara.hyperKha
#print axioms Bhaskara.surrealKha
#print axioms Bhaskara.surrealOmega_inv_simplest
#print axioms Bhaskara.bija135_u
#print axioms Bhaskara.bija135_asymp
#print axioms Bhaskara.surreal_bija135_u
#print axioms Bhaskara.surrealOmega_simplest_infinite
#print axioms Bhaskara.surreal_bija135_asymp
