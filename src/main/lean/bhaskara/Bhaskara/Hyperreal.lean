import Mathlib.Analysis.Real.Hyperreal
import Bhaskara.Bija

/-!
# A model: Mathlib's hyperreals

The theorems of `Bhaskara.Basic` and `Bhaskara.Bija` hold in every ordered field
with a positive infinitesimal. The surreal numbers are the universal such field,
but Mathlib (at the version this project uses) has no surreal field. Its
hyperreals `ℝ*` are one, with `ε = 1/ω`, so the kept zero is a real object and
the examples can be run there.
-/

namespace Bhaskara

/-- Mathlib's `ε` is below every positive rational. -/
theorem hyper_epsilon_infinitesimal : IsInfinitesimal (Hyperreal.epsilon) := by
  intro q hq
  rw [abs_of_pos Hyperreal.epsilon_pos]
  have h := Hyperreal.epsilon_lt_of_pos (r := (q : ℝ)) (by exact_mod_cast hq)
  have e : ((q : ℝ) : ℝ*) = (q : ℝ*) := map_ratCast Hyperreal.coeRingHom q
  rwa [e] at h

/-- Bhāskara's kept zero in the hyperreals: Mathlib's `ε`, which is `ω⁻¹`. -/
noncomputable def hyperKha : Kha ℝ* where
  ε := Hyperreal.epsilon
  pos := Hyperreal.epsilon_pos
  infinitesimal := hyper_epsilon_infinitesimal

theorem hyperKha_ε : hyperKha.ε = Hyperreal.omega⁻¹ := rfl

/-- *Līlāvatī* 48 in `ℝ*`: fourteen. -/
example : lilavati hyperKha (14 : ℝ*) = 63 := (lilavati_63 hyperKha 14).mpr rfl

/-- *Bījagaṇita* §136 in `ℝ*`: two is not a solution. -/
example : bija136 hyperKha (2 : ℝ*) ≠ 15 := bija136_two hyperKha

/-- *Bījagaṇita* §135 in `ℝ*`: nine is not a solution. -/
example : bija135 hyperKha (9 : ℝ*) ≠ 90 := bija135_nine hyperKha

/-- A khahara in `ℝ*` is `a · ω`. -/
theorem hyper_khahara (a : ℝ*) : khahara hyperKha a = a * Hyperreal.omega := by
  rw [khahara, div_eq_mul_inv, hyperKha_ε, inv_inv]

end Bhaskara
