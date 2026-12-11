import CombinatorialGames.Surreal.Division
import CombinatorialGames.Surreal.Ordinal
import Bhaskara.Bija
import Mathlib.Algebra.Order.Archimedean.Basic

/-!
# The model in the surreals

The theorems of `Bhaskara.Basic` and `Bhaskara.Bija` hold in every ordered field
with a positive infinitesimal. Here they are instantiated in the surreal
numbers themselves, from the combinatorial-games project (Violeta Hernández
and others, Apache 2.0), where the surreals are proved to be a field
(`CombinatorialGames.Surreal.Division`). The kept zero is `ε = 1/ω`, with `ω`
the first infinite ordinal, as a surreal (`CombinatorialGames.Surreal.Ordinal`).
-/

namespace Bhaskara

/-- `ω`, the first infinite ordinal, as a surreal number. -/
noncomputable def surrealOmega : Surreal :=
  NatOrdinal.toSurreal (NatOrdinal.of Ordinal.omega0)

/-- Every natural number is below `ω`. -/
theorem natCast_lt_surrealOmega (n : ℕ) : (n : Surreal) < surrealOmega := by
  have h := (NatOrdinal.toSurreal.lt_iff_lt).mpr (NatOrdinal.natCast_lt_omega0 n)
  rwa [NatOrdinal.toSurreal_natCast] at h

theorem surrealOmega_pos : 0 < surrealOmega := by
  simpa using natCast_lt_surrealOmega 0

/-- `1/ω` is below every positive rational: an infinitesimal. -/
theorem surrealOmega_inv_infinitesimal : IsInfinitesimal (surrealOmega⁻¹) := by
  intro q hq
  have hω := surrealOmega_pos
  rw [abs_of_pos (inv_pos.mpr hω)]
  obtain ⟨n, hn⟩ := exists_nat_gt q⁻¹
  have hq' : (0 : Surreal) < q := by exact_mod_cast hq
  apply inv_lt_of_inv_lt₀ hq'
  calc (q : Surreal)⁻¹ = ((q⁻¹ : ℚ) : Surreal) := (Rat.cast_inv q).symm
    _ < ((n : ℚ) : Surreal) := Rat.cast_lt.mpr hn
    _ = (n : Surreal) := Rat.cast_natCast n
    _ < surrealOmega := natCast_lt_surrealOmega n

/-- Bhāskara's kept zero in the surreals: `ε = 1/ω`. -/
noncomputable def surrealKha : Kha Surreal where
  ε := surrealOmega⁻¹
  pos := inv_pos.mpr surrealOmega_pos
  infinitesimal := surrealOmega_inv_infinitesimal

/-- A khahara in the surreals is `a · ω`. -/
theorem surreal_khahara (a : Surreal) : khahara surrealKha a = a * surrealOmega := by
  show a / surrealOmega⁻¹ = a * surrealOmega
  rw [div_inv_eq_mul]

/-- A khaguṇa in the surreals is `a / ω`. -/
theorem surreal_khaguna (a : Surreal) : khaguna surrealKha a = a / surrealOmega := by
  show a * surrealOmega⁻¹ = a / surrealOmega
  rw [div_eq_mul_inv]

/-- *Līlāvatī* 48 in the surreals: fourteen. -/
theorem surreal_lilavati : lilavati surrealKha (14 : Surreal) = 63 :=
  (lilavati_63 surrealKha 14).mpr rfl

/-- *Līlāvatī* 47 in the surreals: `(a/ω)·ω = a`. -/
theorem surreal_cancel (a : Surreal) : a / surrealOmega * surrealOmega = a :=
  div_mul_cancel₀ a surrealOmega_pos.ne'

/-- *Bījagaṇita* 2.20 in the surreals: `aω + b ∼ aω`, for rationals `a ≠ 0`, `b`. -/
theorem surreal_khahara_add {a : ℚ} (ha : a ≠ 0) (b : ℚ) :
    Asymp ((a : Surreal) * surrealOmega + b) ((a : Surreal) * surrealOmega) := by
  have := khahara_add surrealKha ha b
  rwa [surreal_khahara] at this

/-- *Bījagaṇita* §136 in the surreals: two is not a solution. -/
theorem surreal_bija136_two : bija136 surrealKha (2 : Surreal) ≠ 15 :=
  bija136_two surrealKha

/-- *Bījagaṇita* §135 in the surreals: no rational number is a solution. -/
theorem surreal_bija135_none (x : ℚ) : bija135 surrealKha (x : Surreal) ≠ 90 :=
  bija135_none surrealKha x

/-- *Bījagaṇita* §135 in the surreals, in Bhāskara's shape: with
`u = xω + x - 9`, the equation is `u² + u = 90ω`. -/
theorem surreal_bija135_u (x : Surreal) :
    bija135 surrealKha x = 90 ↔
      (x * surrealOmega + x - 9) ^ 2 + (x * surrealOmega + x - 9) = 90 * surrealOmega := by
  rw [bija135_u]
  simp only [surreal_khahara]

end Bhaskara
