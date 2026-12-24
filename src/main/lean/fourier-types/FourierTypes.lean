/-!
# The typing rule of `append`, by Fourier transform

`append : Vec α m → Vec α n → Vec α (m + n)` carries one constraint on its
indices, `l = m + n`. Over a commutative ring with an `N`-th root of unity `ω`,
that constraint (mod `N`) is a sum over `N` frequencies, and at each frequency
the three lengths separate into a product.

Companion to the article `src/main/md/pl/fourier-dependent-types.md`.
Core Lean 4 only: the ring is `Lean.Grind.CommRing`, which `Fin 17` satisfies.
-/

open Lean.Grind

-- Lets a natural number be read as an element of the ring.
attribute [local instance] Semiring.natCast

namespace FourierTypes

/-! ## Finite sums -/

/-- `sum N f = f 0 + f 1 + ⋯ + f (N - 1)`. -/
def sum [CommRing R] : Nat → (Nat → R) → R
  | 0, _ => 0
  | n + 1, f => sum n f + f n

theorem sum_congr [CommRing R] {f g : Nat → R} (h : ∀ k, f k = g k) (N : Nat) :
    sum N f = sum N g := by
  have : f = g := funext h
  rw [this]

theorem one_pow [CommRing R] (n : Nat) : (1 : R) ^ n = 1 := by
  induction n with
  | zero => exact Semiring.pow_zero 1
  | succ n ih => rw [Semiring.pow_succ, ih]; grind

theorem mul_pow [CommRing R] (a b : R) (n : Nat) : (a * b) ^ n = a ^ n * b ^ n := by
  induction n with
  | zero => simp only [Semiring.pow_zero]; grind
  | succ n ih => simp only [Semiring.pow_succ, ih]; grind

theorem pow_mul [CommRing R] (a : R) (m n : Nat) : a ^ (m * n) = (a ^ m) ^ n := by
  induction n with
  | zero => simp only [Nat.mul_zero, Semiring.pow_zero]
  | succ n ih => rw [Nat.mul_succ, Semiring.pow_add, ih, Semiring.pow_succ]

/-- A sum of `N` ones is `N`. -/
theorem sum_one [CommRing R] (N : Nat) : sum N (fun _ => (1 : R)) = (N : R) := by
  induction N with
  | zero => simp only [sum]; exact Semiring.natCast_zero.symm
  | succ n ih => simp only [sum, ih]; exact (Semiring.natCast_succ n).symm

/-- The geometric sum, multiplied out so that nothing is divided. -/
theorem geom [CommRing R] (z : R) (N : Nat) :
    (z - 1) * sum N (fun k => z ^ k) = z ^ N - 1 := by
  induction N with
  | zero => simp only [sum, Semiring.pow_zero]; grind
  | succ n ih =>
    simp only [sum, Semiring.pow_succ]
    grind

/-! ## Roots of unity -/

/-- What the transform needs of `ω`: its `N`-th power is 1, it has an inverse
`ω'`, and `ω ^ d - 1` is invertible for `0 < d < N`. In a field this says that
`ω` is a primitive `N`-th root of unity. -/
structure Root (R : Type u) [CommRing R] (N : Nat) where
  ω : R
  ω' : R
  inv : ω * ω' = 1
  pow_N : ω ^ N = 1
  unit : ∀ d, 0 < d → d < N → ∃ u : R, u * (ω ^ d - 1) = 1

variable {R : Type u} [CommRing R] {N : Nat}

/-- The phase of index `n` at frequency `k`: the character `n ↦ ω ^ (k n)`. -/
def Root.phase (r : Root R N) (k n : Nat) : R := r.ω ^ (k * n)

/-- The conjugate phase, `ω ^ (-k n)`. -/
def Root.phase' (r : Root R N) (k n : Nat) : R := r.ω' ^ (k * n)

/-- Adding indices multiplies phases. -/
theorem Root.phase_add (r : Root R N) (k m n : Nat) :
    r.phase k (m + n) = r.phase k m * r.phase k n := by
  simp only [phase, Nat.mul_add, Semiring.pow_add]

theorem Root.pow_mod (r : Root R N) (n : Nat) : r.ω ^ n = r.ω ^ (n % N) := by
  have h : r.ω ^ n = r.ω ^ (N * (n / N) + n % N) := by rw [Nat.div_add_mod]
  rw [h, Semiring.pow_add, pow_mul, r.pow_N, one_pow]; grind

/-! ## The typing rule as a sum over frequencies -/

