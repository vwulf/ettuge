import Pingala.Prastara

/-!
# meru: how many rows have exactly `r` light syllables

The *laghu-kriyā* question: of the `2^k` patterns of `k` syllables, how many
have exactly `r` laghus? The *meru-prastāra* answers it with a triangle in
which every cell is the sum of the two cells above it, what Europe later
called Pascal's triangle. (Kedārabhaṭṭa describes the triangle explicitly;
crediting it to Piṅgala's closing sūtra *pare pūrṇam* rests on Halāyudha's
10th-century commentary, and Weber disputed that reading.)

`meru k r` is the triangle, defined by its addition rule. We prove that it
counts the rows of Piṅgala's prastāra with `r` laghus. (In Mathlib, `meru k r`
is `Nat.choose k r`; this project uses core Lean only.)
-/

namespace Pingala

/-- The number of `l`s in a pattern. -/
def lcount : List Syl → Nat
  | [] => 0
  | .G :: r => lcount r
  | .L :: r => lcount r + 1

/-- How many patterns in a list have exactly `r` `l`s. -/
def countL (r : Nat) : List (List Syl) → Nat
  | [] => 0
  | p :: ps => (if lcount p = r then 1 else 0) + countL r ps

/-- The meru: each cell is the sum of the two above it. -/
def meru : Nat → Nat → Nat
  | _, 0 => 1
  | 0, _ + 1 => 0
  | k + 1, r + 1 => meru k r + meru k (r + 1)

#guard (List.range 5).map (meru 4) = [1, 4, 6, 4, 1]
-- The Calcutta edition of Halāyudha (p. 188) misprints this row's fifth cell as 25.
#guard (List.range 7).map (meru 6) = [1, 6, 15, 20, 15, 6, 1]

theorem lcount_append_G : ∀ xs, lcount (xs ++ [.G]) = lcount xs
  | [] => rfl
  | .G :: r => by simp only [List.cons_append, lcount, lcount_append_G r]
  | .L :: r => by simp only [List.cons_append, lcount, lcount_append_G r]

theorem lcount_append_L : ∀ xs, lcount (xs ++ [.L]) = lcount xs + 1
  | [] => rfl
  | .G :: r => by simp only [List.cons_append, lcount, lcount_append_L r]
  | .L :: r => by simp only [List.cons_append, lcount, lcount_append_L r]

theorem countL_append (r : Nat) : ∀ as bs : List (List Syl),
    countL r (as ++ bs) = countL r as + countL r bs
  | [], bs => by simp [countL]
  | a :: as, bs => by
    simp only [List.cons_append, countL, countL_append r as bs]
    rw [Nat.add_assoc]

theorem countL_map_G (r : Nat) : ∀ ps : List (List Syl),
    countL r (ps.map (· ++ [.G])) = countL r ps
  | [] => rfl
  | p :: ps => by simp only [List.map_cons, countL, lcount_append_G, countL_map_G r ps]

theorem countL_map_L_zero : ∀ ps : List (List Syl), countL 0 (ps.map (· ++ [.L])) = 0
  | [] => rfl
  | p :: ps => by simp [countL, lcount_append_L, countL_map_L_zero ps]

theorem countL_map_L_succ (r : Nat) : ∀ ps : List (List Syl),
    countL (r + 1) (ps.map (· ++ [.L])) = countL r ps
  | [] => rfl
  | p :: ps => by simp [countL, lcount_append_L, countL_map_L_succ r ps]

/-- **The meru counts the prastāra**: row `k`, cell `r` of the triangle is
the number of `k`-syllable patterns with exactly `r` laghus. -/
theorem countL_prastara : ∀ k r, countL r (prastara k) = meru k r
  | 0, 0 => rfl
  | 0, r + 1 => by simp [countL, prastara, lcount, meru]
  | k + 1, 0 => by
    rw [prastara_succ, countL_append, countL_map_G, countL_map_L_zero, countL_prastara k 0]
    simp [meru]
  | k + 1, r + 1 => by
    rw [prastara_succ, countL_append, countL_map_G, countL_map_L_succ,
      countL_prastara k (r + 1), countL_prastara k r]
    simp only [meru]
    omega

end Pingala
