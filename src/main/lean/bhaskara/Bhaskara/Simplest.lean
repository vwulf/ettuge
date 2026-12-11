import CombinatorialGames.Surreal.Birthday.Dyadic
import CombinatorialGames.Surreal.Pow
import CombinatorialGames.Surreal.Real
import Mathlib.Analysis.Real.Sqrt
import Bhaskara.Surreal

/-!
# Why `1/ω`: the simplest kept zero

Every theorem of `Bhaskara.Basic` and `Bhaskara.Bija` holds for any positive
infinitesimal in any ordered field, so the choice of the surreals, and of `1/ω`
in them, needs a reason. Here it is: in the surreals, `1/ω` is the *simplest*
positive infinitesimal. Every surreal number has a birthday, the ordinal stage
of Conway's construction at which it first appears. The numbers born before
day `ω` are the dyadic rationals, none of them infinitesimal, so every positive
infinitesimal is born on day `ω` or later. `1/ω` is born on day `ω`, and it is
the only positive infinitesimal born that early: every other one is strictly
younger. So among all the quantities that could play Bhāskara's kept zero,
`1/ω` is singled out by the construction of the numbers themselves.
-/

namespace Bhaskara

open IGame

/-- `ω` in the surreals is `ω^1`. -/
theorem surrealOmega_eq_wpow_one : surrealOmega = ω^ (1 : Surreal) := by
  unfold surrealOmega
  rw [← NatOrdinal.wpow_one, ← Surreal.mk_natOrdinal_toIGame,
    Surreal.mk_eq (IGame.toIGame_wpow_equiv 1), Surreal.mk_wpow,
    Surreal.mk_natOrdinal_toIGame, NatOrdinal.toSurreal_one]

/-- `1/ω` is `ω^(-1)`, the game `{0 | r · ω⁰}` with `r` ranging over positive
dyadic rationals. -/
theorem surrealOmega_inv_eq : surrealOmega⁻¹ = Surreal.mk (ω^ (-1 : IGame)) := by
  rw [surrealOmega_eq_wpow_one, ← Surreal.wpow_neg, Surreal.mk_wpow]
  simp

/-- The game `ω^(-1) = {0 | r · ω⁰}` is born on day `ω` at the latest: its
options are `0` and the positive dyadic rationals, all born on finite days. -/
theorem birthday_wpow_neg_one_le :
    (ω^ (-1 : IGame)).birthday ≤ NatOrdinal.of Ordinal.omega0 := by
  rw [IGame.birthday_le_iff]
  rintro (_ | _)
  · rw [IGame.forall_mem_moves_left_wpow]
    refine ⟨IGame.Short.birthday_lt_omega0 _, ?_⟩
    intro r _ y hy
    simp at hy
  · rw [IGame.forall_moves_right_wpow]
    intro r _ y hy
    have hy0 : y = 0 := by simpa using hy
    subst hy0
    rw [IGame.wpow_zero, mul_one]
    exact IGame.Short.birthday_lt_omega0 _