/-- One frequency's vote on the lengths: a product of one factor per length. -/
def Root.term (r : Root R N) (m n l k : Nat) : R :=
  r.phase k m * r.phase k n * r.phase' k l

/-- The transform's verdict on `append : Vec α m → Vec α n → Vec α l`. -/
def Root.verdict (r : Root R N) (m n l : Nat) : R := sum N (r.term m n l)

/-- `term` is the `k`-th power of a single element, `ω ^ m * ω ^ n * ω ^ (-l)`. -/
theorem Root.term_eq_pow (r : Root R N) (m n l k : Nat) :
    r.term m n l k = (r.ω ^ m * r.ω ^ n * r.ω' ^ l) ^ k := by
  simp only [term, phase, phase', mul_pow, Nat.mul_comm k, pow_mul]

theorem Root.pow_inv (r : Root R N) (l : Nat) : r.ω ^ l * r.ω' ^ l = 1 := by
  rw [← mul_pow, r.inv, one_pow]

/-- Every frequency votes 1 on a well-typed `append`, so the verdict is `N`. -/
theorem Root.verdict_ok (r : Root R N) {m n l : Nat} (h : (m + n) % N = l % N) :
    r.verdict m n l = (N : R) := by
  have z : r.ω ^ m * r.ω ^ n * r.ω' ^ l = 1 := by
    rw [← Semiring.pow_add, r.pow_mod (m + n), h, ← r.pow_mod l, r.pow_inv]
  rw [verdict, sum_congr (fun k => by rw [r.term_eq_pow, z, one_pow]) N, sum_one]

/-- A single frequency already decides the congruence: `ω ^ a = ω ^ b` exactly
when `a ≡ b (mod N)`. -/
theorem Root.pow_eq_iff (r : Root R N) (hR : (1 : R) ≠ 0) (hN : 0 < N) (a b : Nat) :
    r.ω ^ a = r.ω ^ b ↔ a % N = b % N := by
  have key : ∀ x y, x < y → y < N → r.ω ^ x ≠ r.ω ^ y := by
    intro x y hxy hy e
    obtain ⟨u, hu⟩ := r.unit (y - x) (by omega) (by omega)
    have hy' : r.ω ^ y = r.ω ^ x * r.ω ^ (y - x) := by
      rw [← Semiring.pow_add]; congr 1; omega
    have hx := r.pow_inv x
    apply hR
    grind
  constructor
  · intro e
    rw [r.pow_mod a, r.pow_mod b] at e
    have ha := Nat.mod_lt a hN
    have hb := Nat.mod_lt b hN
    rcases Nat.lt_trichotomy (a % N) (b % N) with h | h | h
    · exact absurd e (key _ _ h hb)
    · exact h
    · exact absurd e.symm (key _ _ h ha)
  · intro h; rw [r.pow_mod a, r.pow_mod b, h]

/-- The frequencies cancel on an ill-typed `append`, so the verdict is 0. -/
theorem Root.verdict_bad (r : Root R N) (hN : 0 < N) {m n l : Nat}
    (h : (m + n) % N ≠ l % N) : r.verdict m n l = 0 := by
  -- `d` is the mismatch `m + n - l`, reduced into `0 < d < N`.
  let d := ((m + n) % N + (N - l % N)) % N
  have hl := Nat.mod_lt l hN
  have hs := Nat.mod_lt (m + n) hN
  have hd : 0 < d ∧ d < N := by
    refine ⟨?_, Nat.mod_lt _ hN⟩
    rcases Nat.lt_or_ge ((m + n) % N + (N - l % N)) N with g | g
    · simp only [d, Nat.mod_eq_of_lt g]; omega
    · simp only [d, Nat.mod_eq_sub_mod g]
      rw [Nat.mod_eq_of_lt (by omega)]; omega
  have z : r.ω ^ m * r.ω ^ n * r.ω' ^ l = r.ω ^ d := by
    have e1 : r.ω ^ d = r.ω ^ (m + n) * r.ω ^ (N - l % N) := by
      rw [← r.pow_mod, Semiring.pow_add, ← r.pow_mod]
    have e2 : r.ω ^ (N - l % N) * r.ω ^ l = 1 := by
      rw [r.pow_mod l, ← Semiring.pow_add, Nat.sub_add_cancel (Nat.le_of_lt hl), r.pow_N]
    have e3 := r.pow_inv l
    rw [e1, ← Semiring.pow_add]
    grind
  obtain ⟨u, hu⟩ := r.unit d hd.1 hd.2
  have g := geom (r.ω ^ d) N
  have p : (r.ω ^ d) ^ N = 1 := by rw [← pow_mul, Nat.mul_comm, pow_mul, r.pow_N, one_pow]
  rw [verdict, sum_congr (fun k => by rw [r.term_eq_pow, z]) N]
  grind

/-- **The typing rule of `append`, by Fourier transform.** Summing over `N`
frequencies gives `N` when `m + n ≡ l (mod N)` and 0 otherwise. -/
theorem Root.verdict_eq (r : Root R N) (hN : 0 < N) (m n l : Nat) :
    r.verdict m n l = if (m + n) % N = l % N then (N : R) else 0 := by
  split
  · next h => exact r.verdict_ok h
  · next h => exact r.verdict_bad hN h

/-- Below the modulus, a nonzero verdict proves the length equation itself. -/
theorem Root.sound (r : Root R N) {m n l : Nat} (hs : m + n < N) (hl : l < N)
    (h : r.verdict m n l ≠ 0) : m + n = l := by
  have hN : 0 < N := by omega
  rw [r.verdict_eq hN] at h
  split at h
  · next e => rwa [Nat.mod_eq_of_lt hs, Nat.mod_eq_of_lt hl] at e
  · exact absurd rfl h

/-! ## An exact transform: 16 frequencies mod 17 -/

/-- 3 has order 16 mod 17, and 3 * 6 = 18 = 1. This is the setting of a
number-theoretic transform: exact integers, no rounding. -/
def root17 : Root (Fin 17) 16 where
  ω := 3
  ω' := 6
  inv := by decide
  pow_N := by decide
  unit d h0 h := by
    have all : ∀ d : Fin 16, 0 < d.val → ∃ u : Fin 17, u * (3 ^ d.val - 1) = 1 := by decide
    exact all ⟨d, h⟩ h0

/-! ## `append`, typed by the transform -/

/-- Lists with their length in the type. -/
inductive Vec (α : Type u) : Nat → Type u
  | nil : Vec α 0
  | cons {n : Nat} (a : α) (v : Vec α n) : Vec α (n + 1)

namespace Vec

def toList : Vec α n → List α
  | nil => []
  | cons a v => a :: v.toList

/-- The usual `append`: the length `m + n` is computed in the type. The two `▸`
rewrite `0 + n` and `(m + 1) + n`, which do not reduce by themselves. -/
def append : Vec α m → Vec α n → Vec α (m + n)
  | nil, w => (Nat.zero_add _).symm ▸ w
  | cons a v, w => (Nat.succ_add _ _).symm ▸ cons a (v.append w)

/-- `append` at a claimed length `l`. The proof that `l` is right comes from the
transform: 16 frequencies, summed mod 17. -/
def appendAt (l : Nat) (v : Vec α m) (w : Vec α n)
    (small : m + n < 16 ∧ l < 16 := by decide)
    (verdict : root17.verdict m n l ≠ 0 := by decide) : Vec α l :=
  root17.sound small.1 small.2 verdict ▸ v.append w

end Vec

open Vec

def ab : Vec Char 2 := cons 'a' (cons 'b' nil)
def xyz : Vec Char 3 := cons 'x' (cons 'y' (cons 'z' nil))

-- 2 + 3 = 5: accepted.
def abxyz : Vec Char 5 := appendAt 5 ab xyz
#guard abxyz.toList = ['a', 'b', 'x', 'y', 'z']

-- 2 + 3 ≠ 6: the frequencies cancel and the definition does not typecheck.
#check_failure (appendAt 6 ab xyz : Vec Char 6)

-- The sixteen votes on each claim, mod 17.
#guard (List.range 16).map (root17.term 2 3 5) = List.replicate 16 1
#guard (List.range 16).map (root17.term 2 3 6)
  = [1, 6, 2, 12, 4, 7, 8, 14, 16, 11, 15, 5, 13, 10, 9, 3]
#guard root17.verdict 2 3 5 = 16
#guard root17.verdict 2 3 6 = 0

/-- The price of working mod `N`: lengths that differ by 16 look equal. This is
why `appendAt` asks for `small`. -/
theorem aliasing : root17.verdict 10 10 4 ≠ 0 ∧ 10 + 10 ≠ 4 := by decide

end FourierTypes

-- Nothing beyond Lean's three standard axioms.
#print axioms FourierTypes.Root.verdict_eq
#print axioms FourierTypes.Root.sound
#print axioms FourierTypes.Root.pow_eq_iff
#print axioms FourierTypes.abxyz
