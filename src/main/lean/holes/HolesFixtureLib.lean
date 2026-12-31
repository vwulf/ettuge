module

/-! What `HolesFixtureModule.lean` imports: an honest lemma, an axiom, and a theorem that rests on it. -/

public theorem HolesFixtureLib.honest (a b : Nat) : a + b = b + a := Nat.add_comm a b

public axiom HolesFixtureLib.madeUp (a b : Nat) : a + b = b + a

public theorem HolesFixtureLib.restsOnIt (a b : Nat) : a + b = b + a := HolesFixtureLib.madeUp a b
