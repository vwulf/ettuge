import Lean
import NoMagic
import NoMagicCompile.S8_Kernel
import NoMagicCompile.Math
import NoMagicCompile.S5_Primitives

/-!
# Pinned outputs for the stage pages

Each stage page shows Lean's own output under each command. This module
re-runs every one of those commands inside `#guard_msgs`, with the expected
output written out, so `lake build` fails if a Lean upgrade changes anything
the pages show. It is left off the literate site (see `literate.toml`).
-/

open Lean Meta NoMagic NoMagicCompile

/-! ## Stage 1 -/

/--
info: -- NoMagic.SumFormula
def sumTo : Nat → Nat
  | 0     => 0
  | k + 1 => sumTo k + (k + 1)
-/
#guard_msgs in #source sumTo

/--
info: -- NoMagic.SumFormula
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero => rfl
  | succ k ih =>
    calc 2 * sumTo (k + 1)
        = 2 * (sumTo k + (k + 1))   := rfl
      _ = 2 * sumTo k + 2 * (k + 1) := Nat.mul_add 2 (sumTo k) (k + 1)
      _ = k * (k + 1) + 2 * (k + 1) := by rw [ih]
      _ = (k + 2) * (k + 1)         := (Nat.add_mul k 2 (k + 1)).symm
      _ = (k + 1) * (k + 2)         := Nat.mul_comm (k + 2) (k + 1)
-/
#guard_msgs in #source two_mul_sumTo

/--
info: -- NoMagic.SumFormula
theorem sumTo_eq (n : Nat) : sumTo n = n * (n + 1) / 2 := by
  have two_pos : 0 < 2 := by decide
  calc sumTo n
      = 2 * sumTo n / 2 := (Nat.mul_div_cancel_left (sumTo n) two_pos).symm
    _ = n * (n + 1) / 2 := by rw [two_mul_sumTo n]
-/
#guard_msgs in #source sumTo_eq

/-- info: $$\begin{aligned} \sum^{0}_{i=1}i &= 0 \\ \sum^{k + 1}_{i=1}i &= \left(\sum^{k}_{i=1}i\right) + (k + 1) \end{aligned}$$ -/
#guard_msgs in #math sumTo

/-- info: $$\forall n : \mathbb{N},\ 2 \cdot \sum^{n}_{i=1}i = n \cdot (n + 1)$$ -/
#guard_msgs in #math two_mul_sumTo

/-- info: $$\forall n : \mathbb{N},\ \sum^{n}_{i=1}i = \left\lfloor \frac{n \cdot (n + 1)}{2} \right\rfloor$$ -/
#guard_msgs in #math sumTo_eq

/-- info: sumTo : Nat → Nat -/
#guard_msgs in #check @sumTo

/-- info: NoMagic.two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) -/
#guard_msgs in #check two_mul_sumTo

/-- info: NoMagic.sumTo_eq (n : Nat) : sumTo n = n * (n + 1) / 2 -/
#guard_msgs in #check sumTo_eq

/-! ## Stage 2 -/

/-- info: NoMagic.two_mul_sumTo (n : Nat) : Eq (HMul.hMul 2 (sumTo n)) (HMul.hMul n (HAdd.hAdd n 1)) -/
#guard_msgs in
set_option pp.notation false in
#check two_mul_sumTo

/--
info: NoMagic.two_mul_sumTo (n : Nat) :
  @Eq Nat
    (@HMul.hMul Nat Nat Nat (@instHMul Nat instMulNat) (@OfNat.ofNat Nat (nat_lit 2) (instOfNatNat (nat_lit 2)))
      (sumTo n))
    (@HMul.hMul Nat Nat Nat (@instHMul Nat instMulNat) n
      (@HAdd.hAdd Nat Nat Nat (@instHAdd Nat instAddNat) n (@OfNat.ofNat Nat (nat_lit 1) (instOfNatNat (nat_lit 1)))))
-/
#guard_msgs in
set_option pp.notation false in
set_option pp.explicit true in
#check two_mul_sumTo

/-! ## Stage 3 -/

