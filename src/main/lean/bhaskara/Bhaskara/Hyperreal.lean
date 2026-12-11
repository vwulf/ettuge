import Mathlib.Analysis.Real.Hyperreal
import Mathlib.Analysis.Real.Sqrt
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

/-! ## The *Bījagaṇita* solutions exist in `ℝ*`

The solutions of §§135–136 (`Bhaskara.bija136_roots`, `Bhaskara.bija135_roots`)
need a square root of the discriminant. In the hyperreals one is built directly:
represent the number by a sequence of reals, and take the square root of each
term. -/

/-- Every nonnegative hyperreal has a nonnegative square root. -/
theorem hyper_exists_sqrt {x : ℝ*} (hx : 0 ≤ x) : ∃ s : ℝ*, 0 ≤ s ∧ s ^ 2 = x := by
  obtain ⟨f, rfl⟩ := Hyperreal.ofSeq_surjective x
  have hf : ∀ᶠ n in (Filter.hyperfilter ℕ : Filter ℕ), 0 ≤ f n :=
    Filter.Germ.coe_nonneg.mp hx
  refine ⟨Hyperreal.ofSeq (fun n => Real.sqrt (f n)), ?_, ?_⟩
  · exact Filter.Germ.coe_nonneg.mpr (Filter.Eventually.of_forall fun n => Real.sqrt_nonneg _)
  · have key : Hyperreal.ofSeq (fun n => Real.sqrt (f n) ^ 2) = Hyperreal.ofSeq f :=
      Filter.Germ.coe_eq.mpr (by
        filter_upwards [hf] with n hn
        exact Real.sq_sqrt hn)
    rw [← key]
    first
      | rfl
      | exact (Filter.Germ.coe_pow (fun n => Real.sqrt (f n)) 2).symm

/-- *Bījagaṇita* §136 in `ℝ*`: there are two solutions, one five up to an
infinitesimal and one negative and infinite. -/
theorem hyper_bija136_solved : ∃ x y : ℝ*, bija136 hyperKha x = 15 ∧ bija136 hyperKha y = 15 ∧
    Near x 5 ∧ y < 0 ∧ IsInfinite y := by
  have hε := hyperKha.pos
  obtain ⟨s, hs0, hs⟩ := hyper_exists_sqrt (x := 9 + 135 * hyperKha.ε) (by linarith)
  have hs3 : 3 ≤ s := by
    by_contra hlt
    push Not at hlt
    nlinarith [mul_pos (by linarith : (0 : ℝ*) < 3 - s) (by linarith : (0 : ℝ*) < 3 + s)]
  have h9 : (0 : ℝ*) < 9 * hyperKha.ε := by linarith
  have hx := (bija136_roots hyperKha hs (2 * (s - 3) / (9 * hyperKha.ε))).mpr (Or.inl rfl)
  have hy := (bija136_roots hyperKha hs (-2 * (s + 3) / (9 * hyperKha.ε))).mpr (Or.inr rfl)
  have hx0 : 0 ≤ 2 * (s - 3) / (9 * hyperKha.ε) := div_nonneg (by linarith) h9.le
  have hy0 : -2 * (s + 3) / (9 * hyperKha.ε) < 0 := div_neg_of_neg_of_pos (by linarith) h9
  exact ⟨_, _, hx, hy, bija136_near_five hyperKha hx0 hx, hy0,
    bija136_neg_infinite hyperKha hy hy0⟩

/-- *Bījagaṇita* §135 in `ℝ*`: there are two different solutions, both
infinitesimal. -/
theorem hyper_bija135_solved : ∃ x y : ℝ*, x ≠ y ∧ bija135 hyperKha x = 90 ∧
    bija135 hyperKha y = 90 ∧ IsInfinitesimal x ∧ IsInfinitesimal y := by
  have hε := hyperKha.pos
  obtain ⟨s, hs0, hs⟩ := hyper_exists_sqrt (x := hyperKha.ε ^ 2 + 360 * hyperKha.ε)
    (by nlinarith [sq_nonneg hyperKha.ε])
  have hspos : 0 < s := by
    rcases hs0.lt_or_eq with h | h
    · exact h
    · rw [← h] at hs; nlinarith [sq_nonneg hyperKha.ε]
  have h2 : (0 : ℝ*) < 2 * (1 + hyperKha.ε) := by linarith
  have hx := (bija135_roots hyperKha hs
    ((17 * hyperKha.ε + s) / (2 * (1 + hyperKha.ε)))).mpr (Or.inl rfl)
  have hy := (bija135_roots hyperKha hs
    ((17 * hyperKha.ε - s) / (2 * (1 + hyperKha.ε)))).mpr (Or.inr rfl)
  refine ⟨_, _, ?_, hx, hy, bija135_infinitesimal hyperKha hx, bija135_infinitesimal hyperKha hy⟩
  intro h
  rw [div_left_inj₀ h2.ne'] at h
  linarith

end Bhaskara
