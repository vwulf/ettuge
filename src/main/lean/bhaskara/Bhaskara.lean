import Bhaskara.Basic
import Bhaskara.Bija
import Bhaskara.Hyperreal
import Bhaskara.Surreal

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
#print axioms Bhaskara.no_idempotent_cancel
#print axioms Bhaskara.hyperKha
#print axioms Bhaskara.surrealKha
