import Pingala.Basic
import Pingala.Nashta
import Pingala.Prastara
import Pingala.Sankhya
import Pingala.Meru
import Pingala.Mnemonic
import Pingala.MatraMeru

/-!
# Read the Verse: Piṅgala

Piṅgala's six combinatorial procedures from *Chandaḥśāstra* 8, proved in core
Lean 4. Companion to the article `src/main/md/pl/pingala-read-the-verse.md`.
-/

-- Nothing beyond Lean's three standard axioms.
#print axioms Pingala.kedara_eq_pingala
#print axioms Pingala.countL_prastara
#print axioms Pingala.unstack_marks_eq_pow
#print axioms Pingala.mem_matra
#print axioms Pingala.nodup_matra
#print axioms Pingala.length_matra
#print axioms Pingala.fibDiag_eq_fib
#print axioms Pingala.rankM_nashtaM
#print axioms Pingala.nashtaM_rankM
