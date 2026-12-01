import Pingala.Nashta

/-!
# prastāra: listing every pattern, recursively and iteratively

**Piṅgala (recursive).** Start from the one-syllable table `g`, `l`. To get
the table for `k + 1` syllables, write the whole `k`-syllable table with a
`g` added, then the whole table again with an `l` added:
`A (k+1) = A k × g ∪ A k × l`.

**Kedārabhaṭṭa (iterative).** Start with a row of all `g`. To get the next
row, find the first `g` from the left, write `l` under it, copy everything
after it, and fill everything before it with `g`. Repeat until the row is all
`l`.

Kedārabhaṭṭa's step is binary "+1" (lowest bit first). We prove that both
procedures produce the same table, and that its rows are exactly naṣṭa's rows
`1, 2, …, 2^k`.
-/

namespace Pingala

/-- Piṅgala's recursive prastāra. -/
def prastara : Nat → List (List Syl)
  | 0 => [[]]
  | k + 1 => (prastara k).map (· ++ [.G]) ++ (prastara k).map (· ++ [.L])

theorem prastara_succ (k : Nat) :
    prastara (k + 1) = (prastara k).map (· ++ [.G]) ++ (prastara k).map (· ++ [.L]) := rfl

#guard (prastara 3).map showP = ["ggg", "lgg", "glg", "llg", "ggl", "lgl", "gll", "lll"]

/-- Kedārabhaṭṭa's next row: the first `g` from the left becomes `l`, the `l`s
before it become `g`, the rest is copied. -/
def next : List Syl → List Syl
  | [] => []
  | .G :: r => .L :: r
  | .L :: r => .G :: next r

theorem next_G (r : List Syl) : next (.G :: r) = .L :: r := rfl
theorem next_L (r : List Syl) : next (.L :: r) = .G :: next r := rfl

/-- `x, f x, f (f x), …`, `m` of them. -/
def iterRows {α : Type} (f : α → α) : α → Nat → List α
  | _, 0 => []
  | x, m + 1 => x :: iterRows f (f x) m

/-- Kedārabhaṭṭa's iterative prastāra: start from all `g`, step `2^k` times. -/
def kedaraPrastara (k : Nat) : List (List Syl) :=
  iterRows next (List.replicate k .G) (2 ^ k)

#guard (kedaraPrastara 3).map showP = ["ggg", "lgg", "glg", "llg", "ggl", "lgl", "gll", "lll"]

/-- naṣṭa's rows `n, n+1, …`, `m` of them. -/
def rowsFrom (k : Nat) : Nat → Nat → List (List Syl)
  | _, 0 => []
  | n, m + 1 => nashta k n :: rowsFrom k (n + 1) m

theorem rowsFrom_succ (k n m : Nat) :
    rowsFrom k n (m + 1) = nashta k n :: rowsFrom k (n + 1) m := rfl

/-! ## Kedārabhaṭṭa's step is "+1" -/

theorem length_next : ∀ xs, (next xs).length = xs.length
  | [] => rfl
  | .G :: _ => rfl
  | .L :: r => by simp only [next_L, List.length_cons, length_next r]

/-- On place values, the next-row step adds one (unless the row is all `l`). -/
theorem placeSum_next : ∀ xs, placeSum xs + 1 < 2 ^ xs.length →
    placeSum (next xs) = placeSum xs + 1
  | [], h => absurd h (by decide)
  | .G :: r, _ => by rw [next_G, placeSum_L, placeSum_G]
  | .L :: r, h => by
    rw [List.length_cons, Nat.pow_succ, placeSum_L] at h
    rw [next_L, placeSum_G, placeSum_L, placeSum_next r (by omega)]
    all_goals omega

