module

public import HolesFixtureLib

/-! A file in Lean's module system, as all of Mathlib's are. Here an imported theorem comes
without its proof, so the judge can't look for axioms in the proof itself. -/

public section

theorem HolesFixtureModule.swap (a b : Nat) : a + b = b + a := by
  have h : b + a = b + a := rfl
  exact Nat.add_comm a b
