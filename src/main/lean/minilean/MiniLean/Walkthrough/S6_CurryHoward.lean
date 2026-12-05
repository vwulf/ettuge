import MiniLean.Prelude
import MiniLean.Math

/-!
# Stage 6 — Curry–Howard

A statement is a type; a proof is a term of that type. MiniLean has a single
binder for both `∀` and `→`: the Π-type (`Expr.pi`). An arrow `A → B` is a Π
whose body does not use its variable.

Propositions are types in `Prop` (`Sort 0`). The kernel computes the universe
of a Π-type with `imax` (function `infer`): a `∀` over numbers whose body is a
proposition is again a proposition.
-/

#mini_check NatEq two two
#mini_check ∀ (n : Nat), NatEq n n
#mini_check Nat → Nat

/-! The theorem is a function from numbers to proofs. Applied to `three`, it gives a proof about `three`. -/

#mini_check two_mul_sumTo three

/-! The sorts themselves: `Prop : Type` and `Type : Sort 2`, never `Type : Type`. -/

#mini_check Prop
#mini_check Type

/-!
## Curry–Howard in action: proofs written as terms

Everything above inspects statements. Here are two proofs written directly as
terms, with no tactics, so the correspondence does the proving.

**Modus ponens is function application.** A proof of `A → B` is a function from
proofs of `A` to proofs of `B`; to use it, apply it.
-/

mini_theorem modus_ponens (A B : Prop) (h : A → B) (a : A) : B := h a

#mini_check modus_ponens

#mini_math modus_ponens

/-!
**Induction is `Nat.rec`.** The prelude proves `succ_add` with tactics. Here is
the same statement proved by hand. The motive is the property being proved, the
base case is a proof for `zero`, and the step is a function that takes `k` and a
proof `ih` for `k` and returns a proof for `succ k`. The step's one equational
move, "apply `succ` to both sides of `ih`", is a single `Eq.rec`: its motive
`λ b h => NatEq (succ a) (succ b)` says what to rebuild once `a` has been
replaced by `b`.
-/

mini_theorem succ_add_term (m n : Nat) : NatEq (add (succ m) n) (succ (add m n)) :=
  Nat.rec.{0} (λ (n : Nat) => NatEq (add (succ m) n) (succ (add m n)))
    (Eq.refl.{1} Nat (succ m))
    (λ (k : Nat) (ih : NatEq (add (succ m) k) (succ (add m k))) =>
      Eq.rec.{0, 1} Nat (add (succ m) k)
        (λ (b : Nat) (h : Eq.{1} Nat (add (succ m) k) b) => NatEq (succ (add (succ m) k)) (succ b))
        (Eq.refl.{1} Nat (succ (add (succ m) k)))
        (succ (add m k)) ih)
    n

/-!
Three things the kernel checks by computation, not by anything written in the term:

* the base case `Eq.refl (succ m)` proves `NatEq (add (succ m) zero) (succ (add m zero))`,
  because both sides reduce to `succ m`;
* the step's result, `NatEq (succ (add (succ m) k)) (succ (succ (add m k)))`, is the
  goal for `succ k` once `add … (succ k)` takes one ι-step on each side;
* `ih`, declared with `NatEq`, is accepted where `Eq.rec` expects an `Eq`, because
  `NatEq` unfolds (δ) to `Eq.{1} Nat`.

Like any theorem, it is a function. Applied to two numbers, it is a proof about them:
-/

#mini_check succ_add_term two three