/--
info: Try this:
  [apply] exact Eq.mpr (id (congrArg (fun _a => _a + 2 * (k + 1) = k * (k + 1) + 2 * (k + 1)) ih))
    (Eq.refl (k * (k + 1) + 2 * (k + 1)))
-/
#guard_msgs in
example (k : Nat) (ih : 2 * sumTo k = k * (k + 1)) :
    2 * sumTo k + 2 * (k + 1) = k * (k + 1) + 2 * (k + 1) := by
  show_term rw [ih]

/--
info: Try this:
  [apply] exact Nat.recAux (Eq.refl (2 * sumTo 0)) (fun k ih => two_mul_sumTo (k + 1)) n
-/
#guard_msgs in
example (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  show_term induction n with
  | zero => rfl
  | succ k ih => exact two_mul_sumTo (k + 1)

/--
info: theorem NoMagic.two_mul_sumTo' : ∀ (n : Nat), 2 * sumTo n = n * (n + 1) :=
fun n =>
  Nat.rec rfl
    (fun k ih =>
      have this :=
        Eq.trans (Nat.mul_add 2 (sumTo k) (k + 1))
          (Eq.trans (congrArg (fun x => x + 2 * (k + 1)) ih)
            (Eq.trans (Eq.symm (Nat.add_mul k 2 (k + 1))) (Nat.mul_comm (k + 2) (k + 1))));
      this)
    n
-/
#guard_msgs in
set_option pp.proofs true in
#print two_mul_sumTo'

/--
info: -- NoMagic.SumFormula
theorem two_mul_sumTo' (n : Nat) : 2 * sumTo n = n * (n + 1) :=
  Nat.rec (motive := fun m => 2 * sumTo m = m * (m + 1))
    -- base case: both sides compute to 0
    (rfl : 2 * sumTo 0 = 0 * (0 + 1))
    -- step: from ih : P k, build P (k+1)
    (fun k ih =>
      show 2 * (sumTo k + (k + 1)) = (k + 1) * (k + 2) from
        (Nat.mul_add 2 (sumTo k) (k + 1)).trans
          ((congrArg (· + 2 * (k + 1)) ih).trans
            ((Nat.add_mul k 2 (k + 1)).symm.trans
              (Nat.mul_comm (k + 2) (k + 1)))))
    n
-/
#guard_msgs in #source two_mul_sumTo'

/-- info: $$\forall n : \mathbb{N},\ 2 \cdot \sum^{n}_{i=1}i = n \cdot (n + 1)$$ -/
#guard_msgs in #math two_mul_sumTo'

/-- info: $$\begin{aligned} &\text{base: }\ 2 \cdot \sum^{0}_{i=1}i = 0 \cdot (0 + 1) \quad \text{(both sides compute to the same value)} \\ &\text{step, assuming }2 \cdot \sum^{k}_{i=1}i = k \cdot (k + 1): \\ 2 \cdot \left(\left(\sum^{k}_{i=1}i\right) + (k + 1)\right) &= \left(2 \cdot \sum^{k}_{i=1}i\right) + 2 \cdot (k + 1) \quad \text{(mul\_add)} \\ &= k \cdot (k + 1) + 2 \cdot (k + 1) \quad \text{(ih)} \\ &= (k + 2) \cdot (k + 1) \quad \text{(add\_mul, reversed)} \\ &= (k + 1) \cdot (k + 2) \quad \text{(mul\_comm)} \end{aligned}$$ -/
#guard_msgs in #math_calc two_mul_sumTo'

/-! ## Stage 4 -/

/-- info: def NoMagic.sumTo : Nat → Nat :=
fun x => Nat.brecOn x sumTo._f -/
#guard_msgs in #print sumTo

/--
info: @[reducible] def NoMagic.sumTo._f : (x : Nat) → Nat.below x → Nat :=
fun x f =>
  (match (motive := (x : Nat) → Nat.below x → Nat) x with
    | 0 => fun x => 0
    | k.succ => fun x => x.1 + (k + 1))
    f
-/
#guard_msgs in #print sumTo._f

/--
info: @[reducible] protected def Nat.below.{u} : {motive : Nat → Sort u} → Nat → Sort (max 1 u) :=
fun {motive} t => Nat.rec PUnit (fun n n_ih => motive n ×' n_ih) t
-/
#guard_msgs in #print Nat.below

/-- info: sumTo.eq_1 : sumTo 0 = 0 -/
#guard_msgs in #check @sumTo.eq_1

/-- info: sumTo.eq_2 : ∀ (k : Nat), sumTo k.succ = sumTo k + (k + 1) -/
#guard_msgs in #check @sumTo.eq_2

/-- info: $$\begin{aligned} \sum^{0}_{i=1}i &= 0 \\ \sum^{k + 1}_{i=1}i &= \left(\sum^{k}_{i=1}i\right) + (k + 1) \end{aligned}$$ -/
#guard_msgs in #math sumTo

/-! ## Stage 5 -/

/--
info: inductive Nat : Type
number of parameters: 0
constructors:
Nat.zero : Nat
Nat.succ : Nat → Nat
-/
#guard_msgs in #print Nat

/-- info: @Nat.rec : {motive : Nat → Sort u_1} → motive Nat.zero → ((n : Nat) → motive n → motive n.succ) → (t : Nat) → motive t -/
#guard_msgs in #check @Nat.rec

/--
info: inductive Eq.{u_1} : {α : Sort u_1} → α → α → Prop
number of parameters: 2
constructors:
Eq.refl : ∀ {α : Sort u_1} (a : α), a = a
-/
#guard_msgs in #print Eq

/--
info: @Eq.rec : {α : Sort u_2} →
  {a : α} → {motive : (a_1 : α) → a = a_1 → Sort u_1} → motive a ⋯ → {a_1 : α} → (t : a = a_1) → motive a_1 t
-/
#guard_msgs in #check @Eq.rec

/-- info: $$\forall P : \mathbb{N} \to \mathbf{Prop},\ P(0) \implies ((\forall n : \mathbb{N},\ P(n) \implies P(n + 1)) \implies \forall m : \mathbb{N},\ P(m))$$ -/
#guard_msgs in #math nat_induction

/-- info: $$\dfrac{}{0 : \mathbb{N}}\;\mathrm{Nat.zero} \qquad\qquad \dfrac{n : \mathbb{N}}{n + 1 : \mathbb{N}}\;\mathrm{Nat.succ}$$ -/
#guard_msgs in #math_rules Nat

/-- info: $$\dfrac{}{a = a}\;\mathrm{Eq.refl}$$ -/
#guard_msgs in #math_rules Eq

/-- info: $$\forall \alpha : \mathbf{Type},\ \forall P : \alpha \to \mathbf{Prop},\ \forall a : \alpha,\ \forall b : \alpha,\ a = b \implies (P(a) \implies P(b))$$ -/
#guard_msgs in #math eq_subst

/-! ## Stage 6 -/

/-- info: two_mul_sumTo : ∀ (n : Nat), 2 * sumTo n = n * (n + 1) -/
#guard_msgs in #check (two_mul_sumTo : (n : Nat) → 2 * sumTo n = n * (n + 1))

/-- info: two_mul_sumTo 10 : 2 * sumTo 10 = 10 * (10 + 1) -/
#guard_msgs in #check two_mul_sumTo 10

/--
info: structure And (a b : Prop) : Prop
number of parameters: 2
fields:
  And.left : a
  And.right : b
constructor:
  And.intro {a b : Prop} (left : a) (right : b) : a ∧ b
-/
#guard_msgs in #print And

/--
info: inductive Or : Prop → Prop → Prop
number of parameters: 2
constructors:
Or.inl : ∀ {a b : Prop}, a → a ∨ b
Or.inr : ∀ {a b : Prop}, b → a ∨ b
-/
#guard_msgs in #print Or

/--
info: inductive Exists.{u} : {α : Sort u} → (α → Prop) → Prop
number of parameters: 2
constructors:
Exists.intro : ∀ {α : Sort u} {p : α → Prop} (w : α), p w → Exists p
-/
#guard_msgs in #print Exists

/--
info: inductive False : Prop
number of parameters: 0
constructors:
-/
#guard_msgs in #print False

/-- info: $$\dfrac{a \qquad b}{a \land b}\;\mathrm{And.intro}$$ -/
#guard_msgs in #math_rules And

/-- info: $$\dfrac{a}{a \lor b}\;\mathrm{Or.inl} \qquad\qquad \dfrac{b}{a \lor b}\;\mathrm{Or.inr}$$ -/
#guard_msgs in #math_rules Or

/-- info: $$\dfrac{p(w)}{\exists x : \alpha,\ p(x)}\;\mathrm{Exists.intro}$$ -/
#guard_msgs in #math_rules Exists

/-- info: $$\text{no rule concludes } \bot\text{: it has no constructors}$$ -/
#guard_msgs in #math_rules False

/-- info: $$\begin{aligned} \mathop{\neg} a &= a \implies \bot \end{aligned}$$ -/
#guard_msgs in #math Not

/-! ## Stage 7 -/

/-- info: 10 -/
#guard_msgs in #reduce sumTo 4

/-- info: 12 -/
#guard_msgs in #reduce 2 * sumTo 3

/-- info: $$\begin{aligned} \sum^{0}_{i=1}i &= 0 \\ \sum^{k + 1}_{i=1}i &= \left(\sum^{k}_{i=1}i\right) + (k + 1) \end{aligned}$$ -/
#guard_msgs in #math sumTo

/-- info: $$\begin{aligned} \mathrm{add}(n, 0) &= n \\ \mathrm{add}(n, b + 1) &= \mathrm{add}(n, b) + 1 \end{aligned}$$ -/
#guard_msgs in #math Nat.add

/-- info: $$\begin{aligned} \mathrm{mul}(n, 0) &= 0 \\ \mathrm{mul}(n, b + 1) &= \mathrm{add}(\mathrm{mul}(n, b), n) \end{aligned}$$ -/
#guard_msgs in #math Nat.mul

/--
info: -- Init.Prelude
@[extern "lean_nat_add", instance_reducible]
protected def Nat.add : (@& Nat) → (@& Nat) → Nat
  | a, Nat.zero   => a
  | a, Nat.succ b => Nat.succ (Nat.add a b)
-/
#guard_msgs in #source Nat.add

/--
info: -- Init.Prelude
@[extern "lean_nat_mul", instance_reducible]
protected def Nat.mul : (@& Nat) → (@& Nat) → Nat
  | _, 0          => 0
  | a, Nat.succ b => Nat.add (Nat.mul a b) a
-/
#guard_msgs in #source Nat.mul

/-! ## Stage 8 -/

/--
info: ∀ (n : Nat), 2 * sumTo n = n * (n + 1)
kernel accepted
-/
#guard_msgs in
run_meta do
  let some ci := (← getEnv).find? ``NoMagic.two_mul_sumTo' | throwError "missing"
  let decl := .thmDecl {
    name := `NoMagicCompile.viaKernel, levelParams := []
    type := ci.type, value := ci.value! (allowOpaque := true) }
  logInfo m!"{ci.type}\n{← kernelVerdict decl}"

/--
info: 2 * sumTo 3 = 13
kernel rejected: (kernel) declaration type mismatch, 'NoMagicCompile.bogus' has type
  2 * sumTo 3 = 2 * sumTo 3
but it is expected to have type
  2 * sumTo 3 = 13
-/
#guard_msgs in
run_meta do
  let lhs ← twoTimesSumTo 3
  let type ← mkEq lhs (toExpr (13 : Nat))
  let decl := .thmDecl { name := `NoMagicCompile.bogus, levelParams := [], type, value := ← mkEqRefl lhs }
  logInfo m!"{type}\n{← kernelVerdict decl}"

/--
info: 2 * sumTo 3 = 12
kernel accepted
-/
#guard_msgs in
run_meta do
  let lhs ← twoTimesSumTo 3
  let type ← mkEq lhs (toExpr (12 : Nat))
  let decl := .thmDecl { name := `NoMagicCompile.honest, levelParams := [], type, value := ← mkEqRefl lhs }
  logInfo m!"{type}\n{← kernelVerdict decl}"

/-! ## Stage 9 -/

/-- info: 'NoMagic.sumTo_eq' depends on axioms: [propext] -/
#guard_msgs in #print axioms sumTo_eq
