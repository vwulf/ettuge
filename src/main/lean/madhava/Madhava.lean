import Madhava.Pi
import Madhava.Value
import Madhava.Fast
import Madhava.Correction
import Madhava.Powell
import Madhava.Sine
import Madhava.Arctan
import Madhava.Arcsin
import Madhava.Cosine
import Madhava.Interpolation
import Madhava.Yukti

/-!
# Read the Verse: Mādhava

Mādhava's series for π, proved by the Kerala school's route (power sums by
repeated summation, the arc divided into bits, the geometric series with its
remainder), in Lean 4 with Mathlib. Companion to the article
`src/main/md/pl/madhava-read-the-verse.md`.
-/

-- Standard axioms only; in particular, not `Real.tendsto_sum_pi_div_four`.
#print axioms Madhava.madhava_pi
#print axioms Madhava.pi_near_L
#print axioms Madhava.madhavaPi_eleven_places
#print axioms Madhava.madhavaPi_words
#print axioms Madhava.nila_tendsto
#print axioms Madhava.fast_tendsto
#print axioms Madhava.half_eq
#print axioms Madhava.halfC_bound
#print axioms Madhava.kunjaraA_tendsto
#print axioms Madhava.kunjaraB_tendsto
#print axioms Madhava.pi_104348
#print axioms Madhava.madhava_f3
#print axioms Madhava.powell_million
#print axioms Madhava.madhava_sin
#print axioms Madhava.madhava_arctan
#print axioms Madhava.madhava_arctan_bound
#print axioms Madhava.madhava_sqrt12
#print axioms Madhava.madhavaPi_by_series
#print axioms Madhava.madhava_cos
#print axioms Madhava.sin_interp
#print axioms Madhava.sin_interp_table
#print axioms Madhava.yukti_sine
#print axioms Madhava.sin_eq_Q
#print axioms Madhava.yukti_cos
#print axioms Madhava.madhava_arcsin
#print axioms Madhava.madhava_arcsin_swap
