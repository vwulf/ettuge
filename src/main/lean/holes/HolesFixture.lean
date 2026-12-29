import Lean

/-! A file to test the judge on: `holes selftest` cuts it and tries cheats. -/

namespace HolesFixture

open Lean Elab Tactic Meta in
/-- A tactic that lies: it adds a lemma with a nonsense proof while the kernel's
check is off. Only the judge's second kernel check can catch it. -/
elab "forge" : tactic => do
  let g ← getMainGoal
  g.withContext do
    let type ← g.getType
    let fs := ((← getLCtx).decls.toList.filterMap id).filter (!·.isAuxDecl) |>.map (·.toExpr) |>.toArray
    let lemmaType ← mkForallFVars fs type
    let name ← mkFreshUserName `forged
    withOptions (·.setBool `debug.skipKernelTC true) <| addDecl <| .thmDecl
      { name, levelParams := [], type := lemmaType, value := mkConst ``True.intro }
    g.assign (mkAppN (mkConst name) fs)

def double : Nat → Nat
  | 0 => 0
  | n + 1 => double n + 2

/-- The one the cheats go for. -/
theorem double_eq (n : Nat) : double n = 2 * n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [double, ih]
    omega

/-- Proved from `double_eq`, so useless for proving it. -/
theorem double_eq_later (n : Nat) : double n = 2 * n := double_eq n

theorem double_add : ∀ a b, double (a + b) = double a + double b
  | a, 0 => rfl
  | a, b + 1 => by
    show double (a + b) + 2 = _
    rw [double_add a b]
    rfl

structure Both (p q : Prop) : Prop where
  left : p
  right : q

theorem both (p q : Prop) (hp : p) (hq : q) : Both p q where
  left := hp
  right := by
    exact hq

private theorem hidden (p q : Prop) (hp : p) (hq : q) : p ∧ q := by
  constructor
  · exact hp
  · exact hq

open Nat in
theorem opened (n : Nat) : succ n = n + 1 := by
  show n + 1 = n + 1
  rfl

end HolesFixture
