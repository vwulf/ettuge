import Pingala.Prastara

/-!
# saṅkhyā and adhvayoga: how many rows

**saṅkhyā** (8.28–8.31): how many patterns of `n` syllables are there?
Piṅgala does not multiply 2 by itself `n` times. He works down from `n`,
leaving a mark at each step, then works back up through the marks:

* *dvir ardhe*: if `n` halves, halve it and leave the mark *two*;
* *rūpe śūnyam*: otherwise take one away and leave the mark *zero* (*śūnya*);
* *dviḥ śūnye*: going back up, at a *zero* double;
* *tāvad ardhe tad guṇitam*: at a *two*, multiply the number by itself.

This is exponentiation by squaring, `O(log n)` steps, the method Knuth cites
from Piṅgala. The marks are a stack: the way down pushes, the way up pops.
In recursion-scheme terms it is a hylomorphism: `marks` unfolds `n` into the
stack, `unstack` folds it back.

**adhvayoga** (8.32, *dvir dvyūnaṃ tad-antānām*): the number of patterns of
every length from 1 to `n` together is twice the last count, less two.
-/

namespace Pingala

/-! ## saṅkhyā, with the stack implicit in the recursion -/

def sankhya : Nat → Nat
  | 0 => 1
  | n + 1 => if (n + 1) % 2 = 0 then sankhya ((n + 1) / 2) ^ 2 else 2 * sankhya n

/-- **saṅkhyā computes `2^n`.** -/
theorem sankhya_eq_pow : ∀ n, sankhya n = 2 ^ n
  | 0 => by simp [sankhya]
  | n + 1 => by
    by_cases h : (n + 1) % 2 = 0
    · have e : sankhya (n + 1) = sankhya ((n + 1) / 2) ^ 2 := by simp only [sankhya, h, ↓reduceIte]
      rw [e, sankhya_eq_pow ((n + 1) / 2), ← Nat.pow_mul]
      congr 1
      omega
    · have e : sankhya (n + 1) = 2 * sankhya n := by simp only [sankhya, h, ↓reduceIte]
      rw [e, sankhya_eq_pow n, Nat.pow_succ]
      omega

/-! ## saṅkhyā, with the stack written out -/

/-- Piṅgala's marks: *śūnya* (zero) or *dvi* (two). -/
inductive Mark where
  | shunya
  | dvi
  deriving DecidableEq, Repr

/-- The way down: unfold `n` into a stack of marks (top of the stack first). -/
def marks : Nat → List Mark
  | 0 => []
  | n + 1 => if (n + 1) % 2 = 0 then .dvi :: marks ((n + 1) / 2) else .shunya :: marks n

/-- The way up: fold the stack back, starting from one. -/
def unstack : List Mark → Nat
  | [] => 1
  | .shunya :: r => 2 * unstack r
  | .dvi :: r => unstack r ^ 2

-- 6 → (two) 3 → (zero) 2 → (two) 1 → (zero) 0; back up: 1·2 = 2, 2² = 4, 4·2 = 8, 8² = 64.
#guard marks 6 = [.dvi, .shunya, .dvi, .shunya]
#guard unstack (marks 6) = 64

/-- The explicit stack computes the same thing as the recursion. -/
theorem unstack_marks : ∀ n, unstack (marks n) = sankhya n
  | 0 => by simp [marks, unstack, sankhya]
  | n + 1 => by
    by_cases h : (n + 1) % 2 = 0
    · have e1 : marks (n + 1) = .dvi :: marks ((n + 1) / 2) := by simp only [marks, h, ↓reduceIte]
      have e2 : sankhya (n + 1) = sankhya ((n + 1) / 2) ^ 2 := by simp only [sankhya, h, ↓reduceIte]
      rw [e1, e2]
      show unstack (marks ((n + 1) / 2)) ^ 2 = _
      rw [unstack_marks ((n + 1) / 2)]
    · have e1 : marks (n + 1) = .shunya :: marks n := by simp only [marks, h, ↓reduceIte]
      have e2 : sankhya (n + 1) = 2 * sankhya n := by simp only [sankhya, h, ↓reduceIte]
      rw [e1, e2]
      show 2 * unstack (marks n) = _
      rw [unstack_marks n]

/-- So the hylomorphism `unstack ∘ marks` is `2^n`. -/
theorem unstack_marks_eq_pow (n : Nat) : unstack (marks n) = 2 ^ n := by
  rw [unstack_marks, sankhya_eq_pow]

/-- And `2^n` really is the number of rows in the prastāra. -/
theorem length_prastara_eq_sankhya (k : Nat) : (prastara k).length = sankhya k := by
  rw [length_prastara, sankhya_eq_pow]

/-! ## adhvayoga -/

/-- Patterns of every length `1 … n`, counted. -/
def adhvayoga : Nat → Nat
  | 0 => 0
  | n + 1 => adhvayoga n + 2 ^ (n + 1)

/-- **adhvayoga**: `2 + 4 + … + 2^n = 2^(n+1) - 2`, stated without
subtraction. -/
theorem adhvayoga_add_two : ∀ n, adhvayoga n + 2 = 2 ^ (n + 1)
  | 0 => rfl
  | n + 1 => by
    have ih := adhvayoga_add_two n
    have e : 2 ^ (n + 1 + 1) = 2 ^ (n + 1) * 2 := by simp [Nat.pow_succ]
    show adhvayoga n + 2 ^ (n + 1) + 2 = 2 ^ (n + 1 + 1)
    rw [e]
    omega

theorem adhvayoga_eq (n : Nat) : adhvayoga n = 2 * 2 ^ n - 2 := by
  have := adhvayoga_add_two n
  rw [Nat.pow_succ] at this
  omega

end Pingala