/-- Row `n + 1` is Kedārabhaṭṭa's next row after row `n`. -/
theorem nashta_succ (k n : Nat) (h1 : 1 ≤ n) (h2 : n < 2 ^ k) :
    nashta k (n + 1) = next (nashta k n) := by
  have hl := length_nashta k n
  have hu := uddishta_nashta k n h1 (by omega)
  have hk := uddishta_eq_kedara (nashta k n)
  have hs : placeSum (next (nashta k n)) = placeSum (nashta k n) + 1 :=
    placeSum_next _ (by rw [hl]; omega)
  have hu' : uddishta (next (nashta k n)) = n + 1 := by
    rw [uddishta_eq_kedara, hs]
    all_goals omega
  have := nashta_uddishta (next (nashta k n))
  rw [length_next, hl, hu'] at this
  exact this

/-- Row 1 is all `g`. -/
theorem nashta_one : ∀ k, nashta k 1 = List.replicate k .G
  | 0 => rfl
  | k + 1 => by
    rw [nashta_odd k 1 (by decide), show (1 + 1) / 2 = 1 from rfl, nashta_one k]
    all_goals rfl

theorem iterRows_next (k : Nat) : ∀ m n, 1 ≤ n → n + m ≤ 2 ^ k + 1 →
    iterRows next (nashta k n) m = rowsFrom k n m
  | 0, _, _, _ => rfl
  | 1, _, _, _ => rfl
  | m + 2, n, h1, h2 => by
    show nashta k n :: iterRows next (next (nashta k n)) (m + 1) = nashta k n :: rowsFrom k (n + 1) (m + 1)
    rw [← nashta_succ k n h1 (by omega), iterRows_next k (m + 1) (n + 1) (by omega) (by omega)]

/-- **Kedārabhaṭṭa's iterative table is naṣṭa's rows 1 … 2^k.** -/
theorem kedaraPrastara_eq (k : Nat) : kedaraPrastara k = rowsFrom k 1 (2 ^ k) := by
  unfold kedaraPrastara
  rw [← nashta_one, iterRows_next k (2 ^ k) 1 (by omega) (by omega)]

/-! ## Piṅgala's recursion: adding a last syllable -/

theorem rowsFrom_add (k : Nat) : ∀ n a b,
    rowsFrom k n (a + b) = rowsFrom k n a ++ rowsFrom k (n + a) b
  | n, 0, b => by simp [rowsFrom]
  | n, a + 1, b => by
    rw [show a + 1 + b = (a + b) + 1 by omega, rowsFrom_succ, rowsFrom_succ,
      rowsFrom_add k (n + 1) a b, List.cons_append, show n + 1 + a = n + (a + 1) by omega]

/-- The last syllable of a `k + 1`-syllable row is its highest bit: rows
`1 … 2^k` end in `g`, rows `2^k + 1 … 2^(k+1)` end in `l`, and dropping it
gives the `k`-syllable row. -/
theorem nashta_snoc : ∀ k n, 1 ≤ n → n ≤ 2 ^ k →
    nashta (k + 1) n = nashta k n ++ [.G] ∧ nashta (k + 1) (n + 2 ^ k) = nashta k n ++ [.L]
  | 0, n, h1, h2 => by
    obtain rfl : n = 1 := by rw [Nat.pow_zero] at h2; omega
    constructor <;> decide
  | k + 1, n, h1, h2 => by
    rw [Nat.pow_succ] at h2 ⊢
    by_cases h : n % 2 = 0
    · have h' : (n + 2 ^ k * 2) % 2 = 0 := by omega
      obtain ⟨a, b⟩ := nashta_snoc k (n / 2) (by omega) (by omega)
      refine ⟨?_, ?_⟩
      · rw [nashta_even (k + 1) n h, nashta_even k n h, a]
        all_goals rfl
      · rw [nashta_even (k + 1) _ h', show (n + 2 ^ k * 2) / 2 = n / 2 + 2 ^ k by omega, b,
          nashta_even k n h]
        all_goals rfl
    · have h' : (n + 2 ^ k * 2) % 2 ≠ 0 := by omega
      obtain ⟨a, b⟩ := nashta_snoc k ((n + 1) / 2) (by omega) (by omega)
      refine ⟨?_, ?_⟩
      · rw [nashta_odd (k + 1) n h, nashta_odd k n h, a]
        all_goals rfl
      · rw [nashta_odd (k + 1) _ h', show (n + 2 ^ k * 2 + 1) / 2 = (n + 1) / 2 + 2 ^ k by omega,
          b, nashta_odd k n h]
        all_goals rfl

theorem rowsFrom_snocG : ∀ k m n, 1 ≤ n → n + m ≤ 2 ^ k + 1 →
    rowsFrom (k + 1) n m = (rowsFrom k n m).map (· ++ [.G])
  | _, 0, _, _, _ => rfl
  | k, m + 1, n, h1, h2 => by
    rw [rowsFrom_succ, rowsFrom_succ, List.map_cons, (nashta_snoc k n h1 (by omega)).1,
      rowsFrom_snocG k m (n + 1) (by omega) (by omega)]

theorem rowsFrom_snocL : ∀ k m n, 1 ≤ n → n + m ≤ 2 ^ k + 1 →
    rowsFrom (k + 1) (n + 2 ^ k) m = (rowsFrom k n m).map (· ++ [.L])
  | _, 0, _, _, _ => rfl
  | k, m + 1, n, h1, h2 => by
    rw [rowsFrom_succ, rowsFrom_succ, List.map_cons, (nashta_snoc k n h1 (by omega)).2,
      show n + 2 ^ k + 1 = (n + 1) + 2 ^ k by omega,
      rowsFrom_snocL k m (n + 1) (by omega) (by omega)]

/-- **Piṅgala's recursive table is naṣṭa's rows 1 … 2^k.** -/
theorem prastara_eq : ∀ k, prastara k = rowsFrom k 1 (2 ^ k)
  | 0 => rfl
  | k + 1 => by
    rw [prastara_succ, prastara_eq k, Nat.pow_succ, Nat.mul_two, rowsFrom_add,
      rowsFrom_snocG k (2 ^ k) 1 (by omega) (by omega),
      rowsFrom_snocL k (2 ^ k) 1 (by omega) (by omega)]

/-- **Recursion and iteration give the same table** (Kulkarni's thesis: Piṅgala
recursive, Kedārabhaṭṭa iterative, same answer). -/
theorem kedara_eq_pingala (k : Nat) : kedaraPrastara k = prastara k := by
  rw [kedaraPrastara_eq, prastara_eq]

theorem length_prastara : ∀ k, (prastara k).length = 2 ^ k
  | 0 => rfl
  | k + 1 => by
    rw [prastara_succ, List.length_append, List.length_map, List.length_map,
      length_prastara k, Nat.pow_succ, Nat.mul_two]

end Pingala