/-- Every positive infinitesimal is born on day `ω` or later: the numbers born
earlier are the dyadic rationals. -/
theorem omega0_le_birthday {x : Surreal} (hx : 0 < x) (hi : IsInfinitesimal x) :
    NatOrdinal.of Ordinal.omega0 ≤ x.birthday := by
  by_contra h
  obtain ⟨d, hd⟩ := Surreal.birthday_lt_omega0_iff.mp (not_le.mp h)
  have hd' : x = (((d : ℚ) : ℚ) : Surreal) := hd.symm
  rw [hd'] at hx hi
  have hpos : (0 : ℚ) < (d : ℚ) := Rat.cast_pos.mp hx
  have := hi (d : ℚ) hpos
  rw [abs_of_pos hx] at this
  exact lt_irrefl _ this

/-- `1/ω` is born on day `ω`. -/
theorem birthday_surrealOmega_inv :
    surrealOmega⁻¹.birthday = NatOrdinal.of Ordinal.omega0 := by
  apply le_antisymm
  · rw [surrealOmega_inv_eq]
    exact (Surreal.birthday_mk_le _).trans birthday_wpow_neg_one_le
  · exact omega0_le_birthday (inv_pos.mpr surrealOmega_pos) surrealOmega_inv_infinitesimal

/-- Two different positive infinitesimals cannot both be born on day `ω`: the
simplest number between them would be a positive infinitesimal born earlier. -/
theorem not_both_birthday_omega0 {a b : Surreal} (ha : 0 < a) (_hia : IsInfinitesimal a)
    (hib : IsInfinitesimal b) (hab : a < b)
    (hba : a.birthday = NatOrdinal.of Ordinal.omega0)
    (hbb : b.birthday = NatOrdinal.of Ordinal.omega0) : False := by
  have hlt := Surreal.birthday_ofSets_singleton_lt_of_birthday_eq hba hbb hab
  have h1 : a < !{{a} | {b}} := Surreal.lt_ofSets_of_mem_left (Set.mem_singleton a)
  have h2 : !{{a} | {b}} < b := Surreal.ofSets_lt_of_mem_right (Set.mem_singleton b)
  have hpos : 0 < !{{a} | {b}} := ha.trans h1
  have hinf : IsInfinitesimal !{{a} | {b}} := by
    intro q hq
    have := hib q hq
    rw [abs_of_pos (hpos.trans h2)] at this
    rw [abs_of_pos hpos]
    exact h2.trans this
  exact absurd hlt (not_lt.mpr (omega0_le_birthday hpos hinf))

/-- **`1/ω` is the simplest kept zero.** Every positive infinitesimal other than
`1/ω` is born strictly later than `1/ω`. -/
theorem surrealOmega_inv_simplest {x : Surreal} (hx : 0 < x) (hi : IsInfinitesimal x)
    (hne : x ≠ surrealOmega⁻¹) : surrealOmega⁻¹.birthday < x.birthday := by
  have hb := birthday_surrealOmega_inv
  rw [hb]
  rcases (omega0_le_birthday hx hi).lt_or_eq with h | h
  · exact h
  · exfalso
    rcases lt_or_gt_of_ne hne with h' | h'
    · exact not_both_birthday_omega0 hx hi surrealOmega_inv_infinitesimal h' h.symm hb
    · exact not_both_birthday_omega0 (inv_pos.mpr surrealOmega_pos)
        surrealOmega_inv_infinitesimal hi h' hb h.symm

/-- The kept zero of `Bhaskara.surrealKha` is this simplest one. -/
theorem surrealKha_simplest {x : Surreal} (hx : 0 < x) (hi : IsInfinitesimal x)
    (hne : x ≠ surrealKha.ε) : surrealKha.ε.birthday < x.birthday :=
  surrealOmega_inv_simplest hx hi hne

/-! ## `ω`, the simplest infinite number -/

/-- `ω` is infinite. -/
theorem surrealOmega_infinite : IsInfinite surrealOmega := by
  intro q
  rw [abs_of_pos surrealOmega_pos]
  obtain ⟨n, hn⟩ := exists_nat_gt q
  calc (q : Surreal) < ((n : ℚ) : Surreal) := Rat.cast_lt.mpr hn
    _ = (n : Surreal) := Rat.cast_natCast n
    _ < surrealOmega := natCast_lt_surrealOmega n

/-- `ω` is born on day `ω`. -/
theorem birthday_surrealOmega : surrealOmega.birthday = NatOrdinal.of Ordinal.omega0 :=
  Surreal.birthday_toSurreal _

/-- Every infinite number is born on day `ω` or later: the dyadic rationals are
all finite. -/
theorem omega0_le_birthday_of_infinite {x : Surreal} (hi : IsInfinite x) :
    NatOrdinal.of Ordinal.omega0 ≤ x.birthday := by
  by_contra h
  obtain ⟨d, hd⟩ := Surreal.birthday_lt_omega0_iff.mp (not_le.mp h)
  have hd' : x = (((d : ℚ) : ℚ) : Surreal) := hd.symm
  set q : ℚ := ((d : ℚ) : ℚ) with hq
  have := hi |q|
  rw [hd', Rat.cast_abs] at this
  exact lt_irrefl _ this

/-- Two different positive infinite numbers cannot both be born on day `ω`. -/
theorem not_both_infinite_birthday_omega0 {a b : Surreal} (ha : 0 < a) (hia : IsInfinite a)
    (hab : a < b) (hba : a.birthday = NatOrdinal.of Ordinal.omega0)
    (hbb : b.birthday = NatOrdinal.of Ordinal.omega0) : False := by
  have hlt := Surreal.birthday_ofSets_singleton_lt_of_birthday_eq hba hbb hab
  have h1 : a < !{{a} | {b}} := Surreal.lt_ofSets_of_mem_left (Set.mem_singleton a)
  have hpos : 0 < !{{a} | {b}} := ha.trans h1
  have hinf : IsInfinite !{{a} | {b}} := by
    intro q
    have := hia q
    rw [abs_of_pos ha] at this
    rw [abs_of_pos hpos]
    exact this.trans h1
  exact absurd hlt (not_lt.mpr (omega0_le_birthday_of_infinite hinf))

/-- **`ω` is the simplest positive infinite number.** Every other one is born
strictly later. The same argument as `Bhaskara.surrealOmega_inv_simplest`. -/
theorem surrealOmega_simplest_infinite {x : Surreal} (hx : 0 < x) (hi : IsInfinite x)
    (hne : x ≠ surrealOmega) : surrealOmega.birthday < x.birthday := by
  have hb := birthday_surrealOmega
  rw [hb]
  rcases (omega0_le_birthday_of_infinite hi).lt_or_eq with h | h
  · exact h
  · exfalso
    rcases lt_or_gt_of_ne hne with h' | h'
    · exact not_both_infinite_birthday_omega0 hx hi h' h.symm hb
    · exact not_both_infinite_birthday_omega0 surrealOmega_pos surrealOmega_infinite h' hb h.symm

/-! ## `√ε` and the §135 solutions in the surreals -/

/-- `√ε = ω^(-1/2)`. -/
theorem wpow_neg_half_sq : (ω^ (-(1 / 2) : Surreal)) ^ 2 = surrealOmega⁻¹ := by
  rw [sq, ← Surreal.wpow_add, surrealOmega_eq_wpow_one, ← Surreal.wpow_neg]
  congr 1
  ring

/-- `√(90ε) = √90 · ω^(-1/2)` in the surreals. -/
noncomputable def surrealRoot90 : Surreal :=
  (Real.sqrt 90 : Surreal) * ω^ (-(1 / 2) : Surreal)

theorem surrealRoot90_pos : 0 < surrealRoot90 :=
  mul_pos (Real.toSurreal_pos_iff.mpr (Real.sqrt_pos.mpr (by norm_num))) (Surreal.wpow_pos _)

theorem surrealRoot90_sq : surrealRoot90 ^ 2 = 90 * surrealOmega⁻¹ := by
  have h90 : ((Real.sqrt 90 : ℝ) : Surreal) ^ 2 = 90 := by
    rw [sq, ← Real.toSurreal_mul, Real.mul_self_sqrt (by norm_num)]
    simp
  rw [surrealRoot90, mul_pow, h90, wpow_neg_half_sq]

/-- *Bījagaṇita* §135 in the surreals: every solution is
`±√90 · ω^(-1/2)` to leading order. -/
theorem surreal_bija135_asymp {x : Surreal} (h : bija135 surrealKha x = 90) :
    Near (x / surrealRoot90) 1 ∨ Near (x / surrealRoot90) (-1) :=
  bija135_asymp surrealKha surrealRoot90_pos surrealRoot90_sq h

end Bhaskara
