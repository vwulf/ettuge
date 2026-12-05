import NoMagic
import NoMagicCompile.Math

/-!
# Stage 7 — Computation inside the logic

The conversion rule: a proof of `A` is a proof of `B` when `A` and `B` reduce
to the same thing. Each `rfl` below is accepted only because both sides
reduce to one value.
-/

open NoMagic

/-!
Every step below follows an equation. For `sumTo`, its own two; for `+` and `·`
on `Nat`, the definitions in Lean's core library, which recurse on the second
argument just as MiniLean's `add` and `mul` do. Each as written, then as
mathematics:
-/

#math sumTo

#source Nat.add

#math Nat.add

#source Nat.mul

#math Nat.mul

/-!
`@[extern]` tells the compiler to use fast big-number code in compiled
programs, and `@&` that the argument is only borrowed. Neither changes the
logic: the kernel uses the equations above (with a built-in shortcut for
arithmetic on numerals).
-/

#reduce sumTo 4
#reduce 2 * sumTo 3

/-! **β:** apply a function to its argument. -/
example : (fun m : Nat => 2 * m) 5 = 10 := rfl

/-! **δ + ι:** unfold `sumTo`, then run the recursor on `k + 1 = Nat.succ k`. -/
example (k : Nat) : sumTo (k + 1) = sumTo k + (k + 1) := rfl

/-! **ι** directly on `Nat.rec`. -/
example (z : Nat) (s : Nat → Nat → Nat) (k : Nat) :
    Nat.rec (motive := fun _ => Nat) z s (k + 1)
      = s k (Nat.rec (motive := fun _ => Nat) z s k) := rfl

/-! The base case of the article's proof. -/
example : 2 * sumTo 0 = 0 * (0 + 1) := rfl

/-!
**A false equation is rejected.** `sumTo 3` reduces to 6, not 7, so `Eq.refl 7`
does not have the claimed type. `#guard_msgs` records the error Lean reports,
so this file still builds.
-/

/--
error: Type mismatch
  Eq.refl 7
has type
  7 = 7
but is expected to have type
  sumTo 3 = 7
-/
#guard_msgs in
example : sumTo 3 = 7 := Eq.refl 7
