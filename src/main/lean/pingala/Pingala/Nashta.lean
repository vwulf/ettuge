import Pingala.Basic

/-!
# naṣṭa and uddiṣṭa undo each other

For patterns of length `k`, naṣṭa sends the row numbers `1 … 2^k` to the
patterns and uddiṣṭa sends them back. Together they say the *prastāra* is
binary counting: `l` is a 1 bit, `g` a 0 bit, the first syllable is the
lowest bit, and rows start at 1 instead of 0.

We also prove that Piṅgala's recursive uddiṣṭa and Kedārabhaṭṭa's iterative
one always give the same number.
-/

namespace Pingala

/-- naṣṭa always produces exactly `k` syllables. -/
theorem length_nashta : ∀ k n, (nashta k n).length = k
  | 0, _ => rfl
  | k + 1, n => by
    by_cases h : n % 2 = 0
    · rw [nashta_even k n h, List.length_cons, length_nashta k]
    · rw [nashta_odd k n h, List.length_cons, length_nashta k]

/-- Row numbers start at 1. -/
theorem uddishta_pos : ∀ xs, 1 ≤ uddishta xs
  | [] => Nat.le_refl 1
  | .G :: r => by have := uddishta_pos r; rw [uddishta_G]; omega
  | .L :: r => by have := uddishta_pos r; rw [uddishta_L]; omega

/-- …and end at `2^k`. -/
theorem uddishta_le : ∀ xs, uddishta xs ≤ 2 ^ xs.length
  | [] => by decide
  | .G :: r => by
    have := uddishta_le r
    rw [uddishta_G, List.length_cons, Nat.pow_succ]
    omega
  | .L :: r => by
    have := uddishta_le r
    rw [uddishta_L, List.length_cons, Nat.pow_succ]
    omega

/-- **uddiṣṭa undoes naṣṭa**: look up row `n`, then ask which row that
pattern is in, and you get `n` back. -/
theorem uddishta_nashta : ∀ k n, 1 ≤ n → n ≤ 2 ^ k → uddishta (nashta k n) = n
  | 0, n, h1, h2 => by
    rw [Nat.pow_zero] at h2
    show 1 = n
    omega
  | k + 1, n, h1, h2 => by
    rw [Nat.pow_succ] at h2
    by_cases h : n % 2 = 0
    · rw [nashta_even k n h, uddishta_L, uddishta_nashta k (n / 2) (by omega) (by omega)]
      all_goals omega
    · rw [nashta_odd k n h, uddishta_G, uddishta_nashta k ((n + 1) / 2) (by omega) (by omega)]
      all_goals omega

/-- **naṣṭa undoes uddiṣṭa**: take a pattern's row number, look that row up,
and you get the pattern back. -/
theorem nashta_uddishta : ∀ xs, nashta xs.length (uddishta xs) = xs
  | [] => rfl
  | .G :: r => by
    have hu := uddishta_pos r
    rw [List.length_cons, uddishta_G, nashta_odd _ _ (by omega),
      show (2 * uddishta r - 1 + 1) / 2 = uddishta r by omega, nashta_uddishta r]
  | .L :: r => by
    have hu := uddishta_pos r
    rw [List.length_cons, uddishta_L, nashta_even _ _ (by omega),
      show 2 * uddishta r / 2 = uddishta r by omega, nashta_uddishta r]

/-- **Piṅgala and Kedārabhaṭṭa agree.** The recursive uddiṣṭa (double from
the right, drop one at each `g`) and the iterative one (place values 1, 2, 4,
… from the left over the `l`s, plus one) compute the same row number. -/
theorem uddishta_eq_kedara : ∀ xs, uddishta xs = placeSum xs + 1
  | [] => rfl
  | .G :: r => by
    rw [uddishta_G, placeSum_G, uddishta_eq_kedara r]
    all_goals omega
  | .L :: r => by
    rw [uddishta_L, placeSum_L, uddishta_eq_kedara r]
    all_goals omega

/-- So naṣṭa is "write `n - 1` in binary, lowest bit first, `l` for 1". -/
theorem placeSum_nashta (k n : Nat) (h1 : 1 ≤ n) (h2 : n ≤ 2 ^ k) :
    placeSum (nashta k n) = n - 1 := by
  have := uddishta_nashta k n h1 h2
  rw [uddishta_eq_kedara] at this
  omega

end Pingala
